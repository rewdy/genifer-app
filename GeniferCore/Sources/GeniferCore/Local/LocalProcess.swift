import Darwin
import Foundation

public struct LocalProcessResult: Sendable {
    public let status: Int32
    public let output: Data
    public let errors: Data
}

public protocol LocalProcessRunning: Sendable {
    func run(executable: URL, arguments: [String], environment: [String: String], input: Data?,
             onLine: @escaping @Sendable (String) -> Void) async throws -> LocalProcessResult
}

public struct LocalProcessRunner: LocalProcessRunning {
    public init() {}

    public func run(executable: URL, arguments: [String], environment: [String: String], input: Data?,
                    onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> LocalProcessResult {
        let execution = Execution()
        return try await withTaskCancellationHandler {
            try await execution.run(executable: executable, arguments: arguments, environment: environment, input: input, onLine: onLine)
        } onCancel: { execution.cancel() }
    }

    private final class Execution: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private let process = Process()

        func run(executable: URL, arguments: [String], environment: [String: String], input: Data?,
                 onLine: @escaping @Sendable (String) -> Void) async throws -> LocalProcessResult {
            let stdout = Pipe(), stderr = Pipe(), stdin = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = stdin
            try lock.withLock {
                guard !cancelled else { throw CancellationError() }
                try process.run()
            }
            // The child has inherited its pipe descriptors. Close the parent copies so
            // both drain tasks observe EOF as soon as the child exits.
            try? stdout.fileHandleForWriting.close()
            try? stderr.fileHandleForWriting.close()
            try? stdin.fileHandleForReading.close()
            let outputTask = Task.detached { Self.drain(stdout.fileHandleForReading, onLine: onLine) }
            let errorTask = Task.detached { Self.drain(stderr.fileHandleForReading, onLine: { _ in }) }
            if let input { try? stdin.fileHandleForWriting.write(contentsOf: input) }
            try? stdin.fileHandleForWriting.close()
            await Task.detached { [process] in process.waitUntilExit() }.value
            let output = await outputTask.value
            let errors = await errorTask.value
            try Task.checkCancellation()
            if lock.withLock({ cancelled }) { throw CancellationError() }
            return LocalProcessResult(status: process.terminationStatus, output: output, errors: errors)
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
                lock.withLock {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }

        private static func drain(_ handle: FileHandle, onLine: @Sendable (String) -> Void) -> Data {
            var output = Data(), pending = Data()
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                output.append(data)
                pending.append(data)
                while let newline = pending.firstIndex(of: 10) {
                    let line = pending.prefix(upTo: newline)
                    onLine(String(decoding: line, as: UTF8.self))
                    pending.removeSubrange(...newline)
                }
            }
            if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
            return output
        }
    }
}
