import Foundation
import ImageIO

public struct LocalModelPresentation: Sendable {
    public let variant: LocalVariant
    public let status: LocalInstallStatus
    public let fitness: LocalFitness
    public let runtimeReady: Bool
    public let isCustom: Bool
}

public actor LocalMLXProvider: ImageProvider {
    public nonisolated let providerID = "local-mlx"
    public nonisolated let source: ModelSource = .local
    private let catalog: LocalCatalogStore
    private let library: LocalModelLibrary
    private let runtime: LocalRuntimeManager
    private let worker: LocalWorkerSupervisor
    private let hardware: @Sendable () -> LocalHardwareSnapshot
    private var variants: [LocalVariant] = []
    private var reconciled = false
    private var generationActive = false

    public init(catalog: LocalCatalogStore, library: LocalModelLibrary, runtime: LocalRuntimeManager,
                worker: LocalWorkerSupervisor, hardware: @escaping @Sendable () -> LocalHardwareSnapshot) {
        self.catalog = catalog; self.library = library; self.runtime = runtime; self.worker = worker; self.hardware = hardware
    }

    public func models() async throws -> [ModelInfo] {
        if variants.isEmpty { variants = await catalog.cached() }
        if !reconciled { await library.reconcile(variants); reconciled = true }
        let details = await presentations()
        return details.map { detail in
            let availability: ModelAvailability
            if detail.status.isInstalled, detail.runtimeReady, detail.fitness.canRun { availability = .ready }
            else if case .downloading(let received, let total) = detail.status { availability = .downloading(progress: Double(received) / Double(total)) }
            else if !detail.fitness.canRun { availability = .unavailable(reason: detail.fitness.reason) }
            else if detail.status.isInstalled { availability = .unavailable(reason: "Set up the local runtime.") }
            else { availability = .notDownloaded(bytes: detail.variant.requiredBytes) }
            return detail.variant.model(availability: availability)
        }
    }

    public func refreshCatalog() async -> [String: String] {
        let refreshed = await catalog.refresh()
        variants = refreshed.variants
        return refreshed.errors
    }

    public func presentations() async -> [LocalModelPresentation] {
        if variants.isEmpty { variants = await catalog.cached() }
        let ready = await runtime.readyPython() != nil
        let snapshot = hardware()
        let customIDs = await catalog.customIDs()
        var presentations: [LocalModelPresentation] = []
        for variant in variants {
            let status = await library.status(variant)
            let remaining = status.isInstalled ? 0 : await library.remainingBytes(variant)
            let fitness = LocalFitnessPolicy.assess(variant: variant, hardware: snapshot, remainingBytes: remaining, runtimeReady: ready)
            presentations.append(LocalModelPresentation(variant: variant, status: status, fitness: fitness, runtimeReady: ready, isCustom: customIDs.contains(variant.id)))
        }
        return presentations
    }

    public func addCustomModel(link: String) async throws {
        _ = try await catalog.addCustomModel(link: link)
        variants = await catalog.cached()
    }

    public func removeCustomModel(modelID: String) async throws {
        if variants.isEmpty { variants = await catalog.cached() }
        guard let variant = variants.first(where: { $0.id == modelID }) else { return }
        try await library.remove(variant)
        _ = try await catalog.removeCustomModel(id: modelID)
        variants.removeAll { $0.id == modelID }
    }

    public func install(modelID: String, onStatus: @escaping @Sendable (String) -> Void) async throws {
        guard let detail = await presentations().first(where: { $0.variant.id == modelID }), detail.fitness.canRun else {
            throw GenerationError(.invalidInput, "This local model has no fitting qualified configuration.")
        }
        if !detail.runtimeReady { _ = try await runtime.install(onStatus: onStatus) }
        try Task.checkCancellation()
        guard let detail = await presentations().first(where: { $0.variant.id == modelID }), detail.fitness.canRun else {
            throw GenerationError(.invalidInput, "Available memory or disk space changed. Try again when the model fits.")
        }
        onStatus("Downloading checkpoint…")
        try await library.download(detail.variant)
    }

    public func cancelInstall(modelID: String) async {
        await runtime.cancel()
        if let variant = variants.first(where: { $0.id == modelID }) { await library.cancel(variant) }
    }

    public func remove(modelID: String) async throws {
        guard let variant = variants.first(where: { $0.id == modelID }) else { return }
        try await library.remove(variant)
    }

    public func pricing(for modelID: String) async throws -> ModelPrice { .free }
    public func generateText(_ request: TextRequest) async throws -> String { throw GenerationError(.invalidInput, "Local text generation is unavailable.") }

    public nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let result = try await run(request) { continuation.yield($0) }
                    try Task.checkCancellation()
                    continuation.yield(.completed(result))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ request: GenerationRequest, update: @escaping @Sendable (GenerationEvent) -> Void) async throws -> GenerationResult {
        guard !generationActive else { throw GenerationError(.invalidInput, "A local generation is already active.") }
        generationActive = true
        defer { generationActive = false }
        guard request.source == .local, !request.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let local = request.local, local.modelID == request.modelID,
              let detail = await presentations().first(where: { $0.variant.id == request.modelID }),
              detail.status.isInstalled, detail.runtimeReady, detail.fitness.configurations.contains(local.configuration),
              local.revision == detail.variant.identity.revision, local.runtimeVersion == detail.variant.identity.runtimeVersion,
              request.background.isEmpty || request.background == "opaque", request.outputFormat.isEmpty || request.outputFormat == "png",
              request.seed.map({ $0 >= 0 && $0 <= Int64(UInt32.max) }) ?? true,
              request.referenceImages.count <= local.configuration.maximumReferences,
              let python = await runtime.readyPython() else {
            throw GenerationError(.invalidInput, "Local model, runtime, or configuration is unavailable. Install or select a fitting model and try again.")
        }
        for reference in request.referenceImages {
            guard detail.variant.identity.referenceMediaTypes.contains(reference.mediaType),
                  let imageSource = CGImageSourceCreateWithData(reference.data as CFData, nil), CGImageSourceGetType(imageSource) as String? == "public.png",
                  let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
                  image.width >= detail.variant.identity.referenceMinWidth, image.height >= detail.variant.identity.referenceMinHeight,
                  image.width * image.height <= (local.configuration.maximumReferencePixels ?? 0) else {
                throw GenerationError(.invalidInput, "Reference is outside the qualified PNG dimensions.")
            }
        }
        let snapshot = try await library.acquire(detail.variant)
        do {
            let result = try await worker.generate(request: request, variant: detail.variant, snapshot: snapshot, python: python, update: update)
            await library.release(detail.variant)
            return result
        } catch {
            await library.release(detail.variant)
            throw error
        }
    }
}
