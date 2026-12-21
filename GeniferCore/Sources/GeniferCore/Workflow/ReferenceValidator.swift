import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Header-only image inspection and per-model reference constraint validation.
public enum ReferenceValidator {
    public static let maxReferenceBytes = 20 * 1024 * 1024 // 20 MiB

    public struct InspectedImage: Sendable, Equatable {
        public let mediaType: String
        public let width: Int
        public let height: Int
    }

    private static let supportedTypes: [String: String] = [
        UTType.png.identifier: "image/png",
        UTType.jpeg.identifier: "image/jpeg",
        UTType.gif.identifier: "image/gif",
        UTType.webP.identifier: "image/webp"
    ]

    /// Inspects image metadata from raw bytes without performing a full raster decode.
    public static func inspect(_ data: Data) throws -> InspectedImage {
        if data.count > maxReferenceBytes {
            throw GenerationError(.invalidInput, "Image is too large (max 20 MiB).")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let uti = CGImageSourceGetType(source) as String?,
              let mediaType = supportedTypes[uti],
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else {
            throw GenerationError(.invalidInput, "Data is not a supported image (PNG, JPEG, GIF, or WebP).")
        }
        return InspectedImage(mediaType: mediaType, width: width, height: height)
    }

    /// Validates attached reference images against the model's advertised capabilities.
    /// When `requireMinimum` is false (while attaching/removing), min count is skipped.
    public static func validate(
        capabilities: Capabilities,
        references: [ReferenceImage],
        requireMinimum: Bool
    ) throws {
        if !references.isEmpty && !capabilities.acceptsReferenceImages {
            throw GenerationError(.invalidInput, "The selected model does not accept reference images.")
        }
        if requireMinimum, let minCount = capabilities.referenceMin, references.count < minCount {
            throw GenerationError(
                .invalidInput,
                "Attach at least \(minCount) reference image(s) (currently \(references.count))."
            )
        }
        if let maxCount = capabilities.referenceMax, references.count > maxCount {
            throw GenerationError(
                .invalidInput,
                "At most \(maxCount) reference image(s) allowed (currently \(references.count)); remove extras."
            )
        }

        for (index, ref) in references.enumerated() {
            let number = index + 1
            let inspected: InspectedImage
            do {
                inspected = try inspect(ref.data)
            } catch let err as GenerationError {
                throw GenerationError(.invalidInput, "Reference \(number): \(err.detail)")
            }

            if !ref.mediaType.isEmpty && ref.mediaType != inspected.mediaType {
                throw GenerationError(
                    .invalidInput,
                    "Reference \(number) media type is \(inspected.mediaType), not \(ref.mediaType)."
                )
            }
            if !capabilities.referenceMediaTypes.isEmpty &&
                !capabilities.referenceMediaTypes.contains(inspected.mediaType)
            {
                let allowed = capabilities.referenceMediaTypes.joined(separator: ", ")
                throw GenerationError(.invalidInput, "Reference \(number) must be \(allowed).")
            }
            if inspected.width < capabilities.referenceMinWidth ||
                inspected.height < capabilities.referenceMinHeight
            {
                throw GenerationError(
                    .invalidInput,
                    "Reference \(number) must be at least \(capabilities.referenceMinWidth)x\(capabilities.referenceMinHeight) pixels (got \(inspected.width)x\(inspected.height))."
                )
            }
        }
    }
}
