import Foundation

public struct LocalCheckpointFile: Codable, Sendable, Equatable, Hashable {
    public let path: String
    public let bytes: Int64
    public let sha256: String?
    public let gitBlobSHA1: String?

    public init(path: String, bytes: Int64, sha256: String? = nil, gitBlobSHA1: String? = nil) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
        self.gitBlobSHA1 = gitBlobSHA1
    }

    public var isAllowed: Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard bytes > 0, components.count > 1,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
              ["text_encoder", "tokenizer", "transformer", "vae"].contains(String(components[0])) else { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["safetensors", "json", "jinja"].contains(ext) && (sha256?.count == 64 || gitBlobSHA1?.count == 40)
    }
}

public struct LocalVariant: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let repository: String
    public let license: String
    public var gated: Bool
    public let identity: LocalModelIdentity
    public let files: [LocalCheckpointFile]

    public init(id: String, name: String, repository: String, license: String, gated: Bool,
                identity: LocalModelIdentity, files: [LocalCheckpointFile]) {
        self.id = id
        self.name = name
        self.repository = repository
        self.license = license
        self.gated = gated
        self.identity = identity
        self.files = files
    }

    public var requiredBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    public var sourceURL: URL? { URL(string: "https://huggingface.co/\(repository)") }
    public var isQualified: Bool {
        id.hasPrefix("local:") && !identity.configurations.isEmpty && !files.isEmpty &&
        identity.revision.count == 40 && identity.revision.allSatisfy { $0.isHexDigit } &&
        files.allSatisfy(\.isAllowed) && Set(files.map(\.path)).count == files.count &&
        identity.configurations.allSatisfy { $0.peakMemoryBytes > 0 && $0.width > 0 && $0.height > 0 }
    }

    public func model(availability: ModelAvailability) -> ModelInfo {
        ModelInfo(id: id, name: name, source: .local, availability: availability, localIdentity: identity)
    }
}

public struct LocalCatalog: Sendable {
    public let variants: [LocalVariant]

    public init(variants: [LocalVariant]) { self.variants = variants.filter(\.isQualified) }

    public init(data: Data) throws {
        self.init(variants: try JSONDecoder().decode([LocalVariant].self, from: data))
    }
}

public struct HuggingFaceClient: Sendable {
    private let session: URLSession
    private let baseURL: URL
    private let secret: any SecretStore

    public init(session: URLSession = .shared, baseURL: URL = URL(string: "https://huggingface.co")!, secret: any SecretStore) {
        self.session = session
        self.baseURL = baseURL
        self.secret = secret
    }

    private struct Metadata: Decodable {
        let sha: String
        let gated: Gated?
        enum Gated: Decodable {
            case yes, no
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let value = try? c.decode(Bool.self) { self = value ? .yes : .no }
                else if let value = try? c.decode(String.self), ["auto", "manual"].contains(value) { self = .yes }
                else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid gated status") }
            }
        }
    }

    private struct TreeFile: Decodable {
        let type: String
        let path: String
        let size: Int64?
        let oid: String?
        let lfs: LFS?
        struct LFS: Decodable { let oid: String }
    }

    private func authenticated(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let token = secret.loadSecret(), !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func fetch<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: authenticated(url))
        try Self.validate(response)
        return try JSONDecoder().decode(type, from: data)
    }

    static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw GenerationError(.other, "Invalid Hugging Face response.") }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw GenerationError(.auth, "Hugging Face requires a read token or model access. Check the model's access page and Settings.")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw GenerationError(.generationFailed, "Hugging Face returned HTTP \(response.statusCode).")
        }
    }

    public func refresh(_ variant: LocalVariant) async throws -> LocalVariant {
        guard variant.isQualified else { throw GenerationError(.invalidInput, "This checkpoint has no qualified configuration.") }
        let url = baseURL.appendingPathComponent("api/models/\(variant.repository)")
        let metadata = try await fetch(url.appendingPathComponent("revision/\(variant.identity.revision)"), as: Metadata.self)
        guard metadata.sha == variant.identity.revision else { throw GenerationError(.invalidInput, "Checkpoint revision changed.") }
        var treeURL = URLComponents(url: url.appendingPathComponent("tree/\(variant.identity.revision)"), resolvingAgainstBaseURL: false)!
        treeURL.queryItems = [URLQueryItem(name: "recursive", value: "true")]
        let tree = try await fetch(treeURL.url!, as: [TreeFile].self)
        for file in variant.files {
            guard let remote = tree.first(where: { $0.type == "file" && $0.path == file.path }),
                  remote.size == file.bytes,
                  file.sha256.map({ remote.lfs?.oid == $0 }) ?? (remote.oid == file.gitBlobSHA1) else {
                throw GenerationError(.invalidInput, "Checkpoint metadata differs for \(file.path).")
            }
        }
        var updated = variant
        if let gated = metadata.gated { updated.gated = gated == .yes }
        return updated
    }

    public func downloadRequest(variant: LocalVariant, file: LocalCheckpointFile) throws -> URLRequest {
        guard variant.isQualified, variant.files.contains(file), file.isAllowed else {
            throw GenerationError(.invalidInput, "File is outside the qualified snapshot.")
        }
        let url = baseURL.appendingPathComponent("\(variant.repository)/resolve/\(variant.identity.revision)/\(file.path)")
        return authenticated(url)
    }
}

/// Bundled qualification remains authoritative when offline; cached gating metadata is revision-scoped.
public actor LocalCatalogStore {
    private let catalog: LocalCatalog
    private let cacheURL: URL
    private let client: HuggingFaceClient

    public init(catalog: LocalCatalog, cacheURL: URL, client: HuggingFaceClient) {
        self.catalog = catalog
        self.cacheURL = cacheURL
        self.client = client
    }

    public func cached() -> [LocalVariant] {
        let cache = JSONFileIO.load([LocalVariant].self, from: cacheURL) ?? []
        return catalog.variants.map { variant in
            var current = variant
            if let cached = cache.first(where: { $0.id == variant.id && $0.identity.revision == variant.identity.revision }) {
                current.gated = cached.gated
            }
            return current
        }
    }

    public func refresh() async -> (variants: [LocalVariant], errors: [String: String]) {
        var variants = cached()
        var errors: [String: String] = [:]
        for index in variants.indices {
            do { variants[index] = try await client.refresh(variants[index]) }
            catch { errors[variants[index].id] = error.localizedDescription }
        }
        try? JSONFileIO.save(variants, to: cacheURL)
        return (variants, errors)
    }
}
