import Foundation
import Metal

public enum LocalMemoryPressure: String, Codable, Sendable { case normal, warning, critical, unknown }

public struct LocalHardwareSnapshot: Sendable, Equatable {
    public let arm64: Bool
    public let macOSMajor: Int
    public let physicalMemory: UInt64
    public let recommendedWorkingSet: UInt64?
    public let memoryPressure: LocalMemoryPressure
    public let availableDiskBytes: Int64?

    public init(arm64: Bool, macOSMajor: Int, physicalMemory: UInt64, recommendedWorkingSet: UInt64?,
                memoryPressure: LocalMemoryPressure, availableDiskBytes: Int64?) {
        self.arm64 = arm64
        self.macOSMajor = macOSMajor
        self.physicalMemory = physicalMemory
        self.recommendedWorkingSet = recommendedWorkingSet
        self.memoryPressure = memoryPressure
        self.availableDiskBytes = availableDiskBytes
    }

    public static func live(volume: URL, pressure: LocalMemoryPressure) -> LocalHardwareSnapshot {
        #if arch(arm64)
        let arm64 = true
        let workingSet = MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize
        #else
        let arm64 = false
        let workingSet: UInt64? = nil
        #endif
        let info = ProcessInfo.processInfo
        var directory = volume
        while !FileManager.default.fileExists(atPath: directory.path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let capacity = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return LocalHardwareSnapshot(arm64: arm64, macOSMajor: info.operatingSystemVersion.majorVersion,
                                     physicalMemory: info.physicalMemory,
                                     recommendedWorkingSet: workingSet,
                                     memoryPressure: pressure,
                                     availableDiskBytes: capacity?.volumeAvailableCapacityForImportantUsage)
    }
}

public enum LocalFitnessLevel: String, Codable, Sendable { case recommended = "Recommended", slow = "May be slow", unsupported = "Unsupported", unknown = "Unknown" }

public struct LocalFitness: Sendable, Equatable {
    public let level: LocalFitnessLevel
    public let reason: String
    public let configurations: [LocalGenerationConfiguration]
    public var canRun: Bool { !configurations.isEmpty }
}

public enum LocalFitnessPolicy {
    public static let gib: UInt64 = 1_073_741_824
    public static let runtimeSetupBytes: Int64 = 3 * Int64(gib)
    public static let diskReserveBytes: Int64 = 5 * Int64(gib)
    public static let verificationWorkspaceBytes: Int64 = Int64(gib)

    public static func assess(variant: LocalVariant, hardware: LocalHardwareSnapshot,
                              remainingBytes: Int64, runtimeReady: Bool) -> LocalFitness {
        func reject(_ level: LocalFitnessLevel, _ reason: String) -> LocalFitness {
            LocalFitness(level: level, reason: reason, configurations: [])
        }
        guard hardware.arm64 else { return reject(.unsupported, "Local generation requires Apple Silicon.") }
        guard hardware.macOSMajor >= 15 else { return reject(.unsupported, "Local generation requires macOS 15 or later.") }
        guard variant.isQualified else { return reject(.unknown, "No measured configuration for this checkpoint.") }
        guard hardware.memoryPressure != .critical else { return reject(.unsupported, "Memory pressure is critical. Close other apps and try again.") }
        guard hardware.memoryPressure != .unknown, let workingSet = hardware.recommendedWorkingSet, workingSet > 0,
              let available = hardware.availableDiskBytes else { return reject(.unknown, "Hardware memory or disk capacity is unavailable.") }
        if remainingBytes > 0 || !runtimeReady {
            let required = remainingBytes + (runtimeReady ? 0 : runtimeSetupBytes) + verificationWorkspaceBytes + diskReserveBytes
            guard available >= required else { return reject(.unsupported, "Insufficient space on the installation volume.") }
        }
        let reserve = max(3 * gib, hardware.physicalMemory / 4)
        guard hardware.physicalMemory > reserve else { return reject(.unsupported, "Insufficient unified memory.") }
        let budget = min(workingSet, hardware.physicalMemory - reserve)
        let fitting = variant.identity.configurations.filter { Double($0.peakMemoryBytes) * 1.2 <= Double(budget) }
        guard !fitting.isEmpty else { return reject(.unsupported, "No measured configuration fits the available memory budget.") }
        let regular = variant.identity.configurations.first!
        if fitting.contains(regular) && hardware.memoryPressure == .normal {
            return LocalFitness(level: .recommended, reason: "Qualified default fits with memory headroom.", configurations: fitting)
        }
        return LocalFitness(level: .slow, reason: "Use a fitting configuration. Current memory or pressure may slow generation.", configurations: fitting)
    }
}

/// Observes macOS memory pressure without polling free RAM or assuming swap is available.
public final class LocalMemoryPressureMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var value: LocalMemoryPressure = .normal
    private let source: DispatchSourceMemoryPressure

    public init(onChange: @escaping @Sendable () -> Void = {}) {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: DispatchQueue(label: "genifer.memory-pressure"))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.source.data
            self.lock.withLock { self.value = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal }
            onChange()
        }
        source.resume()
    }

    public var current: LocalMemoryPressure { lock.withLock { value } }
    deinit { source.cancel() }
}
