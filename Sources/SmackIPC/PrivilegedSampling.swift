import Foundation

/// Names shared by the app and its privileged helper.
public enum SmackIPC {
    /// 4: `ProcessRecord.cpuTimeNanoseconds` is in nanoseconds; earlier helpers sent Mach ticks.
    public static let helperProtocolVersion = 4
    public static let appBundleIdentifier = "it.lab42.smack"
    public static let helperIdentifier = "it.lab42.smack.helper"
    public static let machServiceName = helperIdentifier
    public static let daemonPlistName = "\(helperIdentifier).plist"
    /// Locations used by the classic launch-daemon install for builds without Developer ID.
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/\(helperIdentifier)"
    public static let installedPlistPath = "/Library/LaunchDaemons/\(daemonPlistName)"
}

/// The operations the helper exposes. Each returns encoded JSON data, or an error
/// description. Storage scans use a fixed root (/), expose metadata only, and never
/// accept a client-supplied path or command. Process inspection accepts a PID and start time.
@objc public protocol SmackPrivilegedSampling {
    @objc optional func protocolVersion(reply: @escaping (Int) -> Void)
    @objc optional func dumpBackgroundTasks(reply: @escaping (Data?, String?) -> Void)
    @objc optional func listConfigurationProfiles(reply: @escaping (Data?, String?) -> Void)
    @objc optional func queryUnifiedLog(start: Double, end: Double, reply: @escaping (Data?, String?) -> Void)
    func startStorageScan(reply: @escaping (Data?, String?) -> Void)
    func storageScanStatus(reply: @escaping (Data?, String?) -> Void)
    func cancelStorageScan(reply: @escaping (Data?, String?) -> Void)
    func collectSnapshot(reply: @escaping (Data?, String?) -> Void)
    func collectInventory(pid: Int32, startTime: Double, reply: @escaping (Data?, String?) -> Void)
    func captureFileActivity(pid: Int32, startTime: Double, reply: @escaping (Data?, String?) -> Void)
    func collectNetworkPorts(reply: @escaping (Data?, String?) -> Void)
}

/// The unified log query shared by the app and the Privileged Helper, so both read the same records.
public enum UnifiedLogQuery {
    public static let timeout: TimeInterval = 10
    public static let outputLimit = 1_048_576
    /// The widest range the Privileged Helper reads: 30 days. The user's setting can only narrow it.
    public static let maximumRange: TimeInterval = 30 * 86_400

    /// Why the helper refuses a requested range, or nil when it is acceptable. Checked in the helper,
    /// because the app's own limit cannot be trusted by a root process.
    public static func rejection(start: Double, end: Double, now: Double) -> String? {
        guard start.isFinite, end.isFinite, start >= 0, end > start, end <= now + 60 else { return "Invalid log time range" }
        guard end - start <= maximumRange else { return "Log time range is wider than 30 days" }
        return nil
    }

    public static func arguments(start: Double, end: Double) -> [String] {
        ["show", "--style", "ndjson", "--start", "@\(Int64(start))", "--end", "@\(Int64(end))"]
    }
}

public struct UnifiedLogPayload: Codable, Sendable {
    public var output: String
    public var message: String?
    public init(output: String, message: String?) { self.output = output; self.message = message }
}

/// A process observation as read from libproc. The helper is root, so it can see processes
/// owned by every user; the app also uses this type for its unprivileged sampling.
public struct ProcessRecord: Codable, Sendable, Equatable {
    public var pid: Int32
    public var parentPID: Int32
    public var startTime: Date
    public var userID: UInt32
    public var name: String
    public var executablePath: String?
    public var cpuTimeNanoseconds: UInt64
    public var physicalFootprint: UInt64
    public var bytesRead: UInt64
    public var bytesWritten: UInt64
    public var energyNanojoules: UInt64?
    public var threadCount: Int
    /// Cumulative wakeup counters; nil when `rusage_info_v6` is unavailable. Optional, so payloads from an older helper still decode.
    public var interruptWakeups: UInt64?
    public var packageIdleWakeups: UInt64?

    public init(
        pid: Int32,
        parentPID: Int32,
        startTime: Date,
        userID: UInt32,
        name: String,
        executablePath: String?,
        cpuTimeNanoseconds: UInt64,
        physicalFootprint: UInt64,
        bytesRead: UInt64,
        bytesWritten: UInt64,
        energyNanojoules: UInt64?,
        threadCount: Int,
        interruptWakeups: UInt64? = nil,
        packageIdleWakeups: UInt64? = nil
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.startTime = startTime
        self.userID = userID
        self.name = name
        self.executablePath = executablePath
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.physicalFootprint = physicalFootprint
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
        self.energyNanojoules = energyNanojoules
        self.threadCount = threadCount
        self.interruptWakeups = interruptWakeups
        self.packageIdleWakeups = packageIdleWakeups
    }
}

public struct ProcessSnapshotPayload: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var records: [ProcessRecord]
    public var helperProtocolVersion: Int?

    public init(timestamp: Date, records: [ProcessRecord], helperProtocolVersion: Int? = nil) {
        self.timestamp = timestamp
        self.records = records
        self.helperProtocolVersion = helperProtocolVersion
    }

    /// Records with CPU time in nanoseconds. A helper older than protocol 4, still installed or still running after
    /// an app update, sends Mach ticks; it runs on the same Mac, so the app's timebase converts them.
    public var recordsInNanoseconds: [ProcessRecord] {
        guard (helperProtocolVersion ?? 1) < 4 else { return records }
        return records.map { record in
            var record = record
            record.cpuTimeNanoseconds = ProcessSampling.machTicksToNanoseconds(record.cpuTimeNanoseconds)
            return record
        }
    }
}

public struct FileRecord: Codable, Sendable, Equatable {
    public var descriptor: Int32
    public var path: String
    public var kind: String

    public init(descriptor: Int32, path: String, kind: String) {
        self.descriptor = descriptor
        self.path = path
        self.kind = kind
    }
}

public struct ConnectionRecord: Codable, Sendable, Equatable {
    public var descriptor: Int32
    public var protocolName: String
    public var localAddress: String
    public var remoteAddress: String
    public var state: String

    public init(descriptor: Int32, protocolName: String, localAddress: String, remoteAddress: String, state: String) {
        self.descriptor = descriptor
        self.protocolName = protocolName
        self.localAddress = localAddress
        self.remoteAddress = remoteAddress
        self.state = state
    }
}

/// Scheduler values come from the same `proc_threadinfo` read as the name. They are optional so payloads from an
/// older helper, which sends only the name, still decode.
public struct ThreadRecord: Codable, Sendable, Equatable {
    public var id: UInt64
    public var name: String?
    /// `TH_STATE_*`: 1 running, 2 stopped, 3 waiting, 4 uninterruptible, 5 halted.
    public var runState: Int32?
    /// CPU time since the thread started, in nanoseconds.
    public var userTime: UInt64?
    public var systemTime: UInt64?
    /// The scheduler's decaying CPU average, scaled to `TH_USAGE_SCALE` (1000 = one full core).
    public var cpuUsage: Int32?
    public var priority: Int32?
    /// `POLICY_*`: 1 timeshare, 2 round-robin, 4 FIFO.
    public var policy: Int32?

    public init(id: UInt64, name: String?, runState: Int32? = nil, userTime: UInt64? = nil, systemTime: UInt64? = nil,
                cpuUsage: Int32? = nil, priority: Int32? = nil, policy: Int32? = nil) {
        self.id = id
        self.name = name
        self.runState = runState
        self.userTime = userTime
        self.systemTime = systemTime
        self.cpuUsage = cpuUsage
        self.priority = priority
        self.policy = policy
    }
}

public struct LibraryRecord: Codable, Sendable, Equatable {
    public var path: String

    public init(path: String) {
        self.path = path
    }
}

public struct InventoryPayload: Codable, Sendable, Equatable {
    public var files: [FileRecord]
    public var connections: [ConnectionRecord]
    public var threads: [ThreadRecord]
    public var libraries: [LibraryRecord]
    public var warnings: [String]

    public init(
        files: [FileRecord] = [],
        connections: [ConnectionRecord] = [],
        threads: [ThreadRecord] = [],
        libraries: [LibraryRecord] = [],
        warnings: [String] = []
    ) {
        self.files = files
        self.connections = connections
        self.threads = threads
        self.libraries = libraries
        self.warnings = warnings
    }
}

public struct SocketOwnerRecord: Codable, Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var userName: String?

    public init(pid: Int32, name: String, userName: String?) {
        self.pid = pid
        self.name = name
        self.userName = userName
    }
}

public struct SocketRecord: Codable, Sendable, Equatable {
    public var owner: SocketOwnerRecord
    public var descriptor: Int32
    public var localAddress: String
    public var remoteAddress: String
    public var state: String

    public init(owner: SocketOwnerRecord, descriptor: Int32, localAddress: String, remoteAddress: String, state: String) {
        self.owner = owner
        self.descriptor = descriptor
        self.localAddress = localAddress
        self.remoteAddress = remoteAddress
        self.state = state
    }
}

public struct SocketCollection: Codable, Sendable, Equatable {
    public var records: [SocketRecord]
    public var deniedProcessCount: Int

    public init(records: [SocketRecord], deniedProcessCount: Int) {
        self.records = records
        self.deniedProcessCount = deniedProcessCount
    }
}
