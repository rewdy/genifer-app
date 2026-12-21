import Foundation
import Testing
@testable import GeniferCore

@Suite("Local subprocess transport")
struct LocalProcessTests {
    @Test func drainsBothPipesAndReturnsAfterExit() async throws {
        let runner = LocalProcessRunner()
        let result = try await runner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "printf 'status\\n'; printf 'log\\n' >&2"], environment: ["PATH": "/usr/bin:/bin"], input: nil)
        #expect(result.status == 0)
        #expect(String(decoding: result.output, as: UTF8.self) == "status\n")
        #expect(String(decoding: result.errors, as: UTF8.self) == "log\n")
    }

    @Test func cancellationTerminatesOwnedProcess() async throws {
        let runner = LocalProcessRunner()
        let task = Task { try await runner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["60"], environment: [:], input: nil) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
