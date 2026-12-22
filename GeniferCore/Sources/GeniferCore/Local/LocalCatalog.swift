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
        guard bytes > 0, (sha256?.count == 64 || gitBlobSHA1?.count == 40) else { return false }
        if path == "model_index.json" { return true }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count > 1,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
              ["text_encoder", "tokenizer", "processor", "scheduler", "transformer", "vae"].contains(String(components[0])) else { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["safetensors", "json", "jinja"].contains(ext)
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

public struct HuggingFaceModelSnapshot: Sendable, Equatable {
    public let repository: String
    public let revision: String
    public let gated: Bool
    public let license: String?
    public let libraryName: String?
    public let tags: [String]
    public let files: [LocalCheckpointFile]

    public var isMflux: Bool {
        libraryName?.lowercased() == "mflux" || tags.contains { $0.lowercased() == "mflux" }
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

    private struct ModelMetadata: Decodable {
        let id: String?
        let sha: String
        let gated: Gated?
        let libraryName: String?
        let tags: [String]?
        let cardData: CardData?

        enum Gated: Decodable {
            case yes
            case no
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let value = try? c.decode(Bool.self) { self = value ? .yes : .no }
                else if let value = try? c.decode(String.self), ["auto", "manual"].contains(value) { self = .yes }
                else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid gated status") }
            }
        }

        struct CardData: Decodable {
            let license: String?
            let licenseName: String?
            let baseModel: StringOrArray?

            enum CodingKeys: String, CodingKey {
                case license
                case licenseName = "license_name"
                case baseModel = "base_model"
            }
        }

        enum CodingKeys: String, CodingKey {
            case id, sha, gated, tags, cardData
            case libraryName = "library_name"
        }
    }

    private struct StringOrArray: Decodable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) {
                values = [value]
            } else if let value = try? container.decode([String].self) {
                values = value
            } else {
                values = []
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

    public static func repositoryReference(from raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GenerationError(.invalidInput, "Paste a Hugging Face model link.")
        }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), scheme == "https" || scheme == "http" {
            guard host == "huggingface.co" || host == "www.huggingface.co" else {
                throw GenerationError(.invalidInput, "Enter a link from huggingface.co.")
            }
            let parts = url.pathComponents.filter { !$0.isEmpty && $0 != "/" }
            guard parts.count >= 2 else {
                throw GenerationError(.invalidInput, "The link must point to a Hugging Face model repository.")
            }
            return "\(parts[0])/\(parts[1])"
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(" ") }) else {
            throw GenerationError(.invalidInput, "Paste a Hugging Face model link like https://huggingface.co/mflux-community/...")
        }
        return trimmed
    }

    public func snapshot(for reference: String) async throws -> HuggingFaceModelSnapshot {
        let repository = try Self.repositoryReference(from: reference)
        let baseModelURL = baseURL.appendingPathComponent("api/models/\(repository)")
        let metadata = try await fetch(baseModelURL, as: ModelMetadata.self)
        guard metadata.sha.count == 40, metadata.sha.allSatisfy(\.isHexDigit) else {
            throw GenerationError(.invalidInput, "Hugging Face returned an invalid repository revision.")
        }
        let canonicalRepository = metadata.id?.isEmpty == false ? metadata.id! : repository
        var treeURL = URLComponents(url: baseModelURL.appendingPathComponent("tree/\(metadata.sha)"), resolvingAgainstBaseURL: false)!
        treeURL.queryItems = [URLQueryItem(name: "recursive", value: "true")]
        let tree = try await fetch(treeURL.url!, as: [TreeFile].self)
        var files: [LocalCheckpointFile] = []
        var seen = Set<String>()
        for item in tree where item.type == "file" {
            guard let size = item.size, size > 0 else { continue }
            let file = LocalCheckpointFile(path: item.path, bytes: size, sha256: item.lfs?.oid, gitBlobSHA1: item.lfs == nil ? item.oid : nil)
            guard file.isAllowed else { continue }
            guard seen.insert(item.path).inserted else {
                throw GenerationError(.invalidInput, "Hugging Face returned duplicate checkpoint files.")
            }
            files.append(file)
        }
        let roots = Set(files.compactMap { $0.path.split(separator: "/").first.map(String.init) })
        let hasTokenizer = roots.contains("tokenizer") || roots.contains("processor")
        guard roots.isSuperset(of: ["text_encoder", "transformer", "vae"]), hasTokenizer,
              files.contains(where: { $0.path.hasPrefix("transformer/") && $0.path.hasSuffix(".safetensors") }) else {
            throw GenerationError(.invalidInput, "This repository does not contain a qualified mflux checkpoint layout.")
        }
        let tags = metadata.tags ?? []
        let license = metadata.cardData?.licenseName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? metadata.cardData?.license?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? tags.first { $0.lowercased().hasPrefix("license:") }.map { String($0.dropFirst("license:".count)) }.flatMap { $0.nilIfEmpty }
        return HuggingFaceModelSnapshot(
            repository: canonicalRepository,
            revision: metadata.sha,
            gated: metadata.gated == .yes,
            license: license,
            libraryName: metadata.libraryName,
            tags: tags,
            files: files.sorted { $0.path < $1.path }
        )
    }

    public func refresh(_ variant: LocalVariant) async throws -> LocalVariant {
        guard variant.isQualified else { throw GenerationError(.invalidInput, "This checkpoint has no qualified configuration.") }
        let url = baseURL.appendingPathComponent("api/models/\(variant.repository)")
        let metadata = try await fetch(url.appendingPathComponent("revision/\(variant.identity.revision)"), as: ModelMetadata.self)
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

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Bundled qualification remains authoritative when offline; cached gating metadata is revision-scoped.
public actor LocalCatalogStore {
    private let catalog: LocalCatalog
    private let cacheURL: URL
    private let client: HuggingFaceClient
    private let customURL: URL?
    private var custom: [LocalVariant]

    public init(catalog: LocalCatalog, cacheURL: URL, client: HuggingFaceClient, customURL: URL? = nil) {
        self.catalog = catalog
        self.cacheURL = cacheURL
        self.client = client
        self.customURL = customURL
        self.custom = customURL.flatMap { JSONFileIO.load([LocalVariant].self, from: $0) }?.filter(\.isQualified) ?? []
    }

    public func customIDs() -> Set<String> {
        Set(custom.map(\.id))
    }

    public func cached() -> [LocalVariant] {
        let cache = JSONFileIO.load([LocalVariant].self, from: cacheURL) ?? []
        return (catalog.variants + custom).map { variant in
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

    public func addCustomModel(link: String) async throws -> LocalVariant {
        let snapshot = try await client.snapshot(for: link)
        guard snapshot.isMflux else {
            throw GenerationError(.invalidInput, "This link is not an mflux model on Hugging Face.")
        }
        guard !(catalog.variants + custom).contains(where: { $0.repository.caseInsensitiveCompare(snapshot.repository) == .orderedSame }) else {
            throw GenerationError(.invalidInput, "That model is already in the Local list.")
        }
        let (family, quantization) = try Self.identifyFamilyAndQuantization(repository: snapshot.repository)
        let requiredBytes = snapshot.files.reduce(0) { $0 + $1.bytes }
        let templates = catalog.variants.filter { $0.identity.family == family }
        var runtimeVersion = LocalRuntimeManager.runtimeVersion
        var referenceMediaTypes: [String] = []
        var referenceMinWidth = 0
        var referenceMinHeight = 0
        let configurations: [LocalGenerationConfiguration]
        if let template = templates.min(by: { abs($0.requiredBytes - requiredBytes) < abs($1.requiredBytes - requiredBytes) }) {
            let delta = requiredBytes - template.requiredBytes
            configurations = template.identity.configurations.map { configuration in
                LocalGenerationConfiguration(
                    id: configuration.id,
                    width: configuration.width,
                    height: configuration.height,
                    aspectRatio: configuration.aspectRatio,
                    steps: configuration.steps,
                    guidance: configuration.guidance,
                    cacheLimitBytes: configuration.cacheLimitBytes,
                    maximumReferences: configuration.maximumReferences,
                    maximumReferencePixels: configuration.maximumReferencePixels,
                    peakMemoryBytes: max(1_073_741_824, configuration.peakMemoryBytes + delta)
                )
            }
            runtimeVersion = template.identity.runtimeVersion
            referenceMediaTypes = template.identity.referenceMediaTypes
            referenceMinWidth = template.identity.referenceMinWidth
            referenceMinHeight = template.identity.referenceMinHeight
        } else if family == "qwen-image-2-1-turbo" {
            let peak = Int64(Double(requiredBytes) * 1.35) + 2 * 1_073_741_824
            configurations = [
                LocalGenerationConfiguration(
                    id: "1024×1024",
                    width: 1024,
                    height: 1024,
                    aspectRatio: "1:1",
                    steps: 8,
                    guidance: 1.0,
                    cacheLimitBytes: 1_073_741_824,
                    maximumReferences: 0,
                    peakMemoryBytes: peak
                )
            ]
        } else {
            throw GenerationError(.invalidInput, "This mflux model family is not supported yet. Genifer currently supports FLUX.2 Klein 4B, Z-Image Turbo, and Qwen-Image 2.1 Turbo.")
        }
        let slug = snapshot.repository.lowercased()
            .replacingOccurrences(of: "/", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
        let displayName: String
        switch family {
        case "flux2-klein-4b": displayName = "FLUX.2 Klein 4B"
        case "z-image-turbo": displayName = "Z-Image Turbo"
        case "qwen-image-2-1-turbo": displayName = "Qwen-Image 2.1 Turbo"
        default: displayName = family
        }
        let variant = LocalVariant(
            id: "local:custom:\(slug)",
            name: "\(displayName) \(quantization)",
            repository: snapshot.repository,
            license: snapshot.license ?? "unknown",
            gated: snapshot.gated,
            identity: LocalModelIdentity(
                family: family,
                quantization: quantization,
                revision: snapshot.revision,
                runtimeVersion: runtimeVersion,
                configurations: configurations,
                referenceMediaTypes: referenceMediaTypes,
                referenceMinWidth: referenceMinWidth,
                referenceMinHeight: referenceMinHeight
            ),
            files: snapshot.files
        )
        guard variant.isQualified else {
            throw GenerationError(.invalidInput, "This repository is not a qualified mflux checkpoint.")
        }
        custom.append(variant)
        do { try persistCustom() }
        catch {
            custom.removeAll { $0.id == variant.id }
            throw error
        }
        return variant
    }

    public func removeCustomModel(id: String) throws -> Bool {
        guard !catalog.variants.contains(where: { $0.id == id }) else {
            throw GenerationError(.invalidInput, "Built-in local models cannot be removed from the catalog.")
        }
        let before = custom.count
        custom.removeAll { $0.id == id }
        guard custom.count != before else { return false }
        try persistCustom()
        return true
    }

    private func persistCustom() throws {
        guard let customURL else { return }
        try JSONFileIO.save(custom, to: customURL)
    }

    static func identifyFamilyAndQuantization(repository: String) throws -> (family: String, quantization: String) {
        let name = repository.split(separator: "/").last.map(String.init)?.lowercased() ?? ""
        let family: String
        if name.hasPrefix("flux2-klein-4b-mflux-") {
            family = "flux2-klein-4b"
        } else if name.hasPrefix("z-image-turbo-mflux-") {
            family = "z-image-turbo"
        } else if name.hasPrefix("qwen-image-2-1-turbo-mflux-") {
            family = "qwen-image-2-1-turbo"
        } else {
            throw GenerationError(.invalidInput, "Unsupported mflux model family. Genifer currently supports FLUX.2 Klein 4B, Z-Image Turbo, and Qwen-Image 2.1 Turbo repositories named like flux2-klein-4b-mflux-q4, z-image-turbo-mflux-q4, or qwen-image-2-1-turbo-mflux-q8.")
        }
        let marker = "-mflux-"
        guard let range = name.range(of: marker, options: .backwards) else {
            throw GenerationError(.invalidInput, "Could not determine the quantization from the repository name.")
        }
        let suffix = String(name[range.upperBound...])
        let labels = ["q3": "Q3", "q4": "Q4", "q5": "Q5", "q6": "Q6", "q8": "Q8", "bf16": "BF16"]
        guard let quantization = labels[suffix] else {
            throw GenerationError(.invalidInput, "Unsupported quantization \"\(suffix)\" in the repository name.")
        }
        return (family, quantization)
    }
}
