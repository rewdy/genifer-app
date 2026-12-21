import Foundation

/// Narrow provider-agnostic seam shared by OpenRouter and the local runtime.
public protocol ImageProvider: Sendable {
    var providerID: String { get }
    var source: ModelSource { get }

    func models() async throws -> [ModelInfo]
    func pricing(for modelID: String) async throws -> ModelPrice
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
    func generateText(_ request: TextRequest) async throws -> String
}

public extension ImageProvider {
    var source: ModelSource { .cloud }
}

public struct ProviderDiscovery: Sendable {
    public let providerID: String
    public let source: ModelSource
    public let models: [ModelInfo]
    public let error: GenerationError?
}

/// Aggregates independent backend catalogs and dispatches exact model identities.
public actor ModelRegistry {
    private let providers: [any ImageProvider]
    private var discoveries: [String: ProviderDiscovery] = [:]
    private var refreshID = UUID()

    public init(providers: [any ImageProvider]) {
        self.providers = providers
    }

    public func updateLocalModels(providerID: String, models: [ModelInfo]) {
        guard let provider = providers.first(where: { $0.providerID == providerID && $0.source == .local }) else { return }
        discoveries[provider.providerID] = ProviderDiscovery(providerID: providerID, source: .local, models: models.filter { $0.source == .local }, error: nil)
    }

    public func discoveryResults() -> [ProviderDiscovery] {
        providers.compactMap { discoveries[$0.providerID] }
    }

    public func refresh() async -> [ProviderDiscovery] {
        let id = UUID()
        refreshID = id
        let results = await withTaskGroup(of: ProviderDiscovery.self) { group in
            for provider in providers {
                group.addTask {
                    do {
                        let models = try await provider.models().filter { $0.source == provider.source }
                        return ProviderDiscovery(providerID: provider.providerID, source: provider.source,
                                                 models: models, error: nil)
                    } catch {
                        let failure = error as? GenerationError ?? GenerationError(.other, error.localizedDescription)
                        return ProviderDiscovery(providerID: provider.providerID, source: provider.source,
                                                 models: [], error: failure)
                    }
                }
            }
            var outcomes: [ProviderDiscovery] = []
            for await outcome in group { outcomes.append(outcome) }
            return outcomes
        }
        if refreshID == id {
            for result in results {
                if result.error != nil, let previous = discoveries[result.providerID] {
                    discoveries[result.providerID] = ProviderDiscovery(
                        providerID: result.providerID, source: result.source,
                        models: previous.models, error: result.error)
                } else {
                    discoveries[result.providerID] = result
                }
            }
        }
        return discoveryResults()
    }

    public func models() async throws -> [ModelInfo] {
        let results = await refresh()
        let combined = results.flatMap(\.models)
        if combined.isEmpty, let error = results.compactMap(\.error).first { throw error }
        return combined
    }

    private func route(for modelID: String) -> (any ImageProvider, ModelInfo)? {
        let matches = providers.compactMap { provider -> ((any ImageProvider), ModelInfo)? in
            guard let discovery = discoveries[provider.providerID], discovery.error == nil,
                  let model = discovery.models.first(where: { $0.id == modelID }) else { return nil }
            return (provider, model)
        }
        return matches.count == 1 ? matches.first : nil
    }

    public func pricing(for modelID: String) async throws -> ModelPrice {
        guard let (provider, model) = route(for: modelID) else { return .unknown }
        if model.source == .local { return .free }
        return try await provider.pricing(for: modelID)
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        guard let (provider, model) = route(for: request.modelID), model.source == request.source,
              model.availability.isReady, (request.source == .local) == request.modelID.hasPrefix("local:") else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: GenerationError(.invalidInput, "Model \"\(request.modelID)\" is unknown or unavailable. Select a ready model."))
            }
        }
        return provider.generate(request)
    }

    public func generateText(_ request: TextRequest) async throws -> String {
        guard !request.modelID.hasPrefix("local:") else {
            throw GenerationError(.invalidInput, "Local text generation is unavailable.")
        }
        if let (provider, model) = route(for: request.modelID), model.source == .cloud {
            return try await provider.generateText(request)
        }
        // Text models may not appear in image discovery. The cloud text provider is explicit.
        guard let provider = providers.first(where: { $0.source == .cloud }) else {
            throw GenerationError(.other, "No cloud text provider configured.")
        }
        return try await provider.generateText(request)
    }
}
