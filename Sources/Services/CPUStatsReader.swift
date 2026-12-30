import Darwin
import Foundation

/// Reads system-wide processor statistics from Mach and `sysctl`. None of these calls
/// require privileges.
nonisolated struct CPUStatsReader: Sendable {
    /// Cumulative ticks summed over all logical processors (`HOST_CPU_LOAD_INFO`).
    func readTicks() -> CPUTicks? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = load.cpu_ticks
        return CPUTicks(
            user: UInt64(ticks.0),   // CPU_STATE_USER
            system: UInt64(ticks.1), // CPU_STATE_SYSTEM
            idle: UInt64(ticks.2),   // CPU_STATE_IDLE
            nice: UInt64(ticks.3)    // CPU_STATE_NICE
        )
    }

    /// Total processes (Mach tasks) and threads, from the default processor set.
    func readLoad() -> SystemLoad? {
        var processorSet = processor_set_name_t()
        guard processor_set_default(mach_host_self(), &processorSet) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, processorSet) }

        var info = processor_set_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<processor_set_load_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                processor_set_statistics(processorSet, PROCESSOR_SET_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return SystemLoad(processCount: Int(info.task_count), threadCount: Int(info.thread_count))
    }

    /// Processor model, architecture and core counts.
    func readDetails() -> ProcessorDetails {
        let levels = Self.integer("hw.nperflevels") ?? 0
        let clusters: [ProcessorDetails.CoreCluster] = (0..<max(levels, 0)).compactMap { level in
            guard let name = Self.string("hw.perflevel\(level).name"),
                  let cores = Self.integer("hw.perflevel\(level).physicalcpu"), cores > 0 else { return nil }
            return ProcessorDetails.CoreCluster(name: name, cores: cores)
        }
        let architecture: String? = Self.integer("hw.optional.arm64") == 1 ? "arm64" : Self.string("hw.machine")
        return ProcessorDetails(
            model: Self.string("machdep.cpu.brand_string"),
            architecture: architecture,
            physicalCores: Self.integer("hw.physicalcpu") ?? ProcessInfo.processInfo.processorCount,
            logicalProcessors: Self.integer("hw.logicalcpu") ?? ProcessInfo.processInfo.processorCount,
            coreClusters: clusters
        )
    }

    @concurrent
    func readInBackground() async -> (ticks: CPUTicks?, load: SystemLoad?) {
        (readTicks(), readLoad())
    }

    // MARK: - sysctl helpers

    private static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let value = String(cString: buffer).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    private static func integer(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
