import Foundation

/// Where an image model runs.
public enum ModelSource: String, Codable, Sendable, Equatable, Hashable {
    case cloud
    case local
}

/// Availability of a model in the unified picker (ready for Pass 2 local downloads).
public enum ModelAvailability: Codable, Sendable, Equatable, Hashable {
    case ready
    case notDownloaded(bytes: Int64?)
    case downloading(progress: Double)
    case unavailable(reason: String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// Provider-agnostic capabilities advertised by a model.
public struct Capabilities: Codable, Sendable, Equatable, Hashable {
    public var acceptsReferenceImages: Bool
    public var referenceMin: Int?
    public var referenceMax: Int?
    public var referenceMediaTypes: [String]
    public var referenceMinWidth: Int
    public var referenceMinHeight: Int
    public var outputFormats: [String]
    public var aspectRatios: [String]
    public var supportsSeed: Bool
    public var supportsTransparentBackground: Bool
    public var supportsAnimatedGIF: Bool

    // Extensible Pass 2 local-model hints (hidden when empty/false in Pass 1).
    public var qualityPresets: [String]
    public var supportsNegativePrompt: Bool

    public var supportsSVG: Bool {
        outputFormats.contains { $0.caseInsensitiveCompare("svg") == .orderedSame }
    }

    public init(
        acceptsReferenceImages: Bool = false,
        referenceMin: Int? = nil,
        referenceMax: Int? = nil,
        referenceMediaTypes: [String] = [],
        referenceMinWidth: Int = 0,
        referenceMinHeight: Int = 0,
        outputFormats: [String] = [],
        aspectRatios: [String] = [],
        supportsSeed: Bool = false,
        supportsTransparentBackground: Bool = false,
        supportsAnimatedGIF: Bool = false,
        qualityPresets: [String] = [],
        supportsNegativePrompt: Bool = false
    ) {
        self.acceptsReferenceImages = acceptsReferenceImages
        self.referenceMin = referenceMin
        self.referenceMax = referenceMax
        self.referenceMediaTypes = referenceMediaTypes
        self.referenceMinWidth = referenceMinWidth
        self.referenceMinHeight = referenceMinHeight
        self.outputFormats = outputFormats
        self.aspectRatios = aspectRatios
        self.supportsSeed = supportsSeed
        self.supportsTransparentBackground = supportsTransparentBackground
        self.supportsAnimatedGIF = supportsAnimatedGIF
        self.qualityPresets = qualityPresets
        self.supportsNegativePrompt = supportsNegativePrompt
    }

    private enum CodingKeys: String, CodingKey {
        case acceptsReferenceImages
        case referenceMin
        case referenceMax
        case referenceMediaTypes
        case referenceMinWidth
        case referenceMinHeight
        case outputFormats
        case aspectRatios
        case supportsSeed
        case supportsTransparentBackground
        case supportsAnimatedGIF
        case qualityPresets
        case supportsNegativePrompt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.acceptsReferenceImages = try c.decodeIfPresent(Bool.self, forKey: .acceptsReferenceImages) ?? false
        self.referenceMin = try c.decodeIfPresent(Int.self, forKey: .referenceMin)
        self.referenceMax = try c.decodeIfPresent(Int.self, forKey: .referenceMax)
        self.referenceMediaTypes = try c.decodeIfPresent([String].self, forKey: .referenceMediaTypes) ?? []
        self.referenceMinWidth = try c.decodeIfPresent(Int.self, forKey: .referenceMinWidth) ?? 0
        self.referenceMinHeight = try c.decodeIfPresent(Int.self, forKey: .referenceMinHeight) ?? 0
        self.outputFormats = try c.decodeIfPresent([String].self, forKey: .outputFormats) ?? []
        self.aspectRatios = try c.decodeIfPresent([String].self, forKey: .aspectRatios) ?? []
        self.supportsSeed = try c.decodeIfPresent(Bool.self, forKey: .supportsSeed) ?? false
        self.supportsTransparentBackground = try c.decodeIfPresent(Bool.self, forKey: .supportsTransparentBackground) ?? false
        self.supportsAnimatedGIF = try c.decodeIfPresent(Bool.self, forKey: .supportsAnimatedGIF) ?? false
        self.qualityPresets = try c.decodeIfPresent([String].self, forKey: .qualityPresets) ?? []
        self.supportsNegativePrompt = try c.decodeIfPresent(Bool.self, forKey: .supportsNegativePrompt) ?? false
    }
}

/// Unified model descriptor across cloud and local providers.
public struct ModelInfo: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let source: ModelSource
    public var availability: ModelAvailability
    public let capabilities: Capabilities
    public let localIdentity: LocalModelIdentity?

    public init(
        id: String,
        name: String,
        source: ModelSource = .cloud,
        availability: ModelAvailability = .ready,
        capabilities: Capabilities = Capabilities(),
        localIdentity: LocalModelIdentity? = nil
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.availability = availability
        self.localIdentity = source == .local ? localIdentity : nil
        self.capabilities = source == .local ? (localIdentity?.capabilities ?? Capabilities()) : capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            source: try c.decodeIfPresent(ModelSource.self, forKey: .source) ?? .cloud,
            availability: try c.decodeIfPresent(ModelAvailability.self, forKey: .availability) ?? .ready,
            capabilities: try c.decodeIfPresent(Capabilities.self, forKey: .capabilities) ?? Capabilities(),
            localIdentity: try c.decodeIfPresent(LocalModelIdentity.self, forKey: .localIdentity)
        )
    }
}

/// Classified output-image pricing for a model.
public enum ModelPrice: Codable, Sendable, Equatable, Hashable {
    case unknown
    case free
    case perToken
    case perImage(usd: Double)
    case perImageTiered(minUSD: Double)

    /// Compact muted badge displayed on model rows; `nil` when unknown.
    public var badgeText: String? {
        switch self {
        case .unknown:
            return nil
        case .free:
            return "free"
        case .perToken:
            return "per token"
        case .perImage(let usd):
            return "\(Self.formatUSD(usd))/img"
        case .perImageTiered(let minUSD):
            return "from \(Self.formatUSD(minUSD))/img"
        }
    }

    /// Short hint shown inline on the Generate button when helpful.
    public var buttonHint: String? {
        switch self {
        case .unknown, .perToken:
            return nil
        case .free:
            return "Free"
        case .perImage(let usd):
            return Self.formatUSD(usd)
        case .perImageTiered(let minUSD):
            return "~\(Self.formatUSD(minUSD))+"
        }
    }

    public static func formatUSD(_ usd: Double) -> String {
        if usd < 0.01 && usd > 0 {
            return String(format: "$%.3f", usd)
        }
        return String(format: "$%.2f", usd)
    }
}

/// An input reference image attached for editing or style guidance.
public struct ReferenceImage: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let data: Data
    public let mediaType: String
    public let filename: String?

    public init(id: UUID = UUID(), data: Data, mediaType: String, filename: String? = nil) {
        self.id = id
        self.data = data
        self.mediaType = mediaType
        self.filename = filename
    }
}

/// Provider-agnostic image generation request.
public struct GenerationRequest: Sendable, Equatable {
    public var modelID: String
    public var source: ModelSource
    public var local: LocalGenerationProvenance?
    public var prompt: String
    public var referenceImages: [ReferenceImage]
    public var aspectRatio: String
    public var seed: Int64?
    public var background: String
    public var outputFormat: String

    public init(
        modelID: String,
        prompt: String,
        referenceImages: [ReferenceImage] = [],
        aspectRatio: String = "",
        seed: Int64? = nil,
        background: String = "",
        outputFormat: String = "",
        source: ModelSource = .cloud,
        local: LocalGenerationProvenance? = nil
    ) {
        self.modelID = modelID
        self.source = source
        self.local = local
        self.prompt = prompt
        self.referenceImages = referenceImages
        self.aspectRatio = aspectRatio
        self.seed = seed
        self.background = background
        self.outputFormat = outputFormat
    }
}

/// Outcome payload of a successful image generation.
public struct GenerationResult: Sendable, Equatable {
    public let data: Data
    public let mediaType: String
    public let costUSD: Double
    public let seed: Int64?
    public let local: LocalGenerationProvenance?

    public init(data: Data, mediaType: String, costUSD: Double = 0, seed: Int64? = nil,
                local: LocalGenerationProvenance? = nil) {
        self.data = data
        self.mediaType = mediaType
        self.costUSD = costUSD
        self.seed = seed
        self.local = local
    }
}

/// Streamed generation lifecycle events (supports future local step progress).
public enum GenerationEvent: Sendable, Equatable {
    case status(String)
    case progress(step: Int, total: Int)
    case completed(GenerationResult)
}

/// Provider-agnostic short text completion request (used for smart filenames).
public struct TextRequest: Sendable, Equatable {
    public let modelID: String
    public let prompt: String

    public init(modelID: String, prompt: String) {
        self.modelID = modelID
        self.prompt = prompt
    }
}

/// Editable composition state mapped into a `GenerationRequest`.
public struct Draft: Sendable, Equatable {
    public var prompt: String
    public var modelID: String
    public var source: ModelSource
    public var local: LocalGenerationProvenance?
    public var aspectRatio: String
    public var background: String
    public var outputFormat: String
    public var seed: Int64?
    public var referenceImages: [ReferenceImage]

    public init(
        prompt: String = "",
        modelID: String = "",
        aspectRatio: String = "",
        background: String = "",
        outputFormat: String = "",
        seed: Int64? = nil,
        referenceImages: [ReferenceImage] = [],
        source: ModelSource = .cloud,
        local: LocalGenerationProvenance? = nil
    ) {
        self.prompt = prompt
        self.modelID = modelID
        self.source = source
        self.local = local
        self.aspectRatio = aspectRatio
        self.background = background
        self.outputFormat = outputFormat
        self.seed = seed
        self.referenceImages = referenceImages
    }

    public func makeRequest() throws -> GenerationRequest {
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw GenerationError(.invalidInput, "Enter a prompt before generating.")
        }
        return GenerationRequest(
            modelID: modelID,
            prompt: prompt,
            referenceImages: referenceImages,
            aspectRatio: aspectRatio,
            seed: seed,
            background: background,
            outputFormat: outputFormat,
            source: source,
            local: local
        )
    }
}

/// Classified failure kinds mirroring `genifer` semantics.
public enum GenerationFailureKind: String, Sendable, Equatable {
    case cancelled
    case noAPIKey
    case auth
    case insufficientCredit
    case generationFailed
    case invalidInput
    case saveFailed
    case other

    public var isRetryable: Bool {
        switch self {
        case .generationFailed, .other:
            return true
        default:
            return false
        }
    }
}

/// Structured error surfaced by providers and workflow services.
public struct GenerationError: Error, LocalizedError, Sendable, Equatable {
    public let kind: GenerationFailureKind
    public let detail: String

    public init(_ kind: GenerationFailureKind, _ detail: String = "") {
        self.kind = kind
        self.detail = detail
    }

    public var errorDescription: String? {
        switch kind {
        case .cancelled:
            return "Generation cancelled"
        case .noAPIKey:
            return "No API key configured — add your OpenRouter API key in Settings (⌘,)."
        case .auth:
            return detail.isEmpty
                ? "Authentication failed — check your OpenRouter API key in Settings (⌘,)."
                : "Authentication failed — \(detail)"
        case .insufficientCredit:
            return detail.isEmpty
                ? "Insufficient OpenRouter account credit."
                : "Insufficient account credit — \(detail)"
        case .generationFailed:
            return detail.isEmpty ? "Generation failed — try again." : "Generation failed — \(detail)"
        case .invalidInput:
            return detail.isEmpty ? "Invalid input." : detail
        case .saveFailed:
            return detail.isEmpty ? "Could not save the image." : "Could not save the image: \(detail)"
        case .other:
            return detail.isEmpty ? "Unexpected error." : detail
        }
    }
}

/// Completed outcome of a generation attempt (success or classified failure).
public struct GenerationOutcome: Sendable, Equatable {
    public let path: URL?
    public let data: Data?
    public let mediaType: String?
    public let costUSD: Double
    public let seed: Int64?
    public let source: ModelSource
    public let local: LocalGenerationProvenance?
    public let failure: GenerationFailureKind?
    public let errorMessage: String?

    public var isSuccess: Bool { failure == nil && path != nil }
    public var isRetryable: Bool { failure?.isRetryable ?? false }

    public static func success(
        path: URL,
        data: Data,
        mediaType: String,
        costUSD: Double,
        seed: Int64?,
        source: ModelSource = .cloud,
        local: LocalGenerationProvenance? = nil
    ) -> GenerationOutcome {
        GenerationOutcome(
            path: path,
            data: data,
            mediaType: mediaType,
            costUSD: costUSD,
            seed: seed,
            source: source,
            local: local,
            failure: nil,
            errorMessage: nil
        )
    }

    public static func failed(_ error: GenerationError) -> GenerationOutcome {
        GenerationOutcome(
            path: nil,
            data: nil,
            mediaType: nil,
            costUSD: 0,
            seed: nil,
            source: .cloud,
            local: nil,
            failure: error.kind,
            errorMessage: error.errorDescription
        )
    }
}
