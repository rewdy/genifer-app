import Foundation

/// An empirically qualified inference configuration for one checkpoint revision.
public struct LocalGenerationConfiguration: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let width: Int
    public let height: Int
    public let aspectRatio: String
    public let steps: Int
    public let guidance: Double
    public let cacheLimitBytes: Int64
    public let maximumReferences: Int
    public let maximumReferencePixels: Int?
    public let peakMemoryBytes: Int64

    public init(id: String, width: Int, height: Int, aspectRatio: String, steps: Int,
                guidance: Double, cacheLimitBytes: Int64, maximumReferences: Int = 0,
                maximumReferencePixels: Int? = nil, peakMemoryBytes: Int64) {
        self.id = id
        self.width = width
        self.height = height
        self.aspectRatio = aspectRatio
        self.steps = steps
        self.guidance = guidance
        self.cacheLimitBytes = cacheLimitBytes
        self.maximumReferences = maximumReferences
        self.maximumReferencePixels = maximumReferencePixels
        self.peakMemoryBytes = peakMemoryBytes
    }
}

public struct LocalModelIdentity: Codable, Sendable, Equatable, Hashable {
    public let family: String
    public let quantization: String
    public let revision: String
    public let runtimeVersion: String
    public let configurations: [LocalGenerationConfiguration]
    public let referenceMediaTypes: [String]
    public let referenceMinWidth: Int
    public let referenceMinHeight: Int

    public init(family: String, quantization: String, revision: String, runtimeVersion: String,
                configurations: [LocalGenerationConfiguration], referenceMediaTypes: [String] = [],
                referenceMinWidth: Int = 0, referenceMinHeight: Int = 0) {
        self.family = family
        self.quantization = quantization
        self.revision = revision
        self.runtimeVersion = runtimeVersion
        self.configurations = configurations
        self.referenceMediaTypes = referenceMediaTypes
        self.referenceMinWidth = referenceMinWidth
        self.referenceMinHeight = referenceMinHeight
    }

    public var capabilities: Capabilities {
        let maxReferences = configurations.map(\.maximumReferences).max() ?? 0
        let references = maxReferences > 0 && !referenceMediaTypes.isEmpty
        return Capabilities(
            acceptsReferenceImages: references,
            referenceMax: references ? maxReferences : nil,
            referenceMediaTypes: references ? referenceMediaTypes : [],
            referenceMinWidth: referenceMinWidth,
            referenceMinHeight: referenceMinHeight,
            outputFormats: configurations.isEmpty ? [] : ["png"],
            aspectRatios: configurations.reduce(into: []) { ratios, config in
                if !ratios.contains(config.aspectRatio) { ratios.append(config.aspectRatio) }
            },
            supportsSeed: !configurations.isEmpty,
            qualityPresets: configurations.map(\.id)
        )
    }
}

/// Exact effective local generation identity, suitable for history and repeat actions.
public struct LocalGenerationProvenance: Codable, Sendable, Equatable, Hashable {
    public let modelID: String
    public let revision: String
    public let runtimeVersion: String
    public let configuration: LocalGenerationConfiguration

    public init(modelID: String, revision: String, runtimeVersion: String,
                configuration: LocalGenerationConfiguration) {
        self.modelID = modelID
        self.revision = revision
        self.runtimeVersion = runtimeVersion
        self.configuration = configuration
    }
}
