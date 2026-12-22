import Foundation
import ImageIO

public actor LocalWorkerSupervisor {
    private let worker: URL
    private let process: any LocalProcessRunning
    private var running = false

    public init(worker: URL, process: any LocalProcessRunning = LocalProcessRunner()) {
        self.worker = worker
        self.process = process
    }

    private struct Request: Encodable {
        let schema = 1
        let runtime: String
        let modelID: String
        let revision: String
        let snapshot: String
        let mode: String
        let workspace: String?
        let prompt: String?
        let seed: Int64?
        let configuration: LocalGenerationConfiguration?
        let references: [String]
        let variant: LocalVariant?
    }

    private struct Event: Decodable {
        let schema: Int
        let event: String
        let message: String?
        let step: Int?
        let total: Int?
        let output: String?
        let seed: Int64?
        let configuration: LocalGenerationConfiguration?
        let runtime: String?
        let modelID: String?
        let revision: String?
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var terminal: Event?
        private var malformed = false
        private let update: @Sendable (GenerationEvent) -> Void
        private let expectedSteps: Int?
        private var lastStep = 0
        init(expectedSteps: Int? = nil, update: @escaping @Sendable (GenerationEvent) -> Void) { self.expectedSteps = expectedSteps; self.update = update }
        func receive(_ line: String) {
            lock.withLock {
                guard terminal == nil, let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)), event.schema == 1 else { malformed = true; return }
                switch event.event {
                case "status":
                    guard let message = event.message else { malformed = true; return }
                    update(.status(message))
                case "progress":
                    guard let step = event.step, let total = event.total, step > lastStep, total >= step, total == expectedSteps else { malformed = true; return }
                    lastStep = step
                    update(.progress(step: step, total: total))
                case "completed", "failed", "validated": terminal = event
                default: malformed = true
                }
            }
        }
        func result(status: Int32) throws -> Event {
            try lock.withLock {
                guard !malformed else { throw GenerationError(.generationFailed, "Local worker returned an invalid event.") }
                guard let terminal else { throw GenerationError(.generationFailed, "Local worker exited without a result (\(status)).") }
                if terminal.event == "failed" { throw GenerationError(.generationFailed, terminal.message ?? "Local inference failed.") }
                guard status == 0 else { throw GenerationError(.generationFailed, "Local worker exited unexpectedly (\(status)).") }
                return terminal
            }
        }
    }

    public func validate(variant: LocalVariant, snapshot: URL, python: URL) async throws {
        while running { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        running = true
        defer { running = false }
        let request = Request(runtime: variant.identity.runtimeVersion, modelID: variant.id, revision: variant.identity.revision,
                              snapshot: snapshot.path, mode: "validate", workspace: nil, prompt: nil, seed: nil, configuration: nil, references: [], variant: variant)
        let collector = Collector(update: { _ in })
        let env = LocalRuntimeManager.environment(root: python.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        let result = try await process.run(executable: python, arguments: ["-I", worker.path], environment: env,
                                           input: JSONEncoder().encode(request), onLine: collector.receive)
        guard try collector.result(status: result.status).event == "validated" else { throw GenerationError(.invalidInput, "Local model validation failed.") }
    }

    public func generate(request: GenerationRequest, variant: LocalVariant, snapshot: URL, python: URL,
                         update: @escaping @Sendable (GenerationEvent) -> Void) async throws -> GenerationResult {
        guard !running else { throw GenerationError(.invalidInput, "A local worker is already running.") }
        guard let local = request.local else { throw GenerationError(.invalidInput, "Select a qualified local configuration.") }
        running = true
        defer { running = false }
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("genifer-worker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        var referencePaths: [String] = []
        for (index, reference) in request.referenceImages.enumerated() {
            let url = workspace.appendingPathComponent("reference-\(index).png")
            try reference.data.write(to: url, options: .atomic)
            referencePaths.append(url.path)
        }
        let input = Request(runtime: local.runtimeVersion, modelID: request.modelID, revision: local.revision, snapshot: snapshot.path,
                            mode: "generate", workspace: workspace.path, prompt: request.prompt, seed: request.seed,
                            configuration: local.configuration, references: referencePaths, variant: variant)
        let collector = Collector(expectedSteps: local.configuration.steps, update: update)
        let env = LocalRuntimeManager.environment(root: workspace)
        let result = try await process.run(executable: python, arguments: ["-I", worker.path], environment: env,
                                           input: JSONEncoder().encode(input), onLine: collector.receive)
        try Task.checkCancellation()
        let event = try collector.result(status: result.status)
        guard event.event == "completed", event.output == "result.png", event.modelID == request.modelID,
              event.revision == local.revision, event.runtime == local.runtimeVersion,
              event.configuration == local.configuration, let seed = event.seed, seed >= 0, seed <= Int64(UInt32.max),
              request.seed.map({ $0 == seed }) ?? true else { throw GenerationError(.generationFailed, "Local result metadata did not match the request.") }
        let url = workspace.appendingPathComponent("result.png")
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]), values.isRegularFile == true, values.isSymbolicLink != true,
              let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == local.configuration.width, image.height == local.configuration.height else {
            throw GenerationError(.generationFailed, "Local worker did not return a valid PNG with the configured dimensions.")
        }
        try Task.checkCancellation()
        return GenerationResult(data: data, mediaType: "image/png", seed: seed, local: local)
    }
}
