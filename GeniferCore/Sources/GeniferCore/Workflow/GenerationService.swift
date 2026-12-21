import Foundation

/// Reduces arbitrary text-model output to a filesystem-safe base filename.
public enum FilenameSanitizer {
    public static let maxLength = 64

    public static func sanitize(_ raw: String) -> String {
        var input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop a trailing file extension (e.g. ".png") before filtering.
        if let dotIndex = input.lastIndex(of: "."), dotIndex > input.startIndex {
            input = String(input[..<dotIndex])
        }

        var result = ""
        result.reserveCapacity(min(input.count, maxLength))
        for scalar in input.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "-" || scalar == "_" {
                result.unicodeScalars.append(scalar)
            }
            if result.count >= maxLength {
                break
            }
        }

        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
        return trimmed
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}

/// Saves generated image bytes to disk with media-type extensions and collision avoidance.
public enum ImageSaver {
    public static func fileExtension(for mediaType: String) -> String {
        switch mediaType.lowercased() {
        case "image/png": return ".png"
        case "image/jpeg": return ".jpg"
        case "image/webp": return ".webp"
        case "image/svg+xml": return ".svg"
        case "image/gif": return ".gif"
        default: return ".img"
        }
    }

    public static func timestampBaseName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }

    public static func save(
        data: Data,
        mediaType: String,
        into directory: URL,
        baseName: String = "",
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw GenerationError(.saveFailed, "Creating output folder failed: \(error.localizedDescription)")
        }

        let base = baseName.isEmpty ? timestampBaseName(date: now) : baseName
        let ext = fileExtension(for: mediaType)
        var candidate = directory.appendingPathComponent("\(base)\(ext)")
        var suffix = 1
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(suffix)\(ext)")
            suffix += 1
        }

        do {
            try data.write(to: candidate, options: .atomic)
        } catch {
            throw GenerationError(.saveFailed, error.localizedDescription)
        }
        return candidate
    }
}

/// Options controlling optional smart filename derivation.
public struct SmartFilenameOptions: Sendable, Equatable {
    public let enabled: Bool
    public let modelID: String

    public init(enabled: Bool, modelID: String) {
        self.enabled = enabled
        self.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Coordinates end-to-end generation, progress streaming, best-effort smart naming,
/// saving, and optional history recording.
public struct GenerationService: Sendable {
    private let registry: ModelRegistry
    private let historyStore: HistoryStore?
    private let now: @Sendable () -> Date

    public init(
        registry: ModelRegistry,
        historyStore: HistoryStore? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.registry = registry
        self.historyStore = historyStore
        self.now = now
    }

    public func run(
        draft: Draft,
        outputDirectory: URL,
        smartFilenames: SmartFilenameOptions,
        recordHistory: Bool,
        onEvent: @Sendable @escaping (GenerationEvent) -> Void
    ) async -> GenerationOutcome {
        let request: GenerationRequest
        do {
            request = try draft.makeRequest()
        } catch let err as GenerationError {
            return .failed(err)
        } catch {
            return .failed(GenerationError(.other, error.localizedDescription))
        }

        var completedResult: GenerationResult?
        do {
            let stream = await registry.generate(request)
            for try await event in stream {
                if Task.isCancelled {
                    return .failed(GenerationError(.cancelled))
                }
                onEvent(event)
                if case .completed(let result) = event {
                    completedResult = result
                }
            }
        } catch let err as GenerationError {
            return .failed(err)
        } catch is CancellationError {
            return .failed(GenerationError(.cancelled))
        } catch {
            return .failed(GenerationError(.other, error.localizedDescription))
        }

        guard let result = completedResult else {
            return .failed(Task.isCancelled ? GenerationError(.cancelled) : GenerationError(.generationFailed, "No image returned."))
        }

        let baseName = request.source == .local ? "" : await deriveSmartName(prompt: request.prompt, options: smartFilenames)
        if Task.isCancelled && request.source == .local { return .failed(GenerationError(.cancelled)) }
        let savedURL: URL
        do {
            savedURL = try ImageSaver.save(
                data: result.data,
                mediaType: result.mediaType,
                into: outputDirectory,
                baseName: baseName,
                now: now()
            )
        } catch let err as GenerationError {
            return .failed(err)
        } catch {
            return .failed(GenerationError(.saveFailed, error.localizedDescription))
        }

        let effectiveSeed = result.seed ?? draft.seed
        if recordHistory, let historyStore {
            let entry = HistoryEntry(
                prompt: draft.prompt,
                modelID: draft.modelID,
                aspectRatio: draft.aspectRatio,
                seed: effectiveSeed,
                background: draft.background,
                outputFormat: request.source == .local ? "png" : draft.outputFormat,
                path: savedURL.path,
                createdAt: now(),
                source: request.source,
                local: result.local
            )
            _ = try? historyStore.append(entry)
        }

        return .success(
            path: savedURL,
            data: result.data,
            mediaType: result.mediaType,
            costUSD: result.costUSD,
            seed: effectiveSeed,
            source: request.source,
            local: result.local
        )
    }

    private func deriveSmartName(prompt: String, options: SmartFilenameOptions) async -> String {
        guard options.enabled, !options.modelID.isEmpty, !Task.isCancelled else {
            return ""
        }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let raw = try await registry.generateText(
                TextRequest(modelID: options.modelID, prompt: "Describe this image in a few words: \(trimmedPrompt)")
            )
            guard !Task.isCancelled else { return "" }
            return FilenameSanitizer.sanitize(raw)
        } catch {
            // Best-effort: silently fall back to timestamped filename.
            return ""
        }
    }
}
