import Foundation
import Testing
@testable import GeniferCore

@Suite("Local model routing")
struct LocalRoutingTests {
    private struct Provider: ImageProvider {
        let providerID: String
        let source: ModelSource
        let fails: Bool
        let onGenerate: @Sendable () -> Void
        let onText: @Sendable () -> Void

        func models() async throws -> [ModelInfo] {
            if fails { throw GenerationError(.noAPIKey) }
            return [ModelInfo(id: source == .cloud ? "cloud/model" : "local:flux:q4", name: "Model", source: source)]
        }
        func pricing(for modelID: String) async throws -> ModelPrice { .perImage(usd: 1) }
        func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
            onGenerate()
            return AsyncThrowingStream { $0.finish() }
        }
        func generateText(_ request: TextRequest) async throws -> String {
            onText()
            return "cloud name"
        }
    }

    @Test func missingCloudCredentialsPreserveLocalDiscoveryAndExactRouting() async throws {
        let registry = ModelRegistry(providers: [
            Provider(providerID: "cloud", source: .cloud, fails: true, onGenerate: { Issue.record("Unexpected cloud generation") }, onText: { Issue.record("Unexpected cloud text") }),
            Provider(providerID: "local", source: .local, fails: false, onGenerate: {}, onText: { Issue.record("Unexpected local text") })
        ])
        let models = try await registry.models()
        #expect(models.map(\.id) == ["local:flux:q4"])
        let discoveries = await registry.discoveryResults()
        #expect(discoveries.first?.error?.kind == .noAPIKey)
        #expect(try await registry.pricing(for: "local:flux:q4") == .free)
        for request in [GenerationRequest(modelID: "local:unknown:q4", prompt: "x", source: .local),
                        GenerationRequest(modelID: "unknown", prompt: "x"),
                        GenerationRequest(modelID: "local:flux:q4", prompt: "x")] {
            let events = await registry.generate(request)
            await #expect(throws: GenerationError.self) { for try await _ in events {} }
        }
        await #expect(throws: GenerationError.self) {
            _ = try await registry.generateText(TextRequest(modelID: "local:flux:q4", prompt: "x"))
        }
    }

    @Test func localFavoritesRemainWithinInstalledAndAvailableGroups() {
        let installed = ModelInfo(id: "local:flux:q4", name: "Flux Q4", source: .local)
        let available = ModelInfo(id: "local:flux:q6", name: "Flux Q6", source: .local)
        let favoriteInstalled = ModelInfo(id: "local:z:q4", name: "Z Q4", source: .local)
        let cloud = ModelInfo(id: "cloud/model", name: "Cloud")
        var filters = PickerFilters(source: .local)
        let matches = PickerFilters.visibleModels(from: [cloud, available, installed, favoriteInstalled], favorites: [available.id, favoriteInstalled.id], filters: filters, searchText: "", installedLocalIDs: [installed.id, favoriteInstalled.id])
        #expect(matches.map(\.id) == [favoriteInstalled.id, installed.id, available.id])
        filters.seed = true
        filters.clear()
        #expect(filters.source == .local)
        #expect(!filters.hasActiveFilters)
    }

    @Test func qualifiedLocalConfigurationRoundTripsAndDeterminesCapabilities() throws {
        let config = LocalGenerationConfiguration(id: "small", width: 512, height: 512, aspectRatio: "1:1", steps: 4,
                                                  guidance: 1, cacheLimitBytes: 1_073_741_824, peakMemoryBytes: 5_000_000_000)
        let identity = LocalModelIdentity(family: "FLUX.2 Klein 4B", quantization: "Q4", revision: "revision", runtimeVersion: "runtime", configurations: [config])
        let model = ModelInfo(id: "local:flux2-klein:q4", name: "FLUX.2", source: .local,
                              capabilities: Capabilities(acceptsReferenceImages: true, outputFormats: ["svg", "gif"], supportsTransparentBackground: true, supportsAnimatedGIF: true), localIdentity: identity)
        let decoded = try JSONDecoder().decode(ModelInfo.self, from: JSONEncoder().encode(model))
        #expect(decoded == model)
        #expect(model.capabilities.outputFormats == ["png"])
        #expect(model.capabilities.supportsSeed)
        #expect(!model.capabilities.acceptsReferenceImages)
        #expect(!model.capabilities.supportsTransparentBackground)
        let provenance = LocalGenerationProvenance(modelID: model.id, revision: identity.revision, runtimeVersion: identity.runtimeVersion, configuration: config)
        let request = try Draft(prompt: "x", modelID: model.id, source: .local, local: provenance).makeRequest()
        #expect(request.local == provenance)
        #expect(request.source == .local)
    }
}

@Suite("Local results and naming")
struct LocalResultWorkflowTests {
    private struct LocalProvider: ImageProvider {
        let providerID = "local"
        let source: ModelSource = .local
        let identity: LocalGenerationProvenance
        func models() async throws -> [ModelInfo] { [ModelInfo(id: identity.modelID, name: "Flux", source: .local)] }
        func pricing(for modelID: String) async throws -> ModelPrice { .free }
        func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
            AsyncThrowingStream { c in
                c.yield(.completed(GenerationResult(data: Data("image".utf8), mediaType: "image/png", seed: 75, local: identity)))
                c.finish()
            }
        }
        func generateText(_ request: TextRequest) async throws -> String { Issue.record("Local text call"); return "" }
    }
    private struct CloudProvider: ImageProvider {
        let providerID = "cloud"
        func models() async throws -> [ModelInfo] { [] }
        func pricing(for modelID: String) async throws -> ModelPrice { .unknown }
        func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
            Issue.record("Unexpected cloud generation"); return AsyncThrowingStream { $0.finish() }
        }
        func generateText(_ request: TextRequest) async throws -> String { Issue.record("Local prompt sent to cloud naming"); return "wrong" }
    }
    @Test func localNamingAndHistoryUseOriginalSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = LocalGenerationConfiguration(id: "small", width: 512, height: 512, aspectRatio: "1:1", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: 100)
        let local = LocalGenerationProvenance(modelID: "local:flux:q4", revision: "revision", runtimeVersion: "runtime", configuration: config)
        let registry = ModelRegistry(providers: [CloudProvider(), LocalProvider(identity: local)])
        _ = try await registry.models()
        let history = HistoryStore(url: root.appendingPathComponent("history.json"))
        let service = GenerationService(registry: registry, historyStore: history, now: { Date(timeIntervalSince1970: 0) })
        let draft = Draft(prompt: "private prompt", modelID: local.modelID, source: .local, local: local)
        let options = SmartFilenameOptions(enabled: true, modelID: "text/model")
        let first = await service.run(draft: draft, outputDirectory: root, smartFilenames: options, recordHistory: true, onEvent: { _ in })
        let second = await service.run(draft: draft, outputDirectory: root, smartFilenames: options, recordHistory: false, onEvent: { _ in })
        #expect(first.isSuccess && second.isSuccess)
        #expect(first.source == .local && first.local == local && first.seed == 75)
        #expect(first.path != second.path)
        #expect(history.load().entries.count == 1)
        #expect(history.load().entries.first?.modelSource == .local)
        #expect(history.load().entries.first?.local == local)
        #expect(history.load().entries.first?.seed == 75)
        #expect(history.load().entries.first?.outputFormat == "png")
        let sameInstant = GenerationService(registry: registry, historyStore: history, now: { Date(timeIntervalSince1970: 0) })
        let third = await sameInstant.run(draft: draft, outputDirectory: root, smartFilenames: options, recordHistory: false, onEvent: { _ in })
        let fourth = await sameInstant.run(draft: draft, outputDirectory: root, smartFilenames: options, recordHistory: false, onEvent: { _ in })
        #expect(Set([first.path, second.path, third.path, fourth.path].compactMap { $0?.lastPathComponent }).count == 4)
    }

    @Test func failedAndCancelledLocalRunsCreateNoHistoryOrFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = LocalGenerationConfiguration(id: "small", width: 512, height: 512, aspectRatio: "1:1", steps: 4, guidance: 1, cacheLimitBytes: 1, peakMemoryBytes: 100)
        let local = LocalGenerationProvenance(modelID: "local:flux:q4", revision: "revision", runtimeVersion: "runtime", configuration: config)
        let history = HistoryStore(url: root.appendingPathComponent("history.json"))
        let output = root.appendingPathComponent("output", isDirectory: true)
        let draft = Draft(prompt: "private prompt", modelID: local.modelID, source: .local, local: local)
        enum Outcome { case failed, cancelled, slow }
        struct FailingProvider: ImageProvider {
            let providerID = "local"
            let source: ModelSource = .local
            let outcome: Outcome
            func models() async throws -> [ModelInfo] { [ModelInfo(id: "local:flux:q4", name: "Flux", source: .local)] }
            func pricing(for modelID: String) async throws -> ModelPrice { .free }
            func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
                AsyncThrowingStream { continuation in
                    switch outcome {
                    case .failed:
                        continuation.yield(.status("Loading model…"))
                        continuation.finish(throwing: GenerationError(.generationFailed, "out of memory"))
                    case .cancelled:
                        continuation.finish(throwing: GenerationError(.cancelled))
                    case .slow:
                        let task = Task {
                            continuation.yield(.status("Denoising…"))
                            try await Task.sleep(for: .seconds(30))
                            continuation.finish(throwing: GenerationError(.cancelled))
                        }
                        continuation.onTermination = { _ in task.cancel() }
                    }
                }
            }
            func generateText(_ request: TextRequest) async throws -> String { Issue.record("Local prompt sent to cloud naming"); return "" }
        }
        for outcome in [Outcome.failed, .cancelled] {
            let registry = ModelRegistry(providers: [FailingProvider(outcome: outcome)])
            _ = try await registry.models()
            let service = GenerationService(registry: registry, historyStore: history, now: { Date(timeIntervalSince1970: 0) })
            let result = await service.run(draft: draft, outputDirectory: output, smartFilenames: SmartFilenameOptions(enabled: true, modelID: "text/model"), recordHistory: true, onEvent: { _ in })
            #expect(!result.isSuccess)
            #expect(result.failure == (outcome == .cancelled ? .cancelled : .generationFailed))
        }
        let registry = ModelRegistry(providers: [FailingProvider(outcome: .slow)])
        _ = try await registry.models()
        let service = GenerationService(registry: registry, historyStore: history, now: { Date(timeIntervalSince1970: 0) })
        let task = Task { await service.run(draft: draft, outputDirectory: output, smartFilenames: SmartFilenameOptions(enabled: true, modelID: "text/model"), recordHistory: true, onEvent: { _ in }) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let cancelled = await task.value
        #expect(cancelled.failure == .cancelled)
        #expect(history.load().entries.isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: output.path))?.isEmpty != false)
    }
}
