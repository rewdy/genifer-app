import CryptoKit
import Foundation
import Testing
@testable import GeniferCore

private struct ProviderSecret: SecretStore {
    func loadSecret() -> String? { nil }
    func saveSecret(_ value: String) throws {}
    func deleteSecret() throws {}
}

private struct ProviderDownloader: LocalFileDownloader {
    let data: Data
    func download(_ request: URLRequest, to destination: URL, progress: @escaping @Sendable (Int64) async throws -> Void) async throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination)
        try await progress(Int64(data.count))
    }
}

private final class ProviderNetwork: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var hits = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hits += 1
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

private struct ProviderWorkerProcess: LocalProcessRunning {
    let fails: Bool
    func run(executable: URL, arguments: [String], environment: [String: String], input: Data?,
             onLine: @escaping @Sendable (String) -> Void) async throws -> LocalProcessResult {
        let request = try JSONSerialization.jsonObject(with: input!) as! [String: Any]
        let workspace = URL(fileURLWithPath: request["workspace"] as! String)
        onLine(#"{"schema":1,"event":"status","message":"Loading model…"}"#)
        if fails {
            onLine(#"{"schema":1,"event":"failed","kind":"resource","message":"out of memory"}"#)
            return LocalProcessResult(status: 1, output: Data(), errors: Data())
        }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII=")!
        try png.write(to: workspace.appendingPathComponent("result.png"))
        let event: [String: Any] = ["schema": 1, "event": "completed", "output": "result.png", "seed": request["seed"]!,
                                    "modelID": request["modelID"]!, "revision": request["revision"]!, "runtime": request["runtime"]!,
                                    "configuration": request["configuration"]!]
        let json = try JSONSerialization.data(withJSONObject: event)
        onLine(String(decoding: json, as: UTF8.self))
        return LocalProcessResult(status: 0, output: json, errors: Data())
    }
}

private final class ProviderCloudCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func record() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private struct ProviderCloudSpy: ImageProvider {
    let providerID = "spy-cloud"
    let calls: ProviderCloudCalls
    func models() async throws -> [ModelInfo] { [ModelInfo(id: "cloud/a", name: "Cloud")] }
    func pricing(for modelID: String) async throws -> ModelPrice { calls.record(); return .unknown }
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        calls.record()
        return AsyncThrowingStream { $0.finish(throwing: GenerationError(.other, "cloud called")) }
    }
    func generateText(_ request: TextRequest) async throws -> String { calls.record(); return "cloud" }
}

@Suite("Local provider preflight")
struct LocalProviderTests {
    private let gib = LocalFitnessPolicy.gib

    private func makeVariant() -> LocalVariant {
        let tiny = LocalGenerationConfiguration(id: "tiny", width: 1, height: 1, aspectRatio: "1:1", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: Int64(gib))
        let large = LocalGenerationConfiguration(id: "large", width: 2, height: 1, aspectRatio: "2:1", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: 20 * Int64(gib))
        let data = Data("weights".utf8)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return LocalVariant(id: "local:provider:q4", name: "Provider", repository: "org/provider", license: "Apache-2.0", gated: false,
                            identity: LocalModelIdentity(family: "flux2-klein-4b", quantization: "Q4", revision: String(repeating: "a", count: 40),
                                                        runtimeVersion: LocalRuntimeManager.runtimeVersion, configurations: [large, tiny]),
                            files: [LocalCheckpointFile(path: "transformer/0.safetensors", bytes: Int64(data.count), sha256: hash)])
    }

    private func makeHardware(pressure: LocalMemoryPressure = .normal, workingSet: UInt64? = 12 * LocalFitnessPolicy.gib) -> LocalHardwareSnapshot {
        LocalHardwareSnapshot(arm64: true, macOSMajor: 15, physicalMemory: 16 * gib, recommendedWorkingSet: workingSet,
                              memoryPressure: pressure, availableDiskBytes: 50 * Int64(gib))
    }

    private func activateRuntime(_ paths: AppPaths) throws {
        let id = UUID().uuidString
        let python = paths.runtimeDirectory.appendingPathComponent(id).appendingPathComponent("venv/bin/python")
        try FileManager.default.createDirectory(at: python.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: python)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
        try JSONFileIO.save(LocalRuntimeManifest(version: 1, runtimeVersion: LocalRuntimeManager.runtimeVersion, installationID: id, installedAt: Date()), to: paths.runtimeManifestURL)
    }

    @Test func preflightRejectsUnavailableModelsAndNeverUsesCloudOrNetwork() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        ProviderNetwork.hits = 0
        let paths = AppPaths(supportDirectory: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProviderNetwork.self]
        let client = HuggingFaceClient(session: URLSession(configuration: configuration), secret: ProviderSecret())
        let variant = makeVariant()
        let library = LocalModelLibrary(paths: paths, client: client, downloader: ProviderDownloader(data: Data("weights".utf8)),
                                        capacity: { 50 * Int64(LocalFitnessPolicy.gib) }, validateLayout: { _, _ in })
        let runtime = LocalRuntimeManager(paths: paths, resources: LocalRuntimeResources(bootstrap: root.appendingPathComponent("uv"), requirements: root.appendingPathComponent("requirements.txt"), worker: root.appendingPathComponent("worker.py")), platform: { true })
        let worker = LocalWorkerSupervisor(worker: root.appendingPathComponent("worker.py"), process: ProviderWorkerProcess(fails: false))
        let hardware = ProviderHardwareBox(makeHardware())
        let provider = LocalMLXProvider(catalog: LocalCatalogStore(catalog: LocalCatalog(variants: [variant]), cacheURL: paths.localCatalogURL, client: client),
                                       library: library, runtime: runtime, worker: worker, hardware: { hardware.value })
        let cloudCalls = ProviderCloudCalls()
        let registry = ModelRegistry(providers: [ProviderCloudSpy(calls: cloudCalls), provider])
        let tiny = variant.identity.configurations[1]
        let large = variant.identity.configurations[0]
        func provenance(_ configuration: LocalGenerationConfiguration, revision: String = String(repeating: "a", count: 40), runtime: String = LocalRuntimeManager.runtimeVersion) -> LocalGenerationProvenance {
            LocalGenerationProvenance(modelID: variant.id, revision: revision, runtimeVersion: runtime, configuration: configuration)
        }
        func request(_ local: LocalGenerationProvenance?, modelID: String = variant.id) -> GenerationRequest {
            GenerationRequest(modelID: modelID, prompt: "x", seed: 42, source: .local, local: local)
        }
        func fails(_ stream: AsyncThrowingStream<GenerationEvent, Error>) async -> GenerationError? {
            do { for try await _ in stream {} ; return nil } catch { return error as? GenerationError }
        }

        // No runtime, model not downloaded.
        let uninstalled = try await registry.models()
        #expect(Set(uninstalled.map(\.id)) == [variant.id, "cloud/a"])
        #expect(uninstalled.first { $0.id == variant.id }?.availability.isReady == false)
        for bad in [request(nil), request(provenance(tiny)), request(provenance(tiny), modelID: "local:unknown:q4")] {
            #expect(await fails(provider.generate(bad))?.kind == .invalidInput)
        }
        #expect(await fails(registry.generate(request(provenance(tiny)))) != nil)

        // Installed and runtime ready.
        try await library.download(variant)
        try activateRuntime(paths)
        let ready = try await registry.models()
        #expect(ready.contains { $0.id == variant.id && $0.availability.isReady && $0.source == .local })
        #expect(try await registry.pricing(for: variant.id) == .free)
        var events: [GenerationEvent] = []
        let stream = await registry.generate(request(provenance(tiny)))
        for try await event in stream { events.append(event) }
        guard case .completed(let result) = events.last else {
            Issue.record("Expected completion, got \(events.last.map { "\($0)" } ?? "nothing")")
            return
        }
        #expect(result.seed == 42 && result.costUSD == 0 && result.mediaType == "image/png" && result.local == provenance(tiny))

        // Incompatible provenance and unfit configurations.
        for bad in [request(provenance(large)), request(provenance(tiny, runtime: "other")), request(provenance(tiny, revision: String(repeating: "b", count: 40)))] {
            #expect(await fails(provider.generate(bad))?.kind == .invalidInput)
        }
        hardware.value = makeHardware(pressure: .critical)
        #expect(await fails(provider.generate(request(provenance(tiny))))?.kind == .invalidInput)
        hardware.value = makeHardware()
        let failing = LocalMLXProvider(catalog: LocalCatalogStore(catalog: LocalCatalog(variants: [variant]), cacheURL: paths.localCatalogURL, client: client),
                                      library: library, runtime: runtime, worker: LocalWorkerSupervisor(worker: root.appendingPathComponent("worker.py"), process: ProviderWorkerProcess(fails: true)), hardware: { hardware.value })
        #expect(await fails(failing.generate(request(provenance(tiny))))?.kind == .generationFailed)
        #expect(await fails(registry.generate(GenerationRequest(modelID: "cloud/a", prompt: "x"))) != nil)

        #expect(cloudCalls.value == 1)
        #expect(ProviderNetwork.hits == 0)
    }
}

private final class ProviderHardwareBox: @unchecked Sendable {
    var value: LocalHardwareSnapshot
    init(_ value: LocalHardwareSnapshot) { self.value = value }
}
