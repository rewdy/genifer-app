import Foundation

/// Canonical macOS-native paths under `~/Library/Application Support/Genifer/`.
public struct AppPaths: Sendable {
    public let supportDirectory: URL

    public var settingsURL: URL { supportDirectory.appendingPathComponent("settings.json") }
    public var stateURL: URL { supportDirectory.appendingPathComponent("state.json") }
    public var pricingCacheURL: URL { supportDirectory.appendingPathComponent("pricing-cache.json") }
    public var historyURL: URL { supportDirectory.appendingPathComponent("history-cache.json") }
    public var modelsDirectory: URL { supportDirectory.appendingPathComponent("models", isDirectory: true) }

    public var modelInstallationsURL: URL { supportDirectory.appendingPathComponent("model-installations.json") }
    public var localCatalogURL: URL { supportDirectory.appendingPathComponent("local-catalog.json") }
    public var customLocalCatalogURL: URL { supportDirectory.appendingPathComponent("custom-local-models.json") }
    public var runtimeDirectory: URL { supportDirectory.appendingPathComponent("runtime", isDirectory: true) }
    public var runtimeManifestURL: URL { supportDirectory.appendingPathComponent("runtime-manifest.json") }

    public init(supportDirectory: URL) {
        self.supportDirectory = supportDirectory
    }

    public static func live(fileManager: FileManager = .default) -> AppPaths {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return AppPaths(supportDirectory: base.appendingPathComponent("Genifer", isDirectory: true))
    }

    public static func defaultOutputDirectory(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        homeDirectory
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("genifer", isDirectory: true)
    }
}

/// Resolves and validates configured output directories.
public enum OutputDirResolver {
    public static func resolve(
        raw: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaultDirectory: URL? = nil
    ) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = defaultDirectory ?? AppPaths.defaultOutputDirectory(homeDirectory: homeDirectory)
        if trimmed.isEmpty {
            return fallback
        }
        if trimmed == "~" {
            return homeDirectory
        }
        if trimmed.hasPrefix("~/") {
            let suffix = String(trimmed.dropFirst(2))
            return homeDirectory.appendingPathComponent(suffix, isDirectory: true)
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    /// Ensures the directory can be created and written to via a temporary probe file.
    public static func validateWritable(
        raw: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaultDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let resolved = resolve(raw: raw, homeDirectory: homeDirectory, defaultDirectory: defaultDirectory)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: resolved.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw GenerationError(.invalidInput, "Save location \"\(resolved.path)\" is a file, not a folder.")
        }
        do {
            try fileManager.createDirectory(at: resolved, withIntermediateDirectories: true)
        } catch {
            throw GenerationError(.invalidInput, "Save location \"\(resolved.path)\" cannot be created: \(error.localizedDescription)")
        }

        let probeURL = resolved.appendingPathComponent(".genifer-write-probe-\(UUID().uuidString)")
        do {
            try Data("ok".utf8).write(to: probeURL, options: .atomic)
            try? fileManager.removeItem(at: probeURL)
        } catch {
            throw GenerationError(.invalidInput, "Save location \"\(resolved.path)\" is not writable: \(error.localizedDescription)")
        }
        return resolved
    }
}

enum JSONFileIO {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }
}

public struct SettingsStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> AppSettings {
        JSONFileIO.load(AppSettings.self, from: url) ?? AppSettings()
    }

    public func save(_ settings: AppSettings) throws {
        try JSONFileIO.save(settings, to: url)
    }
}

public struct StateStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> AppState {
        JSONFileIO.load(AppState.self, from: url) ?? AppState()
    }

    public func save(_ state: AppState) throws {
        try JSONFileIO.save(state, to: url)
    }

    @discardableResult
    public func update(_ transform: (inout AppState) -> Void) throws -> AppState {
        var current = load()
        transform(&current)
        current.favorites = Array(Set(current.favorites.filter { !$0.isEmpty })).sorted()
        try save(current)
        return current
    }
}

public struct PricingCacheStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> PricingCache {
        guard let cache = JSONFileIO.load(PricingCache.self, from: url),
              cache.version == PricingCache.currentVersion else {
            return PricingCache()
        }
        return cache
    }

    public func save(_ cache: PricingCache) throws {
        var normalized = cache
        normalized.version = PricingCache.currentVersion
        try JSONFileIO.save(normalized, to: url)
    }
}

public struct HistoryStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> HistoryCache {
        guard let cache = JSONFileIO.load(HistoryCache.self, from: url),
              cache.version == HistoryCache.currentVersion else {
            return HistoryCache()
        }
        return cache
    }

    public func save(_ cache: HistoryCache) throws {
        var normalized = cache
        normalized.version = HistoryCache.currentVersion
        try JSONFileIO.save(normalized, to: url)
    }

    @discardableResult
    public func append(_ entry: HistoryEntry) throws -> HistoryCache {
        let updated = load().prepending(entry)
        try save(updated)
        return updated
    }
}
