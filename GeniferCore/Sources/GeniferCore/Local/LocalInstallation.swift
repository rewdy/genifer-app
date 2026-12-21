import CryptoKit
import Foundation

public enum LocalInstallStatus: Sendable, Equatable {
    case available
    case downloading(received: Int64, total: Int64)
    case verifying
    case installed
    case failed(String)
    case cancelled
    case repair(String)

    public var isInstalled: Bool { self == .installed }
}

public struct LocalInstallationRecord: Codable, Sendable, Equatable {
    public let modelID: String
    public let revision: String
    public let installedAt: Date
}

public struct LocalInstallationManifest: Codable, Sendable, Equatable {
    public var version: Int = 1
    public var records: [LocalInstallationRecord] = []
}

public protocol LocalFileDownloader: Sendable {
    func download(_ request: URLRequest, to destination: URL,
                  progress: @escaping @Sendable (Int64) async throws -> Void) async throws
}

public struct URLSessionLocalDownloader: LocalFileDownloader {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func download(_ request: URLRequest, to destination: URL,
                         progress: @escaping @Sendable (Int64) async throws -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = destination.appendingPathExtension("partial")
        try Data().write(to: partial)
        let handle = try FileHandle(forWritingTo: partial)
        let transfer = Transfer(handle: handle, progress: progress)
        let configuration = session.configuration
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        try await transfer.run(request, configuration: configuration)
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: partial, to: destination)
    }

    /// URLSession supplies chunks instead of iterating billions of individual bytes.
    /// Progress and volume reservations are checked on the delegate's dedicated queue.
    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let handle: FileHandle
        private let progress: @Sendable (Int64) async throws -> Void
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false
        private var continuation: CheckedContinuation<Void, Error>?
        private var failure: Error?
        private var received: Int64 = 0
        private var reported: Int64 = 0

        init(handle: FileHandle, progress: @escaping @Sendable (Int64) async throws -> Void) {
            self.handle = handle
            self.progress = progress
        }

        func run(_ request: URLRequest, configuration: URLSessionConfiguration) async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    self.continuation = continuation
                    let queue = OperationQueue()
                    queue.maxConcurrentOperationCount = 1
                    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
                    let task = session.dataTask(with: request)
                    lock.withLock {
                        self.task = task
                        task.resume()
                        if cancelled { task.cancel() }
                    }
                }
            } onCancel: {
                self.lock.withLock { self.cancelled = true; self.task?.cancel() }
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            do { try HuggingFaceClient.validate(response); completionHandler(.allow) }
            catch { failure = error; completionHandler(.cancel) }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard failure == nil else { return }
            do {
                try handle.write(contentsOf: data)
                received += Int64(data.count)
                if received - reported >= 1_048_576 { try report() }
            } catch { failure = error; dataTask.cancel() }
        }

        private final class ProgressResult: @unchecked Sendable { var error: Error? }

        private func report() throws {
            let bytes = received
            let result = ProgressResult()
            let finished = DispatchSemaphore(value: 0)
            Task { [progress] in
                do { try await progress(bytes) } catch { result.error = error }
                finished.signal()
            }
            finished.wait()
            if let error = result.error { throw error }
            reported = bytes
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            defer { session.finishTasksAndInvalidate(); continuation = nil }
            do {
                try handle.close()
                if lock.withLock({ cancelled }) { throw CancellationError() }
                if let failure { throw failure }
                if let error { throw error }
                if received != reported { try report() }
                continuation?.resume()
            } catch { continuation?.resume(throwing: error) }
        }
    }
}

/// Owns revision-specific staging, verification, activation and removal.
public actor LocalModelLibrary {
    private let paths: AppPaths
    private let client: HuggingFaceClient
    private let downloader: any LocalFileDownloader
    private let capacity: @Sendable () -> Int64?
    private let validateLayout: @Sendable (LocalVariant, URL) async throws -> Void
    private var manifest: LocalInstallationManifest
    private var statuses: [String: LocalInstallStatus] = [:]
    private var reserved: [String: Int64] = [:]
    private var jobs: [String: Task<Void, Error>] = [:]
    private var activeModels: Set<String> = []

    public init(paths: AppPaths, client: HuggingFaceClient, downloader: any LocalFileDownloader = URLSessionLocalDownloader(),
                capacity: @escaping @Sendable () -> Int64?, validateLayout: @escaping @Sendable (LocalVariant, URL) async throws -> Void) {
        self.paths = paths
        self.client = client
        self.downloader = downloader
        self.capacity = capacity
        self.validateLayout = validateLayout
        let loaded = JSONFileIO.load(LocalInstallationManifest.self, from: paths.modelInstallationsURL)
        self.manifest = loaded?.version == 1 ? loaded! : LocalInstallationManifest()
    }

    private func key(_ variant: LocalVariant) -> String { "\(variant.id)@\(variant.identity.revision)" }
    private func directory(_ variant: LocalVariant, staging: Bool) -> URL {
        let digest = SHA256.hash(data: Data(variant.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return paths.modelsDirectory.appendingPathComponent(digest, isDirectory: true)
            .appendingPathComponent(variant.identity.revision + (staging ? ".staging" : ""), isDirectory: true)
    }

    public func status(_ variant: LocalVariant) -> LocalInstallStatus {
        statuses[key(variant)] ?? .available
    }

    public func reconcile(_ variants: [LocalVariant]) {
        for variant in variants where jobs[key(variant)] == nil {
            let installed = manifest.records.contains { $0.modelID == variant.id && $0.revision == variant.identity.revision }
            guard installed else { statuses[key(variant)] = .available; continue }
            do {
                try Self.verify(variant, directory: directory(variant, staging: false))
                statuses[key(variant)] = .installed
            } catch { statuses[key(variant)] = .repair(error.localizedDescription) }
        }
    }

    public func installedPath(_ variant: LocalVariant) throws -> URL {
        guard status(variant).isInstalled else { throw GenerationError(.invalidInput, "Install or repair this model first.") }
        let location = directory(variant, staging: false)
        do { try Self.verify(variant, directory: location) }
        catch { statuses[key(variant)] = .repair(error.localizedDescription); throw error }
        return location
    }

    public func acquire(_ variant: LocalVariant) throws -> URL {
        let location = try installedPath(variant)
        activeModels.insert(key(variant))
        return location
    }
    public func release(_ variant: LocalVariant) { activeModels.remove(key(variant)) }

    public func remainingBytes(_ variant: LocalVariant) -> Int64 {
        if status(variant).isInstalled { return 0 }
        if let current = reserved[key(variant)] { return current }
        let staging = directory(variant, staging: true)
        let final = directory(variant, staging: false)
        let location = FileManager.default.fileExists(atPath: staging.path) ? staging : final
        return variant.files.reduce(0) { total, file in
            total + ((try? Self.verify(file, at: location.appendingPathComponent(file.path))) == nil ? file.bytes : 0)
        }
    }

    public func download(_ variant: LocalVariant) async throws {
        guard variant.isQualified else { throw GenerationError(.invalidInput, "Checkpoint is unqualified.") }
        let id = key(variant)
        guard jobs[id] == nil, !activeModels.contains(id) else { throw GenerationError(.invalidInput, "Model is already in use or downloading.") }
        if status(variant).isInstalled { return }
        let remaining = remainingBytes(variant)
        try reserve(remaining, for: id)
        statuses[id] = .downloading(received: variant.requiredBytes - remaining, total: variant.requiredBytes)
        let task = Task { try await self.performDownload(variant) }
        jobs[id] = task
        defer { jobs[id] = nil; reserved[id] = nil }
        do { try await task.value }
        catch {
            statuses[id] = Task.isCancelled || error is CancellationError ? .cancelled : .failed(error.localizedDescription)
            throw error
        }
    }

    public func cancel(_ variant: LocalVariant) { jobs[key(variant)]?.cancel() }

    private func reserve(_ bytes: Int64, for id: String) throws {
        let other = reserved.filter { $0.key != id }.values.reduce(0, +)
        guard let free = capacity(), free >= bytes + other + LocalFitnessPolicy.diskReserveBytes else {
            throw GenerationError(.invalidInput, "Insufficient disk space to complete model download.")
        }
        reserved[id] = bytes
    }

    private func performDownload(_ variant: LocalVariant) async throws {
        let id = key(variant)
        let staging = directory(variant, staging: true)
        let final = directory(variant, staging: false)
        let fm = FileManager.default
        // Recover a completed directory left between rename and manifest commit, or reuse
        // verified files from a damaged installation during explicit repair.
        if fm.fileExists(atPath: final.path), !fm.fileExists(atPath: staging.path) {
            try fm.moveItem(at: final, to: staging)
        }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let missing = variant.files.filter { (try? Self.verify($0, at: staging.appendingPathComponent($0.path))) == nil }
        var completed = variant.requiredBytes - missing.reduce(0) { $0 + $1.bytes }
        for file in missing {
            try Task.checkCancellation()
            let destination = staging.appendingPathComponent(file.path)
            try reserve(variant.requiredBytes - completed, for: id)
            let baseline = completed
            try await downloader.download(client.downloadRequest(variant: variant, file: file), to: destination) { bytes in
                try await self.updateProgress(variant: variant, baseline: baseline, fileBytes: file.bytes, bytes: bytes)
            }
            try Self.verify(file, at: destination)
            completed += file.bytes
        }
        try Task.checkCancellation()
        statuses[id] = .verifying
        try Self.verify(variant, directory: staging)
        try await validateLayout(variant, staging)
        try Task.checkCancellation()
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: staging, to: final)
        var updated = manifest
        updated.records.removeAll { $0.modelID == variant.id && $0.revision == variant.identity.revision }
        updated.records.append(LocalInstallationRecord(modelID: variant.id, revision: variant.identity.revision, installedAt: Date()))
        do { try JSONFileIO.save(updated, to: paths.modelInstallationsURL) }
        catch { try? fm.moveItem(at: final, to: staging); throw error }
        manifest = updated
        statuses[id] = .installed
    }

    private func updateProgress(variant: LocalVariant, baseline: Int64, fileBytes: Int64, bytes: Int64) throws {
        try Task.checkCancellation()
        guard bytes <= fileBytes else { throw GenerationError(.invalidInput, "Downloaded file exceeds its qualified size.") }
        let total = baseline + bytes
        try reserve(variant.requiredBytes - total, for: key(variant))
        statuses[key(variant)] = .downloading(received: total, total: variant.requiredBytes)
    }

    public func remove(_ variant: LocalVariant) throws {
        let id = key(variant)
        guard jobs[id] == nil, !activeModels.contains(id) else { throw GenerationError(.invalidInput, "Cancel the active model operation before removal.") }
        let fm = FileManager.default
        let final = directory(variant, staging: false)
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        let staging = directory(variant, staging: true)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        var updated = manifest
        updated.records.removeAll { $0.modelID == variant.id && $0.revision == variant.identity.revision }
        try JSONFileIO.save(updated, to: paths.modelInstallationsURL)
        manifest = updated
        statuses[id] = .available
    }

    static func verify(_ variant: LocalVariant, directory: URL) throws {
        for file in variant.files { try verify(file, at: directory.appendingPathComponent(file.path)) }
    }

    static func verify(_ file: LocalCheckpointFile, at url: URL) throws {
        guard file.isAllowed else { throw GenerationError(.invalidInput, "Unsafe checkpoint file.") }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, Int64(values.fileSize ?? -1) == file.bytes else {
            throw GenerationError(.invalidInput, "Missing or incomplete model file \(file.path).")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var sha = SHA256()
        var git = Insecure.SHA1()
        git.update(data: Data("blob \(file.bytes)\0".utf8))
        while let data = try handle.read(upToCount: 4 * 1_048_576), !data.isEmpty {
            if file.sha256 != nil { sha.update(data: data) } else { git.update(data: data) }
        }
        let actual = file.sha256 != nil ? sha.finalize().map { String(format: "%02x", $0) }.joined() : git.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == (file.sha256 ?? file.gitBlobSHA1) else { throw GenerationError(.invalidInput, "Corrupt model file \(file.path).") }
    }
}
