import Darwin
import Foundation

/// Executable paths of process instances seen in the previous sample, so a long-running process costs one
/// `proc_pidpath` call instead of one per sample. Entries for exited processes are dropped on the next sample.
public struct ProcessPathCache: Sendable {
    /// `exec` keeps the PID and start time but replaces the program, so the name is part of the key.
    fileprivate struct Key: Hashable, Sendable {
        var pid: pid_t
        var startSeconds: UInt64
        var startMicroseconds: UInt64
        var name: String
    }

    fileprivate var paths: [Key: String?] = [:]

    public init() {}

    public var count: Int { paths.count }
}

/// Reads process metadata through libproc. Used by the app for unprivileged sampling and by
/// the root helper for all-users sampling. The call is read-only and never inspects memory.
public enum ProcessSampling {
    /// Units of `proc_taskinfo` CPU times: Mach absolute time, which is nanoseconds on Intel and
    /// 125/3 ns ticks on Apple silicon.
    private static let timebase: (numer: UInt32, denom: UInt32) = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return (1, 1) }
        return (info.numer, info.denom)
    }()

    /// Converts Mach absolute time ticks to nanoseconds with this Mac's timebase.
    public static func machTicksToNanoseconds(_ ticks: UInt64) -> UInt64 {
        machTicksToNanoseconds(ticks, numer: timebase.numer, denom: timebase.denom)
    }

    /// Converts Mach absolute time ticks to nanoseconds without overflowing the intermediate product.
    public static func machTicksToNanoseconds(_ ticks: UInt64, numer: UInt32, denom: UInt32) -> UInt64 {
        guard ticks > 0, denom > 0 else { return 0 }
        if numer == denom { return ticks }
        let product = ticks.multipliedFullWidth(by: UInt64(numer))
        let divisor = UInt64(denom)
        if product.high >= divisor { return UInt64.max }
        return divisor.dividingFullWidth(product).quotient
    }

    /// `restrictUsageToCurrentProcess` is set under the App Sandbox, which denies `proc_pid_rusage` for other
    /// processes and `proc_listallpids`; both denied calls are skipped instead of failing on every sample.
    public static func records(restrictUsageToCurrentProcess: Bool = false) -> [ProcessRecord] {
        collect(restrictUsageToCurrentProcess: restrictUsageToCurrentProcess, previousPaths: nil).records
    }

    /// Same as `records(restrictUsageToCurrentProcess:)`, reusing the executable paths in `pathCache`.
    public static func records(restrictUsageToCurrentProcess: Bool = false, pathCache: inout ProcessPathCache) -> [ProcessRecord] {
        let result = collect(restrictUsageToCurrentProcess: restrictUsageToCurrentProcess, previousPaths: pathCache.paths)
        pathCache.paths = result.paths
        return result.records
    }

    private static func collect(
        restrictUsageToCurrentProcess: Bool,
        previousPaths: [ProcessPathCache.Key: String?]?
    ) -> (records: [ProcessRecord], paths: [ProcessPathCache.Key: String?]) {
        let pids = allProcessIdentifiers(preferSysctl: restrictUsageToCurrentProcess)
        let currentPID = getpid()
        var records: [ProcessRecord] = []
        records.reserveCapacity(pids.count)
        var paths: [ProcessPathCache.Key: String?] = [:]
        if previousPaths != nil { paths.reserveCapacity(pids.count) }
        for pid in pids {
            let skipUsage = restrictUsageToCurrentProcess && pid != currentPID
            if let record = record(for: pid, skipUsage: skipUsage, previousPaths: previousPaths, paths: &paths) {
                records.append(record)
            }
        }
        return (records, paths)
    }

    /// `preferSysctl` skips `proc_listallpids`, which the App Sandbox denies, and goes straight to the sysctl table.
    public static func allProcessIdentifiers(preferSysctl: Bool = false) -> [pid_t] {
        if preferSysctl { return processIdentifiersFromSysctl() }
        let listed = processIdentifiersFromLibproc()
        if !listed.isEmpty { return listed }
        // App Sandbox denies process-info-listpids. The sysctl process table is a separate
        // operation and remains available in the sandbox, so use it as the fallback.
        return processIdentifiersFromSysctl()
    }

    /// User name for `uid`, through the reentrant `getpwuid_r`: collectors on different actors may call it at once.
    public static func userName(for uid: uid_t) -> String? {
        var password = passwd()
        var result: UnsafeMutablePointer<passwd>?
        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: 4_096) { buffer -> String? in
            guard let base = buffer.baseAddress,
                  getpwuid_r(uid, &password, base, buffer.count, &result) == 0,
                  result != nil, let name = password.pw_name else { return nil }
            return String(validatingCString: name)
        }
    }

    private static func processIdentifiersFromLibproc() -> [pid_t] {
        // proc_listallpids returns a PID count, not a byte count. The buffer argument is bytes.
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        var capacity = Int(estimatedCount) + 64

        for _ in 0..<2 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let actualCount = proc_listallpids(
                &pids,
                Int32(capacity * MemoryLayout<pid_t>.size)
            )
            guard actualCount > 0 else { return [] }
            if Int(actualCount) <= capacity {
                return Array(pids.prefix(Int(actualCount))).filter { $0 > 0 }
            }
            capacity = Int(actualCount) + 64
        }
        return []
    }

    private static func processIdentifiersFromSysctl() -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 8)
        let result = processes.withUnsafeMutableBytes { buffer in
            sysctl(&mib, 4, buffer.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return [] }
        return processes.prefix(size / stride).map(\.kp_proc.p_pid).filter { $0 > 0 }
    }

    private static func record(
        for pid: pid_t,
        skipUsage: Bool,
        previousPaths: [ProcessPathCache.Key: String?]?,
        paths: inout [ProcessPathCache.Key: String?]
    ) -> ProcessRecord? {
        var information = proc_taskallinfo()
        let informationSize = Int32(MemoryLayout<proc_taskallinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &information, informationSize) == informationSize else {
            return nil
        }

        let bsd = information.pbsd
        let usage = skipUsage ? nil : resourceUsage(for: pid)
        let name = processName(for: pid, information: bsd)
        let executablePath: String?
        if let previousPaths {
            let key = ProcessPathCache.Key(
                pid: pid, startSeconds: bsd.pbi_start_tvsec, startMicroseconds: bsd.pbi_start_tvusec, name: name
            )
            executablePath = previousPaths[key] ?? processPath(for: pid)
            paths[key] = executablePath
        } else {
            executablePath = processPath(for: pid)
        }
        let startTime = Date(
            timeIntervalSince1970: Double(bsd.pbi_start_tvsec)
                + Double(bsd.pbi_start_tvusec) / 1_000_000
        )
        return ProcessRecord(
            pid: pid,
            parentPID: Int32(bitPattern: bsd.pbi_ppid),
            startTime: startTime,
            userID: bsd.pbi_uid,
            name: name,
            executablePath: executablePath,
            cpuTimeNanoseconds: machTicksToNanoseconds(information.ptinfo.pti_total_user &+ information.ptinfo.pti_total_system),
            // The sandbox denies the footprint; resident size is the closest figure it still allows.
            physicalFootprint: usage?.physicalFootprint ?? (skipUsage ? information.ptinfo.pti_resident_size : 0),
            bytesRead: usage?.bytesRead ?? 0,
            bytesWritten: usage?.bytesWritten ?? 0,
            energyNanojoules: usage?.energyNanojoules,
            threadCount: Int(max(0, information.ptinfo.pti_threadnum)),
            interruptWakeups: usage?.interruptWakeups,
            packageIdleWakeups: usage?.packageIdleWakeups
        )
    }

    private struct Usage {
        var physicalFootprint: UInt64
        var bytesRead: UInt64
        var bytesWritten: UInt64
        var energyNanojoules: UInt64?
        /// Nil when only `rusage_info_v2` is available, which has no wakeup counters.
        var interruptWakeups: UInt64?
        var packageIdleWakeups: UInt64?
    }

    private static func resourceUsage(for pid: pid_t) -> Usage? {
        var current = rusage_info_v6()
        let currentResult = withUnsafeMutablePointer(to: &current) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        if currentResult == 0 {
            return Usage(
                physicalFootprint: current.ri_phys_footprint,
                bytesRead: current.ri_diskio_bytesread,
                bytesWritten: current.ri_diskio_byteswritten,
                energyNanojoules: current.ri_energy_nj,
                interruptWakeups: current.ri_interrupt_wkups,
                packageIdleWakeups: current.ri_pkg_idle_wkups
            )
        }

        var fallback = rusage_info_v2()
        let fallbackResult = withUnsafeMutablePointer(to: &fallback) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard fallbackResult == 0 else { return nil }
        return Usage(
            physicalFootprint: fallback.ri_phys_footprint,
            bytesRead: fallback.ri_diskio_bytesread,
            bytesWritten: fallback.ri_diskio_byteswritten,
            energyNanojoules: nil,
            interruptWakeups: nil,
            packageIdleWakeups: nil
        )
    }

    private static func processName(for pid: pid_t, information: proc_bsdinfo) -> String {
        let name = string(from: information.pbi_name)
        if !name.isEmpty { return name }
        let command = string(from: information.pbi_comm)
        if !command.isEmpty { return command }

        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
            let value = string(from: buffer)
            if !value.isEmpty { return value }
        }
        return "Process \(pid)"
    }

    private static func processPath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = string(from: buffer)
        return path.isEmpty ? nil : path
    }

    private static func string<T>(from value: T) -> String {
        withUnsafeBytes(of: value) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func string(from buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
