import Foundation
import Testing
@testable import GeniferCore

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("genifer-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Storage, Sanitizer & Saver")
struct StorageAndWorkflowTests {
    @Test func stateUpdatesPreserveSiblingFieldsAndHandleCorruption() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateStore = StateStore(url: dir.appendingPathComponent("state.json"))
        try Data("{corrupt json".utf8).write(to: stateStore.url)
        #expect(stateStore.load() == AppState())

        try stateStore.update {
            $0.lastModelID = "m1"
            $0.lastAspectRatio = "16:9"
            $0.lastTransparentBackground = true
        }
        let afterFav = try stateStore.update {
            $0.favorites = ["z", "a", "a"]
        }
        #expect(afterFav.lastModelID == "m1")
        #expect(afterFav.lastAspectRatio == "16:9")
        #expect(afterFav.lastTransparentBackground == true)
        #expect(afterFav.favorites == ["a", "z"])
    }

    @Test func pricingCacheTTLAndVersionCheck() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = PricingCacheStore(url: dir.appendingPathComponent("pricing-cache.json"))
        let now = Date()
        try store.save(PricingCache(fetchedAt: now, prices: ["m": .perImage(usd: 0.02)]))
        let loaded = store.load()
        #expect(loaded.isFresh(at: now.addingTimeInterval(3600)))
        #expect(!loaded.isFresh(at: now.addingTimeInterval(PricingCache.ttl + 1)))

        try Data(#"{"version":999,"prices":{}}"#.utf8).write(to: store.url)
        #expect(store.load().prices.isEmpty)
    }

    @Test func outputDirResolutionAndWritability() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let home = dir.appendingPathComponent("home", isDirectory: true)
        let expanded = OutputDirResolver.resolve(raw: "~/renders", homeDirectory: home)
        #expect(expanded.path == home.appendingPathComponent("renders").path)

        let validated = try OutputDirResolver.validateWritable(raw: "~/renders", homeDirectory: home)
        #expect(FileManager.default.fileExists(atPath: validated.path))

        let blockerFile = dir.appendingPathComponent("not-a-dir")
        try Data("x".utf8).write(to: blockerFile)
        #expect(throws: GenerationError.self) {
            try OutputDirResolver.validateWritable(raw: blockerFile.path)
        }
    }

    @Test func filenameSanitizerRules() {
        #expect(FilenameSanitizer.sanitize("red fox / snow!.png") == "red fox snow")
        #expect(FilenameSanitizer.sanitize("...///...") == "")
        #expect(FilenameSanitizer.sanitize("   hello   world--  ") == "hello world")
        let long = String(repeating: "a", count: 100)
        #expect(FilenameSanitizer.sanitize(long).count == FilenameSanitizer.maxLength)
    }

    @Test func imageSaverExtensionsAndCollisionAvoidance() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = try ImageSaver.save(data: Data("1".utf8), mediaType: "image/gif", into: dir, baseName: "anim")
        let second = try ImageSaver.save(data: Data("2".utf8), mediaType: "image/gif", into: dir, baseName: "anim")
        let svg = try ImageSaver.save(data: Data("<svg/>".utf8), mediaType: "image/svg+xml", into: dir, baseName: "vec")
        #expect(first.lastPathComponent == "anim.gif")
        #expect(second.lastPathComponent == "anim-1.gif")
        #expect(svg.lastPathComponent == "vec.svg")
    }

    @Test func generationServiceSmartNameFallbackAndHistory() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        struct StubProvider: ImageProvider {
            let providerID = "stub"
            let failText: Bool
            func models() async throws -> [ModelInfo] {
                [ModelInfo(id: "stub/m", name: "Stub")]
            }
            func pricing(for modelID: String) async throws -> ModelPrice { .free }
            func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
                AsyncThrowingStream { c in
                    c.yield(.status("Generating..."))
                    c.yield(.completed(GenerationResult(data: Data("img".utf8), mediaType: "image/png", costUSD: 0.01, seed: 123)))
                    c.finish()
                }
            }
            func generateText(_ request: TextRequest) async throws -> String {
                if failText { throw GenerationError(.other, "boom") }
                return "sunset mountain.png"
            }
        }

        let historyStore = HistoryStore(url: dir.appendingPathComponent("history-cache.json"))
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        let registry = ModelRegistry(providers: [StubProvider(failText: true)])
        _ = try await registry.models()
        let service = GenerationService(registry: registry, historyStore: historyStore)
        let outcome = await service.run(
            draft: Draft(prompt: "sunset", modelID: "stub/m"),
            outputDirectory: outDir,
            smartFilenames: SmartFilenameOptions(enabled: true, modelID: "text/m"),
            recordHistory: true,
            onEvent: { _ in }
        )
        #expect(outcome.isSuccess)
        #expect(outcome.seed == 123)
        #expect(outcome.path?.pathExtension == "png")
        #expect(historyStore.load().entries.count == 1)

        // Opt-out history does not record.
        let reg2 = ModelRegistry(providers: [StubProvider(failText: false)])
        _ = try await reg2.models()
        let svc2 = GenerationService(registry: reg2, historyStore: historyStore)
        let out2 = await svc2.run(
            draft: Draft(prompt: "mountain", modelID: "stub/m"),
            outputDirectory: outDir,
            smartFilenames: SmartFilenameOptions(enabled: true, modelID: "text/m"),
            recordHistory: false,
            onEvent: { _ in }
        )
        #expect(out2.path?.lastPathComponent == "sunset mountain.png")
        #expect(historyStore.load().entries.count == 1)
    }

    @Test func keychainStoreRoundTrip() throws {
        let store = KeychainStore(
            service: "com.genifer.app.tests.\(UUID().uuidString)",
            account: "test-key"
        )
        defer { try? store.deleteSecret() }

        #expect(store.loadSecret() == nil)
        try store.saveSecret("sk-first")
        #expect(store.loadSecret() == "sk-first")
        try store.saveSecret("sk-second")
        #expect(store.loadSecret() == "sk-second")
        try store.deleteSecret()
        #expect(store.loadSecret() == nil)
    }
}
