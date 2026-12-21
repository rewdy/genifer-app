import Foundation

/// Narrow provider-agnostic seam implemented by OpenRouter (Pass 1) and future local runtimes (Pass 2).
public protocol ImageProvider: Sendable {
    var providerID: String { get }

    func models() async throws -> [ModelInfo]
    func pricing(for modelID: String) async throws -> ModelPrice
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>
    func generateText(_ request: TextRequest) async throws -> String
}

/// Aggregates one or more `ImageProvider` backends into a single model catalog and dispatch seam.
public actor ModelRegistry {
    private let providers: [any ImageProvider]
    private var modelProviderIndex: [String: any ImageProvider] = [:]

    public init(providers: [any ImageProvider]) {
        self.providers = providers
    }

    public func models() async throws -> [ModelInfo] {
        var combined: [ModelInfo] = []
        var newIndex: [String: any ImageProvider] = [:]
        var lastError: Error?

        for provider in providers {
            do {
                let list = try await provider.models()
                for model in list {
                    combined.append(model)
                    newIndex[model.id] = provider
                }
            } catch {
                lastError = error
            }
        }

        if combined.isEmpty, let lastError {
            throw lastError
        }
        modelProviderIndex = newIndex
        return combined
    }

    public func pricing(for modelID: String) async throws -> ModelPrice {
        guard let provider = providerFor(modelID: modelID) else {
            return .unknown
        }
        return try await provider.pricing(for: modelID)
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        guard let provider = providerFor(modelID: request.modelID) else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: GenerationError(.other, "Unknown model \"\(request.modelID)\""))
            }
        }
        return provider.generate(request)
    }

    public func generateText(_ request: TextRequest) async throws -> String {
        guard let provider = providers.first else {
            throw GenerationError(.other, "No provider configured.")
        }
        if let mapped = modelProviderIndex[request.modelID] {
            return try await mapped.generateText(request)
        }
        return try await provider.generateText(request)
    }

    private func providerFor(modelID: String) -> (any ImageProvider)? {
        modelProviderIndex[modelID] ?? providers.first
    }
}
