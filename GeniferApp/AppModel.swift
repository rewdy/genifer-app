import Foundation
import SwiftUI
import AppKit
import QuickLookUI
import GeniferCore

enum SidebarTab: String, CaseIterable, Identifiable {
    case models = "Models"
    case history = "History"
    var id: String { rawValue }
}

@Observable
@MainActor
final class AppModel {
    // MARK: - Persistent stores & services
    let paths: AppPaths
    let settingsStore: SettingsStore
    let stateStore: StateStore
    let pricingStore: PricingCacheStore
    let historyStore: HistoryStore
    let keychain: KeychainStore
    let hfKeychain: KeychainStore
    let localProvider: LocalMLXProvider
    let memoryPressure: LocalMemoryPressureMonitor
    let openRouter: OpenRouterClient
    let registry: ModelRegistry
    let generationService: GenerationService

    // MARK: - App state
    var settings: AppSettings
    var appState: AppState
    var historyEntries: [HistoryEntry] = []
    var prices: [String: ModelPrice] = [:]
    var pricingLoadingIDs: Set<String> = []
    var hasAPIKey: Bool = false
    var hasHFToken = false
    var localDetails: [String: LocalModelPresentation] = [:]
    var localTasks: [String: Task<Void, Never>] = [:]
    var installMessages: [String: String] = [:]
    var localCatalogError: String?
    var cloudDiscoveryError: GenerationError?
    var localDiskBytes: Int64 = 0
    private var lastResultDraft: Draft?
    private var blockedLocalReuse = false
    private var localPollTask: Task<Void, Never>?
    var source: ModelSource { appState.lastSource }
    var fittingConfigurations: [LocalGenerationConfiguration] { selectedModelID.flatMap { localDetails[$0]?.fitness.configurations } ?? [] }
    var canVarySeed: Bool { lastOutcome?.source == .local || selectedModel?.capabilities.supportsSeed == true }

    // MARK: - Model browser
    var sidebarTab: SidebarTab = .models
    var models: [ModelInfo] = []
    var selectedModelID: String?
    var searchText: String = ""
    var historySearchText: String = ""
    var filters = PickerFilters()
    var isLoadingModels: Bool = false
    var discoveryError: GenerationError?

    // MARK: - Composer & draft
    var draft = Draft()
    var seedLocked: Bool = false
    var seedText: String = ""
    var inlineWarning: String?
    var statusMessage: String?

    // Inline Up/Down history recall state
    private var recallIndex: Int?
    private var recallStash: String?

    // MARK: - Generation & result
    var isGenerating: Bool = false
    var progressLabel: String = "Generating..."
    var progressFraction: Double?
    var lastOutcome: GenerationOutcome?
    var activeResultModelID: String?
    private var activeGenerationTask: Task<Void, Never>?
    private var pricingTask: Task<Void, Never>?
    private var didStart = false

    init(paths: AppPaths = .live(), credentialService: String = "com.genifer.app", cloudBaseURL: URL = OpenRouterClient.defaultBaseURL) {
        self.paths = paths
        let settingsStore = SettingsStore(url: paths.settingsURL)
        let stateStore = StateStore(url: paths.stateURL)
        let pricingStore = PricingCacheStore(url: paths.pricingCacheURL)
        let historyStore = HistoryStore(url: paths.historyURL)
        let keychain = KeychainStore(service: credentialService)

        self.settingsStore = settingsStore
        self.stateStore = stateStore
        self.pricingStore = pricingStore
        self.historyStore = historyStore
        self.keychain = keychain
        let hfKeychain = KeychainStore.huggingFace(service: credentialService)
        self.hfKeychain = hfKeychain
        self.hasHFToken = hfKeychain.hasSecret

        self.settings = settingsStore.load()
        self.appState = stateStore.load()
        self.historyEntries = historyStore.load().entries
        self.prices = pricingStore.load().prices
        self.hasAPIKey = keychain.hasSecret

        let openRouter = OpenRouterClient(baseURL: cloudBaseURL, apiKeyProvider: { keychain.loadSecret() })
        self.openRouter = openRouter
        let resources = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("LocalRuntime", isDirectory: true)
        let runtimeResources = LocalRuntimeResources(bootstrap: resources.appendingPathComponent("uv"), requirements: resources.appendingPathComponent("requirements.txt"), worker: resources.appendingPathComponent("worker.py"))
        let pressure = LocalMemoryPressureMonitor()
        self.memoryPressure = pressure
        let hardware: @Sendable () -> LocalHardwareSnapshot = { LocalHardwareSnapshot.live(volume: paths.modelsDirectory, pressure: pressure.current) }
        let runtime = LocalRuntimeManager(paths: paths, resources: runtimeResources, platform: { let value = hardware(); return value.arm64 && value.macOSMajor >= 15 })
        let worker = LocalWorkerSupervisor(worker: runtimeResources.worker)
        let hf = HuggingFaceClient(secret: hfKeychain)
        let catalog = (try? LocalCatalog(data: Data(contentsOf: resources.appendingPathComponent("catalog.json")))) ?? LocalCatalog(variants: [])
        let catalogStore = LocalCatalogStore(catalog: catalog, cacheURL: paths.localCatalogURL, client: hf, customURL: paths.customLocalCatalogURL)
        let library = LocalModelLibrary(paths: paths, client: hf, capacity: { hardware().availableDiskBytes }, validateLayout: { variant, snapshot in
            guard let python = await runtime.readyPython() else { throw GenerationError(.invalidInput, "Set up the local runtime first.") }
            try await worker.validate(variant: variant, snapshot: snapshot, python: python)
        })
        let localProvider = LocalMLXProvider(catalog: catalogStore, library: library, runtime: runtime, worker: worker, hardware: hardware)
        self.localProvider = localProvider
        let registry = ModelRegistry(providers: [openRouter, localProvider])
        self.registry = registry
        self.generationService = GenerationService(registry: registry, historyStore: historyStore)
        self.draft.source = self.appState.lastSource
    }

    // MARK: - Computed

    var selectedModel: ModelInfo? {
        guard let selectedModelID else { return nil }
        return models.first { $0.id == selectedModelID && $0.source == source }
    }

    var visibleModels: [ModelInfo] {
        var scoped = filters
        scoped.source = source
        return PickerFilters.visibleModels(from: models, favorites: appState.favoriteSet, filters: scoped,
                                           searchText: searchText, installedLocalIDs: Set(localDetails.values.filter { $0.status.isInstalled }.map { $0.variant.id }))
    }

    var filteredHistory: [HistoryEntry] {
        let query = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return historyEntries }
        return historyEntries.filter {
            $0.prompt.lowercased().contains(query) || $0.modelID.lowercased().contains(query)
        }
    }

    var activePrice: ModelPrice {
        guard let id = selectedModelID else { return .unknown }
        return prices[id] ?? .unknown
    }

    var isTransparentEnabled: Bool {
        draft.background == "transparent"
    }

    var isAnimatedGIFEnabled: Bool {
        draft.outputFormat == "gif"
    }

    var canGenerate: Bool {
        guard !isGenerating, !blockedLocalReuse,
              let model = selectedModel,
              model.availability.isReady else { return false }
        guard !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if source == .cloud { return hasAPIKey && cloudDiscoveryError == nil }
        guard let local = draft.local, fittingConfigurations.contains(local.configuration), local.modelID == model.id,
              draft.referenceImages.count <= local.configuration.maximumReferences,
              draft.seed.map({ $0 >= 0 && $0 <= Int64(UInt32.max) }) ?? true else { return false }
        for reference in draft.referenceImages {
            guard let info = try? ReferenceValidator.inspect(reference.data),
                  info.width * info.height <= (local.configuration.maximumReferencePixels ?? 0) else { return false }
        }
        return (try? ReferenceValidator.validate(capabilities: model.capabilities, references: draft.referenceImages, requireMinimum: true)) != nil
    }

    var resolvedOutputDirectory: URL {
        OutputDirResolver.resolve(raw: settings.outputDir)
    }

    var generateButtonTitle: String {
        if source == .local { return "Generate · On-device" }
        if let hint = activePrice.buttonHint {
            return "Generate · \(hint)"
        }
        return "Generate"
    }

    func modelName(for modelID: String) -> String {
        models.first(where: { $0.id == modelID })?.name ?? modelID
    }

    // MARK: - Lifecycle

    func start() async {
        guard !didStart else { return }
        didStart = true
        hasAPIKey = keychain.hasSecret

        await refreshModels()
        localPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if self.source == .local || !self.localTasks.isEmpty { await self.refreshLocalDetails() }
            }
        }
    }

    func selectSource(_ source: ModelSource) {
        guard source != self.source else { return }
        blockedLocalReuse = false
        persistState { $0.lastSource = source }
        selectedModelID = nil
        draft.modelID = ""
        draft.source = source
        draft.local = nil
        restoreSelection()
        Task { await refreshLocalDetails() }
    }

    private func restoreSelection() {
        let list = models.filter { $0.source == source }
        if let current = selectedModelID, list.contains(where: { $0.id == current }) {
            applyModelCapabilities(for: current, preserveDraftParams: true)
        } else if let remembered = appState.modelID(for: source), list.contains(where: { $0.id == remembered }) {
            selectModel(remembered)
        } else if let first = list.first(where: { $0.availability.isReady }) {
            selectModel(first.id)
        } else {
            selectedModelID = nil
            draft.modelID = ""
            draft.local = nil
        }
    }

    func saveHFToken(_ token: String) throws {
        try hfKeychain.saveSecret(token)
        hasHFToken = hfKeychain.hasSecret
    }
    func clearHFToken() throws { try hfKeychain.deleteSecret(); hasHFToken = false }

    func refreshLocalDetails() async {
        let details = await localProvider.presentations()
        localDetails = Dictionary(uniqueKeysWithValues: details.map { ($0.variant.id, $0) })
        let updated = (try? await localProvider.models()) ?? []
        await registry.updateLocalModels(providerID: localProvider.providerID, models: updated)
        models = models.filter { $0.source == .cloud } + updated
        if source == .local, !blockedLocalReuse, let selected = selectedModelID { applyModelCapabilities(for: selected, preserveDraftParams: true) }
    }

    func installLocal(_ id: String) {
        guard localTasks[id] == nil else { return }
        installMessages[id] = "Preparing setup…"
        localTasks[id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await localProvider.install(modelID: id) { message in
                    Task { @MainActor in self.installMessages[id] = message }
                }
                installMessages[id] = nil
            } catch { installMessages[id] = error is CancellationError ? "Cancelled. Retry when ready." : error.localizedDescription }
            localTasks[id] = nil
            await refreshModels()
        }
    }

    func cancelLocal(_ id: String) {
        localTasks[id]?.cancel()
        Task { await localProvider.cancelInstall(modelID: id) }
    }

    func removeLocal(_ id: String) {
        Task {
            do { try await localProvider.remove(modelID: id); installMessages[id] = nil; await refreshModels() }
            catch { installMessages[id] = error.localizedDescription }
        }
    }

    func addCustomLocalModel(link: String) async throws {
        try await localProvider.addCustomModel(link: link)
        await refreshLocalDetails()
    }

    func removeCustomLocalModel(_ id: String) {
        Task {
            do {
                try await localProvider.removeCustomModel(modelID: id)
                installMessages[id] = nil
                if selectedModelID == id {
                    selectedModelID = nil
                    draft.modelID = ""
                    draft.local = nil
                }
                await refreshLocalDetails()
                if source == .local { restoreSelection() }
            } catch {
                installMessages[id] = error.localizedDescription
            }
        }
    }

    func chooseLocalConfiguration(_ config: LocalGenerationConfiguration) {
        guard let model = selectedModel, let identity = model.localIdentity else { return }
        draft.local = LocalGenerationProvenance(modelID: model.id, revision: identity.revision, runtimeVersion: identity.runtimeVersion, configuration: config)
        draft.aspectRatio = config.aspectRatio
    }

    func revealModels() {
        try? FileManager.default.createDirectory(at: paths.modelsDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(paths.modelsDirectory)
    }

    func updateLocalDiskUsage() {
        let directories = [paths.modelsDirectory, paths.runtimeDirectory]
        Task {
            localDiskBytes = await Task.detached { Self.diskUsage(directories) }.value
        }
    }

    nonisolated private static func diskUsage(_ directories: [URL]) -> Int64 {
        var total: Int64 = 0
        for directory in directories {
            if let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileAllocatedSizeKey]) {
                for case let url as URL in enumerator {
                    if let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileAllocatedSizeKey]), info.isRegularFile == true { total += Int64(info.fileAllocatedSize ?? 0) }
                }
            }
        }
        return total
    }

    func saveAPIKey(_ rawKey: String) async throws {
        let trimmed = Self.normalizedAPIKey(rawKey)
        guard !trimmed.isEmpty else {
            throw GenerationError(.invalidInput, "API key cannot be empty.")
        }
        try keychain.saveSecret(trimmed)
        hasAPIKey = true
        if !settings.onboardingCompleted {
            settings.onboardingCompleted = true
            try? settingsStore.save(settings)
        }
        await openRouter.invalidateModelCache()
        await refreshModels()
    }

    nonisolated private static func normalizedAPIKey(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            value = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if value.lowercased().hasPrefix("bearer ") {
            value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    func clearAPIKey() throws {
        try keychain.deleteSecret()
        hasAPIKey = false
        models.removeAll { $0.source == .cloud }
        if source == .cloud { selectedModelID = nil; draft.modelID = "" }
        cloudDiscoveryError = GenerationError(.noAPIKey)
        discoveryError = cloudDiscoveryError
        pricingTask?.cancel()
        Task { await openRouter.invalidateModelCache(); await refreshModels() }
    }

    // MARK: - Settings

    func saveSettings(
        outputDir: String,
        autoOpen: Bool,
        historyEnabled: Bool,
        smartFilenames: Bool,
        filenameModel: String
    ) throws {
        // Validate save location before committing any settings change.
        _ = try OutputDirResolver.validateWritable(raw: outputDir)
        var updated = settings
        updated.outputDir = outputDir.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.autoOpen = autoOpen
        updated.historyEnabled = historyEnabled
        updated.smartFilenames = smartFilenames
        updated.filenameModel = filenameModel.trimmingCharacters(in: .whitespacesAndNewlines)
        try settingsStore.save(updated)
        settings = updated
    }

    // MARK: - Discovery & pricing

    func refreshModels(force: Bool = false) async {
        hasAPIKey = keychain.hasSecret
        isLoadingModels = true
        if force {
            await openRouter.invalidateModelCache()
            let errors = await localProvider.refreshCatalog()
            localCatalogError = errors.values.first
        }
        let results = await registry.refresh()
        cloudDiscoveryError = results.first(where: { $0.source == .cloud })?.error
        discoveryError = cloudDiscoveryError
        models = results.flatMap(\.models).filter { $0.source == .local || (hasAPIKey && cloudDiscoveryError == nil) }
        await refreshLocalDetails()
        isLoadingModels = false
        restoreSelection()
        refreshPricingInBackground(for: models.filter { $0.source == .cloud }, force: force)
    }

    private func refreshPricingInBackground(for list: [ModelInfo], force: Bool) {
        pricingTask?.cancel()
        let cache = pricingStore.load()
        let isWarm = !force && cache.isFresh()
        if isWarm {
            prices.merge(cache.prices) { _, new in new }
        }

        let missing = list.map(\.id).filter { !isWarm || cache.prices[$0] == nil }
        guard !missing.isEmpty else { return }

        pricingLoadingIDs = Set(missing)
        pricingTask = Task { [weak self] in
            guard let self else { return }
            var fetched: [String: ModelPrice] = isWarm ? cache.prices : [:]
            let maxConcurrency = 6
            var iterator = missing.makeIterator()

            await withTaskGroup(of: (String, ModelPrice).self) { group in
                for _ in 0..<min(maxConcurrency, missing.count) {
                    if let id = iterator.next() {
                        group.addTask {
                            let price = (try? await self.registry.pricing(for: id)) ?? .unknown
                            return (id, price)
                        }
                    }
                }
                while let (id, price) = await group.next() {
                    if Task.isCancelled { break }
                    self.pricingLoadingIDs.remove(id)
                    if price != .unknown {
                        self.prices[id] = price
                        fetched[id] = price
                    }
                    if let nextID = iterator.next() {
                        group.addTask {
                            let p = (try? await self.registry.pricing(for: nextID)) ?? .unknown
                            return (nextID, p)
                        }
                    }
                }
            }

            if !Task.isCancelled {
                self.pricingLoadingIDs.removeAll()
                let updated = PricingCache(fetchedAt: Date(), prices: fetched)
                try? self.pricingStore.save(updated)
            }
        }
    }

    // MARK: - Selection, favorites & options

    func selectModelFromPicker(_ id: String) {
        guard let item = models.first(where: { $0.id == id }) else { return }
        if item.source != source {
            selectSource(item.source)
        }
        selectModel(id)
    }

    func selectModel(_ id: String) {
        guard let item = models.first(where: { $0.id == id && $0.source == source }) else { return }
        blockedLocalReuse = false
        selectedModelID = id
        draft.modelID = id
        draft.source = item.source
        inlineWarning = nil
        persistState { $0.setModelID(id, for: item.source) }
        applyModelCapabilities(for: id, preserveDraftParams: true)
    }

    private func applyModelCapabilities(for id: String, preserveDraftParams: Bool) {
        guard let item = models.first(where: { $0.id == id }) else { return }
        let caps = item.capabilities
        if item.source == .local {
            if let local = draft.local, local.modelID == id, local.revision == item.localIdentity?.revision,
               fittingConfigurations.contains(local.configuration) { }
            else if let config = fittingConfigurations.first { chooseLocalConfiguration(config) }
            else { draft.local = nil }
        } else { draft.local = nil }

        // Aspect ratio: prefer remembered if offered, else first offered.
        if caps.aspectRatios.isEmpty {
            draft.aspectRatio = ""
        } else if preserveDraftParams && caps.aspectRatios.contains(draft.aspectRatio) {
            // keep current
        } else if let last = appState.lastAspectRatio, caps.aspectRatios.contains(last) {
            draft.aspectRatio = last
        } else {
            draft.aspectRatio = caps.aspectRatios[0]
        }

        // Animated GIF: clear if unsupported.
        if !caps.supportsAnimatedGIF {
            draft.outputFormat = ""
        }

        // Transparent background: clear if unsupported; apply remembered default if entering fresh.
        if !caps.supportsTransparentBackground {
            draft.background = ""
        } else if !preserveDraftParams && draft.outputFormat != "gif" {
            draft.background = appState.lastTransparentBackground ? "transparent" : ""
        } else if draft.background.isEmpty && appState.lastTransparentBackground && draft.outputFormat != "gif" {
            draft.background = "transparent"
        }

        // Enforce mutual exclusion.
        if draft.outputFormat == "gif" && draft.background == "transparent" {
            draft.background = ""
        }

        // Seed: clear if unsupported.
        if !caps.supportsSeed {
            draft.seed = nil
            seedLocked = false
            seedText = ""
        }
    }

    func toggleFavorite(_ id: String) {
        persistState { state in
            var set = state.favoriteSet
            if set.contains(id) {
                set.remove(id)
            } else {
                set.insert(id)
            }
            state.favorites = set.sorted()
        }
    }

    func setTransparent(_ enabled: Bool) {
        inlineWarning = nil
        if enabled {
            draft.background = "transparent"
            draft.outputFormat = "" // Mutually exclusive with animated GIF.
        } else {
            draft.background = ""
        }
    }

    func setAnimatedGIF(_ enabled: Bool) {
        inlineWarning = nil
        if enabled {
            draft.outputFormat = "gif"
            draft.background = "" // Mutually exclusive with transparency.
        } else {
            draft.outputFormat = ""
        }
    }

    func setSeedInput(_ value: String) {
        seedText = value
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            seedLocked = false
            draft.seed = nil
        } else if let parsed = Int64(trimmed) {
            seedLocked = true
            draft.seed = parsed
        }
    }

    func randomizeSeed() {
        let fresh = Int64.random(in: 1...Int64(UInt32.max))
        draft.seed = fresh
        seedText = String(fresh)
    }

    // MARK: - Reference images

    func attachReferenceData(_ data: Data, filename: String? = nil) {
        guard let caps = selectedModel?.capabilities, caps.acceptsReferenceImages else {
            inlineWarning = "The selected model does not accept reference images."
            return
        }
        do {
            let inspected = try ReferenceValidator.inspect(data)
            let ref = ReferenceImage(data: data, mediaType: inspected.mediaType, filename: filename)
            let candidate = draft.referenceImages + [ref]
            try ReferenceValidator.validate(capabilities: caps, references: candidate, requireMinimum: false)
            draft.referenceImages = candidate
            inlineWarning = nil
        } catch let err as GenerationError {
            inlineWarning = err.errorDescription
        } catch {
            inlineWarning = error.localizedDescription
        }
    }

    func attachReferenceURLs(_ urls: [URL]) {
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                attachReferenceData(data, filename: url.lastPathComponent)
            } catch {
                inlineWarning = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    func removeReference(id: UUID) {
        draft.referenceImages.removeAll { $0.id == id }
        inlineWarning = nil
    }

    func pickReferenceFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
        if panel.runModal() == .OK {
            attachReferenceURLs(panel.urls)
        }
    }

    // MARK: - Inline Up/Down history recall

    func noteDirectPromptEdit() {
        recallIndex = nil
        recallStash = nil
    }

    func recallOlder() -> Bool {
        guard !historyEntries.isEmpty else { return false }
        if recallIndex == nil {
            recallStash = draft.prompt
            recallIndex = 0
        } else if let idx = recallIndex, idx + 1 < historyEntries.count {
            recallIndex = idx + 1
        } else {
            return true
        }
        if let idx = recallIndex {
            draft.prompt = historyEntries[idx].prompt
        }
        return true
    }

    func recallNewer() -> Bool {
        guard let idx = recallIndex else { return false }
        if idx > 0 {
            recallIndex = idx - 1
            draft.prompt = historyEntries[idx - 1].prompt
        } else {
            draft.prompt = recallStash ?? ""
            recallIndex = nil
            recallStash = nil
        }
        return true
    }

    // MARK: - Generation

    func generate(forceNewSeed: Bool = false, explicitSeed: Int64? = nil) {
        guard !isGenerating else { return }
        guard canGenerate else { inlineWarning = "Select a ready model and check the prompt and generation settings."; return }
        guard let model = selectedModel else {
            inlineWarning = "Select a model before generating."
            return
        }
        let trimmedPrompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            inlineWarning = "Enter a prompt before generating."
            return
        }

        // Snapshot draft with capability hygiene.
        var runDraft = draft
        runDraft.modelID = model.id
        runDraft.source = model.source
        if !model.capabilities.acceptsReferenceImages {
            runDraft.referenceImages = []
        }
        if !model.capabilities.supportsAnimatedGIF && runDraft.outputFormat == "gif" {
            runDraft.outputFormat = ""
        }
        if !model.capabilities.supportsTransparentBackground && runDraft.background == "transparent" {
            runDraft.background = ""
        }
        if runDraft.outputFormat == "gif" {
            runDraft.background = ""
        }

        if model.capabilities.supportsSeed {
            if let explicitSeed {
                runDraft.seed = explicitSeed
                draft.seed = explicitSeed
                seedText = String(explicitSeed)
            } else if forceNewSeed || (!seedLocked && runDraft.seed == nil) {
                let fresh = Int64.random(in: 1...Int64(UInt32.max))
                runDraft.seed = fresh
                draft.seed = fresh
                seedText = String(fresh)
            }
        } else {
            runDraft.seed = nil
        }

        // Validate references up front for instant feedback.
        do {
            try ReferenceValidator.validate(
                capabilities: model.capabilities,
                references: runDraft.referenceImages,
                requireMinimum: true
            )
        } catch let err as GenerationError {
            inlineWarning = err.errorDescription
            return
        } catch {
            inlineWarning = error.localizedDescription
            return
        }

        // Persist last-used aspect ratio and transparency preferences.
        persistState { state in
            state.setModelID(model.id, for: model.source)
            if !model.capabilities.aspectRatios.isEmpty && !runDraft.aspectRatio.isEmpty {
                state.lastAspectRatio = runDraft.aspectRatio
            }
            if model.capabilities.supportsTransparentBackground {
                state.lastTransparentBackground = (runDraft.background == "transparent")
            }
        }

        inlineWarning = nil
        statusMessage = nil
        isGenerating = true
        progressLabel = "Generating..."
        progressFraction = nil
        activeResultModelID = model.id
        recallIndex = nil
        recallStash = nil

        let outDir = resolvedOutputDirectory
        let smartOpts = SmartFilenameOptions(
            enabled: settings.smartFilenames,
            modelID: settings.filenameModel
        )
        let recordHistory = settings.historyEnabled

        activeGenerationTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.generationService.run(
                draft: runDraft,
                outputDirectory: outDir,
                smartFilenames: smartOpts,
                recordHistory: recordHistory,
                onEvent: { event in
                    Task { @MainActor in
                        switch event {
                        case .status(let text):
                            self.progressLabel = text
                            self.progressFraction = nil
                        case .progress(let step, let total):
                            self.progressLabel = "Step \(step) / \(total)"
                            self.progressFraction = total > 0 ? Double(step) / Double(total) : nil
                        case .completed:
                            break
                        }
                    }
                }
            )

            self.isGenerating = false
            self.progressFraction = nil
            self.activeGenerationTask = nil
            if outcome.isSuccess || self.lastOutcome?.isSuccess != true { self.lastOutcome = outcome }
            if !outcome.isSuccess && outcome.failure != .cancelled { self.inlineWarning = outcome.errorMessage }

            if outcome.isSuccess {
                self.lastResultDraft = runDraft
                self.historyEntries = self.historyStore.load().entries
                if self.draft.modelID == runDraft.modelID, self.draft.source == runDraft.source, let usedSeed = outcome.seed {
                    self.draft.seed = usedSeed
                    self.seedText = String(usedSeed)
                }
                if self.settings.autoOpen, let url = outcome.path {
                    NSWorkspace.shared.open(url)
                }
                if let name = outcome.path?.lastPathComponent {
                    self.statusMessage = "Saved \(name)"
                }
            } else if outcome.failure == .cancelled {
                self.statusMessage = "Generation cancelled"
            }
        }
    }

    func cancelGeneration() {
        activeGenerationTask?.cancel()
    }

    func regenerate() {
        if lastOutcome?.source == .local { repeatLocal(vary: false); return }
        let keepSeed = lastOutcome?.seed ?? draft.seed
        generate(explicitSeed: selectedModel?.capabilities.supportsSeed == true ? keepSeed : nil)
    }

    func varySeedAndGenerate() {
        if lastOutcome?.source == .local { repeatLocal(vary: true); return }
        generate(forceNewSeed: true)
    }

    private func repeatLocal(vary: Bool) {
        guard let original = lastResultDraft, let local = lastOutcome?.local else { return }
        selectSource(.local)
        draft = original
        guard let detail = localDetails[local.modelID], detail.status.isInstalled, detail.variant.identity.revision == local.revision,
              detail.fitness.configurations.contains(local.configuration) else {
            selectedModelID = nil
            blockedLocalReuse = true
            inlineWarning = "Install or repair the original local checkpoint and configuration to repeat this image."
            return
        }
        selectModel(local.modelID)
        draft = original
        draft.local = local
        generate(forceNewSeed: vary, explicitSeed: vary ? nil : lastOutcome?.seed)
    }

    func newImage() {
        draft.prompt = ""
        draft.referenceImages = []
        draft.seed = nil
        seedLocked = false
        seedText = ""
        inlineWarning = nil
        statusMessage = nil
        recallIndex = nil
        recallStash = nil
    }

    func reuseHistory(_ entry: HistoryEntry) {
        draft.prompt = entry.prompt
        recallIndex = nil
        recallStash = nil
        inlineWarning = nil

        selectSource(entry.modelSource)
        if models.contains(where: { $0.id == entry.modelID && $0.source == entry.modelSource }) {
            selectModel(entry.modelID)
        } else {
            selectedModelID = nil; draft.modelID = ""; draft.local = nil
            inlineWarning = "The original model is unavailable. Select or install it to reuse these settings."
            return
        }
        if let local = entry.local {
            guard let detail = localDetails[local.modelID], detail.status.isInstalled, detail.variant.identity.revision == local.revision,
                  detail.fitness.configurations.contains(local.configuration) else {
                draft.local = nil
                blockedLocalReuse = true
                inlineWarning = "The original checkpoint or configuration is unavailable. Install or repair it to generate."
                return
            }
            draft.local = local
        }
        guard let caps = selectedModel?.capabilities else { return }

        if !entry.aspectRatio.isEmpty && caps.aspectRatios.contains(entry.aspectRatio) {
            draft.aspectRatio = entry.aspectRatio
        }
        if caps.supportsSeed, let seed = entry.seed {
            draft.seed = seed
            seedLocked = true
            seedText = String(seed)
        }
        if entry.outputFormat == "gif" && caps.supportsAnimatedGIF {
            setAnimatedGIF(true)
        } else if entry.background == "transparent" && caps.supportsTransparentBackground {
            setTransparent(true)
        } else {
            draft.outputFormat = ""
            draft.background = ""
        }
    }

    // MARK: - Post-generation desktop actions

    func openResultInViewer() {
        guard let url = lastOutcome?.path else { return }
        NSWorkspace.shared.open(url)
    }

    func revealResultInFinder() {
        guard let url = lastOutcome?.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openOutputFolder() {
        let dir = resolvedOutputDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func copyResultToClipboard() {
        guard let data = lastOutcome?.data, let image = NSImage(data: data) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        statusMessage = "Copied image to clipboard"
    }

    // MARK: - Helpers

    private func persistState(_ transform: (inout AppState) -> Void) {
        if let updated = try? stateStore.update(transform) {
            appState = updated
        } else {
            transform(&appState)
        }
    }
}
