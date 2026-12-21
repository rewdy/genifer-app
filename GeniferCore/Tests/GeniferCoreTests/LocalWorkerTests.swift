import Foundation
import Testing
@testable import GeniferCore

private struct FakeWorkerProcess: LocalProcessRunning {
    enum Behavior: Sendable { case success, malformed, missingOutput, crash, cancellation, resource }
    let behavior: Behavior
    func run(executable: URL, arguments: [String], environment: [String: String], input: Data?, onLine: @escaping @Sendable (String) -> Void) async throws -> LocalProcessResult {
        let request = try JSONSerialization.jsonObject(with: input!) as! [String: Any]
        let workspace = URL(fileURLWithPath: request["workspace"] as! String)
        onLine(#"{"schema":1,"event":"status","message":"Loading"}"#)
        if behavior == .cancellation { try await Task.sleep(for: .seconds(10)) }
        if behavior == .malformed { onLine("not json") }
        if behavior == .resource { onLine(#"{"schema":1,"event":"failed","kind":"resource","message":"out of memory"}"#); return LocalProcessResult(status: 1, output: Data(), errors: Data()) }
        if behavior == .crash { return LocalProcessResult(status: 9, output: Data(), errors: Data()) }
        if behavior != .missingOutput {
            let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII=")!
            try png.write(to: workspace.appendingPathComponent("result.png"))
        }
        let event: [String: Any] = ["schema": 1, "event": "completed", "output": "result.png", "seed": 42,
                                    "modelID": request["modelID"]!, "revision": request["revision"]!, "runtime": request["runtime"]!, "configuration": request["configuration"]!]
        let json = try JSONSerialization.data(withJSONObject: event)
        onLine(String(decoding: json, as: UTF8.self))
        return LocalProcessResult(status: 0, output: json, errors: Data())
    }
}

@Suite("Local worker protocol supervision")
struct LocalWorkerTests {
    @Test func validatesOutputAndRejectsWorkerFailures() async throws {
        let configuration = LocalGenerationConfiguration(id: "tiny", width: 1, height: 1, aspectRatio: "1:1", steps: 4, guidance: 1, cacheLimitBytes: 100, peakMemoryBytes: 100)
        let identity = LocalModelIdentity(family: "flux2-klein-4b", quantization: "Q4", revision: "rev", runtimeVersion: LocalRuntimeManager.runtimeVersion, configurations: [configuration])
        let variant = LocalVariant(id: "local:flux:q4", name: "Flux", repository: "org/flux", license: "MIT", gated: false, identity: identity, files: [])
        let provenance = LocalGenerationProvenance(modelID: variant.id, revision: identity.revision, runtimeVersion: identity.runtimeVersion, configuration: configuration)
        let request = GenerationRequest(modelID: variant.id, prompt: "x", seed: 42, source: .local, local: provenance)
        let url = URL(fileURLWithPath: "/tmp/fake")
        let supervisor = LocalWorkerSupervisor(worker: url, process: FakeWorkerProcess(behavior: .success))
        let result = try await supervisor.generate(request: request, variant: variant, snapshot: url, python: url, update: { _ in })
        #expect(result.seed == 42 && result.local == provenance)
        for behavior in [FakeWorkerProcess.Behavior.malformed, .crash, .missingOutput, .resource] {
            let worker = LocalWorkerSupervisor(worker: url, process: FakeWorkerProcess(behavior: behavior))
            await #expect(throws: GenerationError.self) { _ = try await worker.generate(request: request, variant: variant, snapshot: url, python: url, update: { _ in }) }
        }
        let cancelling = LocalWorkerSupervisor(worker: url, process: FakeWorkerProcess(behavior: .cancellation))
        let task = Task { try await cancelling.generate(request: request, variant: variant, snapshot: url, python: url, update: { _ in }) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
