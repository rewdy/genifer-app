import CryptoKit
import Foundation

public struct LocalRuntimeManifest: Codable, Sendable, Equatable {
    public let version: Int
    public let runtimeVersion: String
    public let installationID: String
    public let installedAt: Date
}

public struct LocalRuntimeResources: Sendable {
    public let bootstrap: URL
    public let requirements: URL
    public let worker: URL
    public init(bootstrap: URL, requirements: URL, worker: URL) {
        self.bootstrap = bootstrap
        self.requirements = requirements
        self.worker = worker
    }
}

public actor LocalRuntimeManager {
    public static let runtimeVersion = "mflux-0.25.0/mlx-0.32.2/python-3.12.13"
    public static let uvSHA256 = "94fee727893cd7a6020fb9167c859f4ac6d8efa03c711dd2cd3b604984c577d7"
    private let paths: AppPaths
    private let resources: LocalRuntimeResources
    private let process: any LocalProcessRunning
    private let bootstrapSHA256: String
    private let platform: @Sendable () -> Bool
    private var setup: Task<URL, Error>?

    public init(paths: AppPaths, resources: LocalRuntimeResources, process: any LocalProcessRunning = LocalProcessRunner(),
                bootstrapSHA256: String = LocalRuntimeManager.uvSHA256,
                platform: @escaping @Sendable () -> Bool) {
        self.paths = paths
        self.resources = resources
        self.process = process
        self.bootstrapSHA256 = bootstrapSHA256
        self.platform = platform
    }

    public func readyPython() -> URL? {
        guard platform(), let manifest = JSONFileIO.load(LocalRuntimeManifest.self, from: paths.runtimeManifestURL),
              manifest.version == 1, manifest.runtimeVersion == Self.runtimeVersion,
              UUID(uuidString: manifest.installationID) != nil else { return nil }
        let executable = paths.runtimeDirectory.appendingPathComponent(manifest.installationID).appendingPathComponent("venv/bin/python")
        return FileManager.default.isExecutableFile(atPath: executable.path) ? executable : nil
    }

    public func install(onStatus: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        guard platform() else { throw GenerationError(.invalidInput, "Local runtime requires Apple Silicon and macOS 15 or later.") }
        if let python = readyPython() { return python }
        if let setup { return try await setup.value }
        let task = Task { try await self.provision(onStatus: onStatus) }
        setup = task
        defer { setup = nil }
        return try await task.value
    }

    public func cancel() { setup?.cancel() }

    private func provision(onStatus: @escaping @Sendable (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        let data = try Data(contentsOf: resources.bootstrap)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == bootstrapSHA256 else { throw GenerationError(.invalidInput, "The packaged uv executable failed integrity verification.") }
        // Interrupted setup may leave an unactivated version directory. Preserve the
        // manifest's previous installation, including when its version is incompatible.
        let previous = JSONFileIO.load(LocalRuntimeManifest.self, from: paths.runtimeManifestURL)?.installationID
        if let directories = try? fm.contentsOfDirectory(at: paths.runtimeDirectory, includingPropertiesForKeys: [.isDirectoryKey]) {
            for directory in directories where UUID(uuidString: directory.lastPathComponent) != nil && directory.lastPathComponent != previous {
                try? fm.removeItem(at: directory)
            }
        }
        let installationID = UUID().uuidString
        let root = paths.runtimeDirectory.appendingPathComponent(installationID, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var activated = false
        defer { if !activated { try? fm.removeItem(at: root) } }
        let venv = root.appendingPathComponent("venv")
        let python = venv.appendingPathComponent("bin/python")
        var environment = Self.environment(root: root)
        environment["UV_CACHE_DIR"] = root.appendingPathComponent("cache").path
        environment["UV_PYTHON_INSTALL_DIR"] = root.appendingPathComponent("python").path
        environment["UV_NO_CONFIG"] = "1"
        environment["MACOSX_DEPLOYMENT_TARGET"] = "15.0"
        onStatus("Installing managed Python…")
        try await run(resources.bootstrap, ["--no-config", "venv", "--managed-python", "--python", "3.12.13", venv.path], environment, onStatus)
        onStatus("Installing verified runtime packages…")
        try await run(resources.bootstrap, ["--no-config", "pip", "sync", "--python", python.path, "--python-platform", "aarch64-apple-darwin", "--only-binary", ":all:", "--require-hashes", resources.requirements.path], environment, onStatus)
        onStatus("Checking MLX and Metal…")
        let health = try await process.run(executable: python, arguments: ["-I", resources.worker.path, "--health"], environment: Self.environment(root: root), input: nil, onLine: { _ in })
        guard health.status == 0, let report = try? JSONDecoder().decode(Health.self, from: health.output),
              report.schema == 1, report.runtime == Self.runtimeVersion, report.metal else {
            throw GenerationError(.generationFailed, "Local runtime Metal self-test failed.")
        }
        try Task.checkCancellation()
        // The environment stays at its original path because virtualenv scripts may contain absolute paths.
        try JSONFileIO.save(LocalRuntimeManifest(version: 1, runtimeVersion: Self.runtimeVersion, installationID: installationID, installedAt: Date()), to: paths.runtimeManifestURL)
        activated = true
        try? fm.removeItem(at: root.appendingPathComponent("cache"))
        return python
    }

    private struct Health: Decodable { let schema: Int; let runtime: String; let metal: Bool }

    private func run(_ executable: URL, _ arguments: [String], _ environment: [String: String],
                     _ onStatus: @escaping @Sendable (String) -> Void) async throws {
        let result = try await process.run(executable: executable, arguments: arguments, environment: environment, input: nil, onLine: onStatus)
        guard result.status == 0 else { throw GenerationError(.generationFailed, "Runtime setup failed: \(String(decoding: result.errors.suffix(2000), as: UTF8.self))") }
    }

    public static func environment(root: URL) -> [String: String] {
        ["PATH": "/usr/bin:/bin", "HOME": root.path, "HF_HOME": root.appendingPathComponent("hf").path,
         "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1",
         "XDG_CACHE_HOME": root.appendingPathComponent("cache").path, "MPLCONFIGDIR": root.appendingPathComponent("matplotlib").path,
         "PYTHONNOUSERSITE": "1", "PYTHONUNBUFFERED": "1", "UV_NO_CONFIG": "1"]
    }
}
