import Darwin
import Foundation

/// Reads the process table.
///
/// Every process is listed via `sysctl(KERN_PROC_ALL)` (PID, parent, owner, state, start time).
/// libproc then adds the executable path, CPU time, thread count and memory footprint. The
/// kernel only permits those details for processes owned by the current user, so processes of
/// other users (root daemons and system services) keep `nil` details rather than guessed values.
nonisolated struct ProcessListReader: Sendable {
    /// Converts Mach absolute time units (used by `proc_taskinfo` CPU times) to nanoseconds.
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return (1, 1) }
        return (UInt64(info.numer), UInt64(info.denom))
    }()

    /// Reads all processes. Executable paths never change for a process, so callers pass the
    /// identities whose path they already know and those lookups are skipped.
    func read(knownPaths: Set<ProcessIdentity>) -> ProcessSnapshot {
        let timestamp = ContinuousClock.now
        let date = Date.now
        let records = Self.kernelProcesses().map { process in
            detailed(process, readPath: !knownPaths.contains(process.identity))
        }
        return ProcessSnapshot(timestamp: timestamp, date: date, records: records)
    }

    @concurrent
    func readInBackground(knownPaths: Set<ProcessIdentity>) async -> ProcessSnapshot {
        read(knownPaths: knownPaths)
    }

    // MARK: - Kernel process list

    private static func kernelProcesses() -> [ProcessRecord] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes: [kinfo_proc] = []
        var length = 0

        // The table can grow between the size query and the read; retry a few times.
        for _ in 0..<3 {
            guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
            processes = [kinfo_proc](repeating: kinfo_proc(), count: length / stride + 32)
            length = processes.count * stride
            if sysctl(&mib, UInt32(mib.count), &processes, &length, nil, 0) == 0 { break }
            guard errno == ENOMEM else { return [] }
            length = 0
        }
        guard length > 0 else { return [] }

        return processes.prefix(length / stride).compactMap { info in
            guard info.kp_proc.p_pid >= 0 else { return nil }
            let state: ProcessState = switch Int32(info.kp_proc.p_stat) {
            case SIDL: .starting
            case SSTOP: .stopped
            case SZOMB: .zombie
            case SSLEEP: .sleeping
            default: .active
            }
            return ProcessRecord(
                identity: info.identity,
                parentPID: info.kp_eproc.e_ppid,
                uid: info.kp_eproc.e_ucred.cr_uid,
                name: cString(info.kp_proc.p_comm),
                executablePath: nil,
                state: state
            )
        }
    }

    // MARK: - libproc details

    private func detailed(_ process: ProcessRecord, readPath: Bool) -> ProcessRecord {
        var process = process
        let pid = process.pid
        guard pid > 0 else {
            // kernel_task: libproc doesn't describe it.
            return process
        }

        if readPath {
            // PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN) is a macro Swift doesn't import.
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
                let path = String(cString: buffer)
                process.executablePath = path.isEmpty ? nil : path
            }
        }

        var all = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &all, size) == size {
            let longName = Self.cString(all.pbsd.pbi_name)
            if !longName.isEmpty { process.name = longName }
            let task = all.ptinfo
            process.threadCount = Int(task.pti_threadnum)
            process.residentSize = task.pti_resident_size
            process.virtualSize = task.pti_virtual_size
            process.cpuTimeNanoseconds = nanoseconds(fromMachTime: task.pti_total_user &+ task.pti_total_system)
            if process.state == .active || process.state == .sleeping {
                process.state = task.pti_numrunning > 0 ? .running : .sleeping
            }
        }

        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        if result == 0 {
            process.memoryFootprint = usage.ri_phys_footprint
        }
        return process
    }

    private func nanoseconds(fromMachTime value: UInt64) -> UInt64 {
        guard timebase.numer != timebase.denom else { return value }
        // Divide first where possible to avoid overflow for long-running processes.
        let (quotient, remainder) = value.quotientAndRemainder(dividingBy: timebase.denom)
        return quotient &* timebase.numer &+ remainder &* timebase.numer / timebase.denom
    }

    /// Decodes a fixed-size, NUL-terminated C character tuple.
    private static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

extension kinfo_proc {
    /// The process's PID and kernel start time.
    nonisolated var identity: ProcessIdentity {
        let start = kp_proc.p_un.__p_starttime
        let microseconds = UInt64(max(start.tv_sec, 0)) * 1_000_000 + UInt64(max(start.tv_usec, 0))
        return ProcessIdentity(pid: kp_proc.p_pid, startTime: microseconds)
    }
}
