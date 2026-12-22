import CryptoKit
import Foundation
import Testing
@testable import GeniferCore

private struct NoSecret: SecretStore {
    func loadSecret() -> String? { nil }
    func saveSecret(_ value: String) throws {}
    func deleteSecret() throws {}
}

private func testVariant(id: String = "local:flux:q4", data: Data = Data("weights".utf8)) -> LocalVariant {
    let big = LocalGenerationConfiguration(id: "normal", width: 1024, height: 768, aspectRatio: "4:3", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: 8 * Int64(LocalFitnessPolicy.gib))
    let small = LocalGenerationConfiguration(id: "small", width: 512, height: 512, aspectRatio: "1:1", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: 4 * Int64(LocalFitnessPolicy.gib))
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return LocalVariant(id: id, name: "Flux", repository: "org/flux", license: "Apache-2.0", gated: false,
                        identity: LocalModelIdentity(family: "flux2-klein-4b", quantization: "Q4", revision: String(repeating: "a", count: 40), runtimeVersion: LocalRuntimeManager.runtimeVersion, configurations: [big, small]),
                        files: [LocalCheckpointFile(path: "transformer/0.safetensors", bytes: Int64(data.count), sha256: hash)])
}

private struct MockDownloader: LocalFileDownloader {
    let data: Data
    func download(_ request: URLRequest, to destination: URL, progress: @escaping @Sendable (Int64) async throws -> Void) async throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination)
        try await progress(Int64(data.count))
    }
}

@Suite("Local model library and hardware")
struct LocalLibraryTests {
    @Test func fitnessFixtureCases() {
        let variant = testVariant()
        let gib = LocalFitnessPolicy.gib
        func snapshot(arm: Bool = true, os: Int = 15, memory: UInt64 = 16, set: UInt64? = 12,
                      pressure: LocalMemoryPressure = .normal, disk: Int64 = 50) -> LocalHardwareSnapshot {
            LocalHardwareSnapshot(arm64: arm, macOSMajor: os, physicalMemory: memory * gib,
                                  recommendedWorkingSet: set.map { $0 * gib }, memoryPressure: pressure,
                                  availableDiskBytes: disk * Int64(gib))
        }
        func fit(_ h: LocalHardwareSnapshot, ready: Bool = true) -> LocalFitness {
            LocalFitnessPolicy.assess(variant: variant, hardware: h, remainingBytes: variant.requiredBytes, runtimeReady: ready)
        }
        #expect(fit(snapshot()).level == .recommended)
        #expect(fit(snapshot(arm: false)).level == .unsupported)
        #expect(fit(snapshot(os: 14)).level == .unsupported)
        #expect(fit(snapshot(memory: 8, set: 6)).level == .slow)
        #expect(fit(snapshot(memory: 8, set: 6)).configurations.map(\.id) == ["small"])
        #expect(fit(snapshot(pressure: .critical)).level == .unsupported)
        #expect(fit(snapshot(set: nil)).level == .unknown)
        #expect(fit(snapshot(disk: 7)).canRun)
        #expect(!fit(snapshot(disk: 7), ready: false).canRun)
        #expect(!fit(snapshot(disk: 1)).canRun)
    }

    @Test func installedLifecycleAndIndependentCorruptManifest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(supportDirectory: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("corrupt".utf8).write(to: paths.modelInstallationsURL)
        let state = StateStore(url: paths.stateURL)
        try state.save(AppState(lastModelID: "cloud/a"))
        let client = HuggingFaceClient(secret: NoSecret())
        let variant = testVariant()
        let other = testVariant(id: "local:other:q4")
        let library = LocalModelLibrary(paths: paths, client: client, downloader: MockDownloader(data: Data("weights".utf8)), capacity: { 50 * Int64(LocalFitnessPolicy.gib) }, validateLayout: { _, _ in })
        await library.reconcile([variant, other])
        #expect(await library.status(variant) == .available)
        #expect(state.load().lastCloudModelID == "cloud/a")
        try await library.download(variant)
        try await library.download(other)
        #expect(await library.status(variant).isInstalled)
        let location = try await library.acquire(variant)
        await #expect(throws: GenerationError.self) { try await library.remove(variant) }
        await library.release(variant)
        let library2 = LocalModelLibrary(paths: paths, client: client, downloader: MockDownloader(data: Data("weights".utf8)), capacity: { 50 * Int64(LocalFitnessPolicy.gib) }, validateLayout: { _, _ in })
        await library2.reconcile([variant, other])
        #expect(await library2.status(variant).isInstalled)
        try Data("corrupt".utf8).write(to: location.appendingPathComponent(variant.files[0].path))
        await library2.reconcile([variant, other])
        #expect(!(await library2.status(variant).isInstalled))
        try await library2.download(variant)
        #expect(await library2.status(variant).isInstalled)
        try await library2.remove(variant)
        #expect(await library2.status(variant) == .available)
        #expect(await library2.status(other).isInstalled)
        #expect(state.load().lastCloudModelID == "cloud/a")
    }

    @Test func corruptDownloadNeverActivates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = HuggingFaceClient(secret: NoSecret())
        let variant = testVariant()
        let library = LocalModelLibrary(paths: AppPaths(supportDirectory: root), client: client,
                                        downloader: MockDownloader(data: Data("garbage".utf8)), capacity: { 50 * Int64(LocalFitnessPolicy.gib) }, validateLayout: { _, _ in })
        await #expect(throws: GenerationError.self) { try await library.download(variant) }
        #expect(!(await library.status(variant).isInstalled))
        await #expect(throws: GenerationError.self) { _ = try await library.installedPath(variant) }
    }

    @Test func bundledCatalogMatchesQualifiedProfiles() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: project.appendingPathComponent("GeniferApp/Resources/LocalRuntime/catalog.json"))
        let catalog = try LocalCatalog(data: data)
        #expect(catalog.variants.count == 3)
        #expect(catalog.variants.allSatisfy { $0.isQualified })
        #expect(catalog.variants.first?.requiredBytes == 4_619_699_678)
        #expect(catalog.variants.last?.requiredBytes == 5_902_983_962)
        #expect(catalog.variants.allSatisfy { $0.identity.runtimeVersion == LocalRuntimeManager.runtimeVersion })
    }
}

private final class CatalogURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let variant = testVariant()
        let url = request.url!
        if url.host == "offline.test" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
        }
        let body: Data
        if url.path.contains("/tree/") {
            let file = variant.files[0]
            body = try! JSONSerialization.data(withJSONObject: [["type": "file", "path": file.path, "size": file.bytes, "lfs": ["oid": file.sha256!]]])
        } else if url.host == "missing.test" {
            body = Data("{}".utf8)
        } else {
            body = try! JSONSerialization.data(withJSONObject: ["sha": variant.identity.revision, "gated": url.host == "gated.test" ? "manual" : false] as [String: Any])
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("Qualified catalog refresh")
struct LocalCatalogTests {
    @Test func publicGatedAndOfflineCatalog() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogURLProtocol.self]
        let session = URLSession(configuration: config)
        let variant = testVariant()
        let publicClient = HuggingFaceClient(session: session, baseURL: URL(string: "https://public.test")!, secret: NoSecret())
        #expect(!(try await publicClient.refresh(variant).gated))
        let gated = HuggingFaceClient(session: session, baseURL: URL(string: "https://gated.test")!, secret: NoSecret())
        #expect(try await gated.refresh(variant).gated)
        let invalid = HuggingFaceClient(session: session, baseURL: URL(string: "https://missing.test")!, secret: NoSecret())
        await #expect(throws: Error.self) { _ = try await invalid.refresh(variant) }
        let offline = HuggingFaceClient(session: session, baseURL: URL(string: "https://offline.test")!, secret: NoSecret())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalCatalogStore(catalog: LocalCatalog(variants: [variant]), cacheURL: root.appendingPathComponent("catalog.json"), client: gated)
        let available = await store.refresh()
        #expect(available.variants.first?.gated == true)
        let cached = LocalCatalogStore(catalog: LocalCatalog(variants: [variant]), cacheURL: root.appendingPathComponent("catalog.json"), client: offline)
        let result = await cached.refresh()
        #expect(result.variants.first?.gated == true)
        #expect(!result.errors.isEmpty)
        let unknown = LocalVariant(id: "local:unknown:q4", name: "Unknown", repository: "org/unknown", license: "unknown", gated: false,
                                   identity: LocalModelIdentity(family: "unknown", quantization: "Q4", revision: variant.identity.revision, runtimeVersion: LocalRuntimeManager.runtimeVersion, configurations: []), files: variant.files)
        #expect(LocalCatalog(variants: [unknown]).variants.isEmpty)
        #expect(LocalFitnessPolicy.assess(variant: unknown, hardware: LocalHardwareSnapshot(arm64: true, macOSMajor: 15, physicalMemory: 16 * LocalFitnessPolicy.gib, recommendedWorkingSet: 12 * LocalFitnessPolicy.gib, memoryPressure: .normal, availableDiskBytes: 50 * Int64(LocalFitnessPolicy.gib)), remainingBytes: 1, runtimeReady: true).level == .unknown)
    }
}

private actor RetryDownloader: LocalFileDownloader {
    var calls: [String: Int] = [:]
    var failSecond = true
    func download(_ request: URLRequest, to destination: URL, progress: @escaping @Sendable (Int64) async throws -> Void) async throws {
        let file = destination.lastPathComponent
        calls[file, default: 0] += 1
        if file == "1.safetensors", failSecond { failSecond = false; throw GenerationError(.auth, "test gated access") }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("weights".utf8)
        try data.write(to: destination)
        try await progress(Int64(data.count))
    }
}

private actor BlockingDownloader: LocalFileDownloader {
    var started = false
    func download(_ request: URLRequest, to destination: URL, progress: @escaping @Sendable (Int64) async throws -> Void) async throws {
        started = true
        try await progress(1)
        try await Task.sleep(for: .seconds(10))
    }
}

@Suite("Local download safety")
struct LocalDownloadSafetyTests {
    @Test func unauthorizedRetryReusesVerifiedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let single = testVariant()
        let file = single.files[0]
        let second = LocalCheckpointFile(path: "transformer/1.safetensors", bytes: file.bytes, sha256: file.sha256)
        let variant = LocalVariant(id: single.id, name: single.name, repository: single.repository, license: single.license, gated: true, identity: single.identity, files: [file, second])
        let downloader = RetryDownloader()
        let library = LocalModelLibrary(paths: AppPaths(supportDirectory: root), client: HuggingFaceClient(secret: NoSecret()), downloader: downloader, capacity: { 50 * Int64(LocalFitnessPolicy.gib) }, validateLayout: { _, _ in })
        await #expect(throws: GenerationError.self) { try await library.download(variant) }
        #expect(!(await library.status(variant).isInstalled))
        #expect(await library.remainingBytes(variant) == file.bytes)
        try await library.download(variant)
        #expect(await library.status(variant).isInstalled)
        #expect(await downloader.calls["0.safetensors"] == 1)
        #expect(await downloader.calls["1.safetensors"] == 2)
    }

    @Test func duplicateTransferCancellationAndCapacity() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let variant = testVariant()
        let downloader = BlockingDownloader()
        let library = LocalModelLibrary(paths: AppPaths(supportDirectory: root), client: HuggingFaceClient(secret: NoSecret()), downloader: downloader, capacity: { LocalFitnessPolicy.diskReserveBytes + 10 }, validateLayout: { _, _ in })
        let active = Task { try await library.download(variant) }
        while !(await downloader.started) { try await Task.sleep(for: .milliseconds(10)) }
        await #expect(throws: GenerationError.self) { try await library.download(variant) }
        let another = testVariant(id: "local:other:q4")
        await #expect(throws: GenerationError.self) { try await library.download(another) }
        await library.cancel(variant)
        await #expect(throws: CancellationError.self) { try await active.value }
        #expect(await library.status(variant) == .cancelled)
        #expect(!(await library.status(another).isInstalled))
    }
}

private final class CustomCatalogURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let body: Data
        let isQwen = url.path.contains("qwen-image-2-1-turbo")
        if url.path.contains("/tree/") {
            let lfs = String(repeating: "b", count: 64)
            let git = String(repeating: "c", count: 40)
            let entries: [[String: Any]] = isQwen
                ? [
                    ["type": "file", "path": "README.md", "size": 40, "oid": git],
                    ["type": "file", "path": "model_index.json", "size": 5, "oid": git],
                    ["type": "file", "path": "processor/tokenizer.json", "size": 3, "oid": git],
                    ["type": "file", "path": "scheduler/scheduler_config.json", "size": 2, "oid": git],
                    ["type": "file", "path": "text_encoder/model.safetensors", "size": 10, "lfs": ["oid": lfs]],
                    ["type": "file", "path": "transformer/0.safetensors", "size": 100, "lfs": ["oid": lfs]],
                    ["type": "file", "path": "vae/0.safetensors", "size": 10, "lfs": ["oid": lfs]]
                ]
                : [
                    ["type": "file", "path": "README.md", "size": 40, "oid": git],
                    ["type": "file", "path": "text_encoder/model.safetensors", "size": 10, "lfs": ["oid": lfs]],
                    ["type": "file", "path": "tokenizer/tokenizer.json", "size": 4, "oid": git],
                    ["type": "file", "path": "transformer/0.safetensors", "size": 100, "lfs": ["oid": lfs]],
                    ["type": "file", "path": "vae/0.safetensors", "size": 10, "lfs": ["oid": lfs]]
                ]
            body = try! JSONSerialization.data(withJSONObject: entries)
        } else {
            let metadata: [String: Any] = isQwen
                ? [
                    "id": "mflux-community/qwen-image-2-1-turbo-mflux-q8",
                    "sha": String(repeating: "d", count: 40),
                    "gated": false,
                    "library_name": "mflux",
                    "tags": ["mflux", "license:other"],
                    "cardData": ["license": "other", "license_name": "qwen-research", "base_model": "Qwen/Qwen-Image-2.1-Turbo"]
                ]
                : [
                    "id": "mflux-community/flux2-klein-4b-mflux-q3",
                    "sha": String(repeating: "a", count: 40),
                    "gated": false,
                    "library_name": "mflux",
                    "tags": ["mflux", "license:apache-2.0"],
                    "cardData": ["license": "apache-2.0", "base_model": "black-forest-labs/FLUX.2-klein-4B"]
                ]
            body = try! JSONSerialization.data(withJSONObject: metadata)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("Custom local model links")
struct CustomLocalCatalogTests {
    @Test func addsPersistsAndRemovesModelFromLink() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CustomCatalogURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = HuggingFaceClient(session: session, baseURL: URL(string: "https://huggingface.co")!, secret: NoSecret())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let customURL = root.appendingPathComponent("custom.json")
        let bundled = testVariant()
        let store = LocalCatalogStore(catalog: LocalCatalog(variants: [bundled]), cacheURL: root.appendingPathComponent("catalog.json"), client: client, customURL: customURL)

        let added = try await store.addCustomModel(link: "https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q3/tree/main")
        #expect(added.id == "local:custom:mflux-community-flux2-klein-4b-mflux-q3")
        #expect(added.name == "FLUX.2 Klein 4B Q3")
        #expect(added.identity.family == "flux2-klein-4b")
        #expect(added.identity.quantization == "Q3")
        #expect(added.identity.revision == String(repeating: "a", count: 40))
        #expect(added.license == "apache-2.0")
        #expect(added.files.count == 4)
        #expect(added.requiredBytes == 124)
        #expect(added.isQualified)
        #expect(await store.cached().map(\.id) == [bundled.id, added.id])
        #expect(await store.customIDs() == [added.id])
        await #expect(throws: GenerationError.self) {
            _ = try await store.addCustomModel(link: "https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q3")
        }
        let reloaded = LocalCatalogStore(catalog: LocalCatalog(variants: [bundled]), cacheURL: root.appendingPathComponent("catalog.json"), client: client, customURL: customURL)
        #expect(await reloaded.cached().map(\.id) == [bundled.id, added.id])
        #expect(try await reloaded.removeCustomModel(id: added.id))
        #expect(await reloaded.cached().map(\.id) == [bundled.id])
        await #expect(throws: GenerationError.self) {
            _ = try await reloaded.removeCustomModel(id: bundled.id)
        }
    }

    @Test func addsQwenImageModelFromLink() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CustomCatalogURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = HuggingFaceClient(session: session, baseURL: URL(string: "https://huggingface.co")!, secret: NoSecret())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalCatalogStore(catalog: LocalCatalog(variants: [testVariant()]), cacheURL: root.appendingPathComponent("catalog.json"), client: client, customURL: root.appendingPathComponent("custom.json"))
        let added = try await store.addCustomModel(link: "https://huggingface.co/mflux-community/qwen-image-2-1-turbo-mflux-q8")
        #expect(added.identity.family == "qwen-image-2-1-turbo")
        #expect(added.identity.quantization == "Q8")
        #expect(added.name == "Qwen-Image 2.1 Turbo Q8")
        #expect(added.license == "qwen-research")
        #expect(added.files.contains { $0.path == "model_index.json" })
        #expect(added.files.contains { $0.path == "processor/tokenizer.json" })
        #expect(added.files.contains { $0.path == "scheduler/scheduler_config.json" })
        #expect(added.files.count == 6)
        #expect(added.identity.configurations.count == 1)
        #expect(added.identity.configurations[0].steps == 8)
        #expect(added.identity.configurations[0].width == 1024)
        #expect(added.isQualified)
    }

    @Test func parsesLinksAndRejectsUnsupportedFamilies() throws {
        #expect(try HuggingFaceClient.repositoryReference(from: "https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q4") == "mflux-community/flux2-klein-4b-mflux-q4")
        #expect(try HuggingFaceClient.repositoryReference(from: "mflux-community/z-image-turbo-mflux-q6") == "mflux-community/z-image-turbo-mflux-q6")
        #expect(throws: GenerationError.self) { try HuggingFaceClient.repositoryReference(from: "https://example.com/a/b") }
        #expect(throws: GenerationError.self) { try HuggingFaceClient.repositoryReference(from: "https://huggingface.co/mflux-community") }
        #expect(try LocalCatalogStore.identifyFamilyAndQuantization(repository: "mflux-community/z-image-turbo-mflux-q6") == ("z-image-turbo", "Q6"))
        #expect(try LocalCatalogStore.identifyFamilyAndQuantization(repository: "mflux-community/qwen-image-2-1-turbo-mflux-q8") == ("qwen-image-2-1-turbo", "Q8"))
        #expect(throws: GenerationError.self) { try LocalCatalogStore.identifyFamilyAndQuantization(repository: "mflux-community/flux2-klein-9b-mflux-q4") }
    }
}
