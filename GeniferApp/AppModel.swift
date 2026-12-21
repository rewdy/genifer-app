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

    // MARK: - Model browser
    var sidebarTab: SidebarTab = .models
    var models: [ModelInfo] = []
    var selectedModelID: String?
    var searchText: String = ""
    var historySearchText: String = ""
    var filters = PickerFilters()
    var isLoadingModels: Bool = false
    var discoveryError: GenerationError?
    var showOnboarding: Bool = false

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

    init() {
        let paths = AppPaths.live()
        self.paths = paths
        let settingsStore = SettingsStore(url: paths.settingsURL)
        let stateStore = StateStore(url: paths.stateURL)
        let pricingStore = PricingCacheStore(url: paths.pricingCacheURL)
        let historyStore = HistoryStore(url: paths.historyURL)
        let keychain = KeychainStore()

        self.settingsStore = settingsStore
        self.stateStore = stateStore
        self.pricingStore = pricingStore
        self.historyStore = historyStore
        self.keychain = keychain

        self.settings = settingsStore.load()
        self.appState = stateStore.load()
        self.historyEntries = historyStore.load().entries
        self.prices = pricingStore.load().prices
        self.hasAPIKey = keychain.hasSecret

        let openRouter = OpenRouterClient(apiKeyProvider: { keychain.loadSecret() })
        self.openRouter = openRouter
        let registry = ModelRegistry(providers: [openRouter])
        self.registry = registry
        self.generationService = GenerationService(registry: registry, historyStore: historyStore)
    }

    // MARK: - Computed

    var selectedModel: ModelInfo? {
        guard let selectedModelID else { return nil }
        return models.first { $0.id == selectedModelID }
    }

    var visibleModels: [ModelInfo] {
        PickerFilters.visibleModels(
            from: models,
            favorites: appState.favoriteSet,
            filters: filters,
            searchText: searchText
        )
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
        guard !isGenerating,
              let model = selectedModel,
              model.availability.isReady else { return false }
        return !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var resolvedOutputDirectory: URL {
        OutputDirResolver.resolve(raw: settings.outputDir)
    }

    var generateButtonTitle: String {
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

        if !hasAPIKey && !settings.onboardingCompleted {
            showOnboarding = true
            return
        }
        if hasAPIKey {
            await refreshModels()
        }
    }

    // MARK: - Onboarding & API Key

    func completeOnboarding(apiKey: String?) async {
        settings.onboardingCompleted = true
        try? settingsStore.save(settings)

        if let raw = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            do {
                try keychain.saveSecret(raw)
                hasAPIKey = true
                await openRouter.invalidateModelCache()
                showOnboarding = false
                await refreshModels()
                return
            } catch {
                inlineWarning = error.localizedDescription
                return
            }
        }
        showOnboarding = false
    }

    func saveAPIKey(_ rawKey: String) async throws {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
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

    func clearAPIKey() throws {
        try keychain.deleteSecret()
        hasAPIKey = false
        models = []
        selectedModelID = nil
        discoveryError = nil
        pricingTask?.cancel()
        Task { await openRouter.invalidateModelCache() }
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
        guard hasAPIKey else {
            models = []
            selectedModelID = nil
            discoveryError = GenerationError(.noAPIKey)
            return
        }

        isLoadingModels = true
        discoveryError = nil
        if force {
            await openRouter.invalidateModelCache()
        }

        do {
            let discovered = try await registry.models()
            models = discovered
            isLoadingModels = false

            if let existing = selectedModelID, discovered.contains(where: { $0.id == existing }) {
                applyModelCapabilities(for: existing, preserveDraftParams: true)
            } else if let last = appState.lastModelID, discovered.contains(where: { $0.id == last }) {
                selectModel(last)
            } else if let first = visibleModels.first ?? discovered.first {
                selectModel(first.id)
            }

            refreshPricingInBackground(for: discovered, force: force)
        } catch let err as GenerationError {
            isLoadingModels = false
            discoveryError = err
        } catch {
            isLoadingModels = false
            discoveryError = GenerationError(.other, error.localizedDescription)
        }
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

    func selectModel(_ id: String) {
        selectedModelID = id
        draft.modelID = id
        inlineWarning = nil
        persistState { $0.lastModelID = id }
        applyModelCapabilities(for: id, preserveDraftParams: true)
    }

    private func applyModelCapabilities(for id: String, preserveDraftParams: Bool) {
        guard let caps = models.first(where: { $0.id == id })?.capabilities else { return }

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
            state.lastModelID = model.id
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
            self.lastOutcome = outcome

            if outcome.isSuccess {
                self.historyEntries = self.historyStore.load().entries
                if let usedSeed = outcome.seed {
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
        let keepSeed = lastOutcome?.seed ?? draft.seed
        generate(explicitSeed: selectedModel?.capabilities.supportsSeed == true ? keepSeed : nil)
    }

    func varySeedAndGenerate() {
        generate(forceNewSeed: true)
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

        if models.contains(where: { $0.id == entry.modelID }) {
            selectModel(entry.modelID)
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
