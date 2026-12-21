import Foundation

/// User-configurable settings persisted in `settings.json` under Application Support.
public struct AppSettings: Codable, Sendable, Equatable {
    public var outputDir: String
    public var autoOpen: Bool
    public var historyEnabled: Bool
    public var smartFilenames: Bool
    public var filenameModel: String
    public var onboardingCompleted: Bool

    public init(
        outputDir: String = "",
        autoOpen: Bool = false,
        historyEnabled: Bool = true,
        smartFilenames: Bool = false,
        filenameModel: String = "",
        onboardingCompleted: Bool = false
    ) {
        self.outputDir = outputDir
        self.autoOpen = autoOpen
        self.historyEnabled = historyEnabled
        self.smartFilenames = smartFilenames
        self.filenameModel = filenameModel
        self.onboardingCompleted = onboardingCompleted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.outputDir = try c.decodeIfPresent(String.self, forKey: .outputDir) ?? ""
        self.autoOpen = try c.decodeIfPresent(Bool.self, forKey: .autoOpen) ?? false
        self.historyEnabled = try c.decodeIfPresent(Bool.self, forKey: .historyEnabled) ?? true
        self.smartFilenames = try c.decodeIfPresent(Bool.self, forKey: .smartFilenames) ?? false
        self.filenameModel = try c.decodeIfPresent(String.self, forKey: .filenameModel) ?? ""
        self.onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? false
    }
}

/// App-owned remembered selections persisted in `state.json`.
public struct AppState: Codable, Sendable, Equatable {
    public var lastCloudModelID: String?
    public var lastLocalModelID: String?
    public var lastSource: ModelSource

    /// Legacy cloud selection used by older callers.
    public var lastModelID: String? {
        get { lastCloudModelID }
        set { lastCloudModelID = newValue }
    }

    public func modelID(for source: ModelSource) -> String? {
        source == .cloud ? lastCloudModelID : lastLocalModelID
    }

    public mutating func setModelID(_ id: String?, for source: ModelSource) {
        switch source {
        case .cloud: lastCloudModelID = id
        case .local: lastLocalModelID = id
        }
    }
    public var lastAspectRatio: String?
    public var lastTransparentBackground: Bool
    public var favorites: [String]

    public var favoriteSet: Set<String> {
        Set(favorites.filter { !$0.isEmpty })
    }

    public init(
        lastModelID: String? = nil,
        lastAspectRatio: String? = nil,
        lastTransparentBackground: Bool = false,
        favorites: [String] = [],
        lastSource: ModelSource = .cloud,
        lastLocalModelID: String? = nil
    ) {
        self.lastCloudModelID = lastModelID
        self.lastSource = lastSource
        self.lastLocalModelID = lastLocalModelID
        self.lastAspectRatio = lastAspectRatio
        self.lastTransparentBackground = lastTransparentBackground
        self.favorites = favorites.sorted()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.lastCloudModelID = try c.decodeIfPresent(String.self, forKey: .lastCloudModelID)
            ?? c.decodeIfPresent(String.self, forKey: .lastModelID)
        self.lastLocalModelID = try c.decodeIfPresent(String.self, forKey: .lastLocalModelID)
        self.lastSource = try c.decodeIfPresent(ModelSource.self, forKey: .lastSource) ?? .cloud
        self.lastAspectRatio = try c.decodeIfPresent(String.self, forKey: .lastAspectRatio)
        self.lastTransparentBackground = try c.decodeIfPresent(Bool.self, forKey: .lastTransparentBackground) ?? false
        self.favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case lastModelID, lastCloudModelID, lastLocalModelID, lastSource
        case lastAspectRatio, lastTransparentBackground, favorites
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(lastCloudModelID, forKey: .lastModelID)
        try c.encodeIfPresent(lastCloudModelID, forKey: .lastCloudModelID)
        try c.encodeIfPresent(lastLocalModelID, forKey: .lastLocalModelID)
        try c.encode(lastSource, forKey: .lastSource)
        try c.encodeIfPresent(lastAspectRatio, forKey: .lastAspectRatio)
        try c.encode(lastTransparentBackground, forKey: .lastTransparentBackground)
        try c.encode(favorites, forKey: .favorites)
    }
}

/// Record of a single successful generation, stored newest-first.
public struct HistoryEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let prompt: String
    public let modelID: String
    public let source: ModelSource?
    public let local: LocalGenerationProvenance?
    public var modelSource: ModelSource { source ?? .cloud }
    public let aspectRatio: String
    public let seed: Int64?
    public let background: String
    public let outputFormat: String
    public let path: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        prompt: String,
        modelID: String,
        aspectRatio: String = "",
        seed: Int64? = nil,
        background: String = "",
        outputFormat: String = "",
        path: String = "",
        createdAt: Date = Date(),
        source: ModelSource? = nil,
        local: LocalGenerationProvenance? = nil
    ) {
        self.id = id
        self.prompt = prompt
        self.modelID = modelID
        self.source = source
        self.local = local
        self.aspectRatio = aspectRatio
        self.seed = seed
        self.background = background
        self.outputFormat = outputFormat
        self.path = path
        self.createdAt = createdAt
    }
}

/// On-disk pricing snapshot with 24-hour TTL.
public struct PricingCache: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    public static let ttl: TimeInterval = 24 * 60 * 60

    public var version: Int
    public var fetchedAt: Date?
    public var prices: [String: ModelPrice]

    public init(
        version: Int = Self.currentVersion,
        fetchedAt: Date? = nil,
        prices: [String: ModelPrice] = [:]
    ) {
        self.version = version
        self.fetchedAt = fetchedAt
        self.prices = prices
    }

    public func isFresh(at now: Date = Date()) -> Bool {
        guard let fetchedAt else { return false }
        return now.timeIntervalSince(fetchedAt) < Self.ttl && now.timeIntervalSince(fetchedAt) >= 0
    }
}

/// On-disk generation history container. Entries are never pruned.
public struct HistoryCache: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var entries: [HistoryEntry]

    public init(version: Int = Self.currentVersion, entries: [HistoryEntry] = []) {
        self.version = version
        self.entries = entries
    }

    public func prepending(_ entry: HistoryEntry) -> HistoryCache {
        HistoryCache(version: Self.currentVersion, entries: [entry] + entries)
    }
}

/// Composable capability and source filters for the model browser.
public struct PickerFilters: Sendable, Equatable {
    public var transparent: Bool = false
    public var animatedGIF: Bool = false
    public var references: Bool = false
    public var seed: Bool = false
    public var svg: Bool = false
    // Extensible Pass 2 filters (not shown in Pass 1 UI).
    public var source: ModelSource? = nil
    public var downloadedOnly: Bool = false

    public init(
        transparent: Bool = false,
        animatedGIF: Bool = false,
        references: Bool = false,
        seed: Bool = false,
        svg: Bool = false,
        source: ModelSource? = nil,
        downloadedOnly: Bool = false
    ) {
        self.transparent = transparent
        self.animatedGIF = animatedGIF
        self.references = references
        self.seed = seed
        self.svg = svg
        self.source = source
        self.downloadedOnly = downloadedOnly
    }

    public var hasActiveFilters: Bool {
        transparent || animatedGIF || references || seed || svg || downloadedOnly
    }

    public mutating func clear() {
        self = PickerFilters(source: source)
    }

    public func matches(_ model: ModelInfo) -> Bool {
        let caps = model.capabilities
        if transparent && !caps.supportsTransparentBackground { return false }
        if animatedGIF && !caps.supportsAnimatedGIF { return false }
        if references && !caps.acceptsReferenceImages { return false }
        if seed && !caps.supportsSeed { return false }
        if svg && !caps.supportsSVG { return false }
        if let source, model.source != source { return false }
        if downloadedOnly && !model.availability.isReady { return false }
        return true
    }

    /// Filters models by capabilities and search query, then stably partitions favorites first.
    public static func visibleModels(
        from models: [ModelInfo],
        favorites: Set<String>,
        filters: PickerFilters,
        searchText: String,
        installedLocalIDs: Set<String> = []
    ) -> [ModelInfo] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = models.filter { model in
            guard filters.matches(model) else { return false }
            if query.isEmpty { return true }
            return model.name.lowercased().contains(query) || model.id.lowercased().contains(query) || model.localIdentity?.family.lowercased().contains(query) == true || model.localIdentity?.quantization.lowercased().contains(query) == true
        }
        let ordered = matched.filter { favorites.contains($0.id) } + matched.filter { !favorites.contains($0.id) }
        if filters.source == .local {
            return ordered.filter { installedLocalIDs.contains($0.id) } + ordered.filter { !installedLocalIDs.contains($0.id) }
        }
        return ordered
    }
}
