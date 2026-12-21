import CryptoKit
import Foundation
import Testing
@testable import GeniferCore

private actor FakeRuntimeProcess: LocalProcessRunning {
    var attempts = 0
    let fail: Bool
    let slow: Bool
    init(fail: Bool = false, slow: Bool = false) { self.fail = fail; self.slow = slow }
    func run(executable: URL, arguments: [String], environment: [String: String], input: Data?, onLine: @escaping @Sendable (String) -> Void) async throws -> LocalProcessResult {
        attempts += 1
        if slow { try await Task.sleep(for: .seconds(10)) }
        #expect(environment["PATH"] == "/usr/bin:/bin")
        #expect(environment["UV_NO_CONFIG"] == "1")
        #expect(environment["HF_HUB_OFFLINE"] == "1")
        if fail { return LocalProcessResult(status: 1, output: Data(), errors: Data("test failure".utf8)) }
        if arguments.contains("venv") {
            #expect(arguments.contains("--managed-python"))
            let python = URL(fileURLWithPath: arguments.last!).appendingPathComponent("bin/python")
            try FileManager.default.createDirectory(at: python.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fake".utf8).write(to: python)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)
        }
        if arguments.contains("sync") { #expect(arguments.contains("--require-hashes")); #expect(arguments.contains(":all:")) }
        let body = arguments.contains("--health") ? Data(#"{"schema":1,"runtime":"mflux-0.25.0/mlx-0.32.2/python-3.12.13","metal":true}"#.utf8) : Data()
        return LocalProcessResult(status: 0, output: body, errors: Data())
    }
}

@Suite("Runtime provisioning")
struct LocalRuntimeTests {
    @Test func isolatedSetupActivationReuseAndFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bootstrap = root.appendingPathComponent("uv")
        let data = Data("test bootstrap".utf8)
        try data.write(to: bootstrap)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let paths = AppPaths(supportDirectory: root)
        let resources = LocalRuntimeResources(bootstrap: bootstrap, requirements: root.appendingPathComponent("requirements.txt"), worker: root.appendingPathComponent("worker.py"))
        let process = FakeRuntimeProcess()
        let manager = LocalRuntimeManager(paths: paths, resources: resources, process: process, bootstrapSHA256: hash, platform: { true })
        let python = try await manager.install()
        #expect(await manager.readyPython() == python)
        #expect(try await manager.install() == python)
        #expect(await process.attempts == 3)
        let failed = FakeRuntimeProcess(fail: true)
        let failedRoot = AppPaths(supportDirectory: root.appendingPathComponent("failed"))
        let failedManager = LocalRuntimeManager(paths: failedRoot, resources: resources, process: failed, bootstrapSHA256: hash, platform: { true })
        await #expect(throws: GenerationError.self) { _ = try await failedManager.install() }
        #expect(await failedManager.readyPython() == nil)
        #expect(!FileManager.default.fileExists(atPath: failedRoot.runtimeManifestURL.path))
        let unsupported = LocalRuntimeManager(paths: failedRoot, resources: resources, process: failed, bootstrapSHA256: hash, platform: { false })
        await #expect(throws: GenerationError.self) { _ = try await unsupported.install() }
        #expect(await failed.attempts == 1)
        let previous = LocalRuntimeManifest(version: 1, runtimeVersion: "older", installationID: UUID().uuidString, installedAt: Date(timeIntervalSince1970: 0))
        try JSONFileIO.save(previous, to: failedRoot.runtimeManifestURL)
        await #expect(throws: GenerationError.self) { _ = try await failedManager.install() }
        #expect(JSONFileIO.load(LocalRuntimeManifest.self, from: failedRoot.runtimeManifestURL) == previous)
        let slow = FakeRuntimeProcess(slow: true)
        let cancelledRoot = AppPaths(supportDirectory: root.appendingPathComponent("cancelled"))
        let cancelled = LocalRuntimeManager(paths: cancelledRoot, resources: resources, process: slow, bootstrapSHA256: hash, platform: { true })
        let setup = Task { try await cancelled.install() }
        while await slow.attempts == 0 { try await Task.sleep(for: .milliseconds(10)) }
        await cancelled.cancel()
        await #expect(throws: CancellationError.self) { _ = try await setup.value }
        #expect(await cancelled.readyPython() == nil)
    }
}
