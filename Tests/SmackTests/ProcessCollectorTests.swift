import Foundation
import SmackIPC
import Testing
@testable import Smack

@Test func nestedVisibleAppKeepsItsOwnHelpers() {
    let outer = makeProcess(pid: 10, path: "/Applications/Example.app/Contents/MacOS/Example")
    let nested = makeProcess(pid: 13, path: "/Applications/Example.app/Contents/Applications/Nested.app/Contents/MacOS/Nested")
    let nestedHelper = makeProcess(pid: 14, path: "/Applications/Example.app/Contents/Applications/Nested.app/Contents/Resources/worker")
    let outerHelper = makeProcess(pid: 11, path: "/Applications/Example.app/Contents/Frameworks/Helper")
    let metadata: [Int32: VisibleApplicationMetadata] = [
        10: VisibleApplicationMetadata(name: "Example", bundleIdentifier: "com.example", executablePath: outer.executablePath),
        13: VisibleApplicationMetadata(name: "Nested", bundleIdentifier: "com.example.nested", executablePath: nested.executablePath)
    ]
    let result = ProcessCollector.groupApplications([outer, outerHelper, nested, nestedHelper], metadata: metadata)
    let pids = { (id: String) in result.applications.first { $0.id == id }?.processes.map(\.identity.pid).sorted() }
    #expect(pids("com.example") == [10, 11])
    #expect(pids("com.example.nested") == [13, 14])
    #expect(result.background.isEmpty)
}

@Test func applicationTotalsFollowItsProcesses() {
    var first = makeProcess(pid: 20, path: "/a")
    first.cpuUsage = 12.5
    first.memoryBytes = 1_000
    first.diskReadRate = 40
    var second = makeProcess(pid: 21, path: "/b")
    second.cpuUsage = 7.5
    second.memoryBytes = 2_000
    second.energyImpact = 3.5
    second.networkThroughput = ProcessNetworkThroughput(receiveRate: 10, sendRate: 5)
    var application = ApplicationMetrics(id: "app", name: "App", processes: [first, second])
    #expect(application.cpuUsage == 20)
    #expect(application.memoryBytes == 3_000)
    #expect(application.diskReadRate == 40)
    #expect(application.energyImpact == 3.5)
    #expect(application.networkThroughput?.receiveRate == 10)
    application.processes = [first]
    #expect(application.cpuUsage == 12.5)
    #expect(application.energyImpact == nil)
    #expect(application.networkThroughput == nil)
}

@Test func applicationMetadataExpiresTenSecondsAfterItWasRead() {
    let builder = ProcessSnapshotBuilder()
    #expect(builder.freshApplicationMetadata(now: 100) == nil)
    builder.updateApplicationMetadata([1: VisibleApplicationMetadata(name: "App")], now: 100)
    #expect(builder.freshApplicationMetadata(now: 109)?[1]?.name == "App")
    // Building with the cached metadata must not extend its lifetime, or new apps would never be seen.
    _ = builder.build(records: [], timestamp: Date(), metadata: builder.freshApplicationMetadata(now: 109) ?? [:])
    #expect(builder.freshApplicationMetadata(now: 110) == nil)
}

@Test func machTicksConvertToNanosecondsOnIntelAndAppleSilicon() {
    #expect(ProcessSampling.machTicksToNanoseconds(1_234_567, numer: 1, denom: 1) == 1_234_567)
    #expect(ProcessSampling.machTicksToNanoseconds(300_000, numer: 125, denom: 3) == 12_500_000)
    #expect(ProcessSampling.machTicksToNanoseconds(1_000_000_000, numer: 125, denom: 3) == 41_666_666_666)
    #expect(ProcessSampling.machTicksToNanoseconds(0, numer: 125, denom: 3) == 0)
    #expect(ProcessSampling.machTicksToNanoseconds(500, numer: 125, denom: 0) == 0)
    #expect(ProcessSampling.machTicksToNanoseconds(UInt64.max, numer: 125, denom: 3) == UInt64.max)
}

@Test func helperPayloadsBeforeProtocolFourAreConvertedFromMachTicks() {
    let record = ProcessRecord(
        pid: 1, parentPID: 0, startTime: Date(timeIntervalSince1970: 1), userID: 0, name: "launchd",
        executablePath: nil, cpuTimeNanoseconds: 3_000_000, physicalFootprint: 0, bytesRead: 0, bytesWritten: 0,
        energyNanojoules: nil, threadCount: 1
    )
    let ticks = ProcessSampling.machTicksToNanoseconds(3_000_000)
    for version in [nil, 1, 3] {
        let old = ProcessSnapshotPayload(timestamp: Date(), records: [record], helperProtocolVersion: version)
        #expect(old.recordsInNanoseconds.map(\.cpuTimeNanoseconds) == [ticks])
    }
    let current = ProcessSnapshotPayload(timestamp: Date(), records: [record], helperProtocolVersion: SmackIPC.helperProtocolVersion)
    #expect(current.recordsInNanoseconds.map(\.cpuTimeNanoseconds) == [3_000_000])
}

/// The sampled CPU time of this process must agree with getrusage, which reports real time units; raw Mach ticks
/// on Apple silicon are 41.67 times smaller.
@Test func sampledCPUTimeMatchesGetrusage() throws {
    func rusageNanoseconds() -> UInt64 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let micros = (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1_000_000
            + Int(usage.ru_utime.tv_usec) + Int(usage.ru_stime.tv_usec)
        return UInt64(micros) * 1_000
    }
    let before = rusageNanoseconds()
    let record = try #require(ProcessSampling.records().first { $0.pid == getpid() })
    let after = rusageNanoseconds()
    #expect(Double(record.cpuTimeNanoseconds) >= Double(before) * 0.9)
    #expect(Double(record.cpuTimeNanoseconds) <= Double(after) * 1.1 + 10_000_000)
}

@Test func pathCacheHoldsOnlyLiveProcessesAndKeepsTheirPaths() {
    var cache = ProcessPathCache()
    let first = ProcessSampling.records(restrictUsageToCurrentProcess: true, pathCache: &cache)
    #expect(cache.count == first.count)
    let second = ProcessSampling.records(restrictUsageToCurrentProcess: true, pathCache: &cache)
    #expect(cache.count == second.count)
    let path = { (records: [ProcessRecord]) in records.first { $0.pid == getpid() }?.executablePath }
    #expect(path(second) != nil)
    #expect(path(second) == path(first))
}

@Test func groupsVisibleAppsAndTheirHelpersWithoutDuplication() {
    let main = makeProcess(pid: 10, path: "/Applications/Example.app/Contents/MacOS/Example")
    let helper = makeProcess(pid: 11, path: "/Applications/Example.app/Contents/Frameworks/Helper")
    let daemon = makeProcess(pid: 12, path: "/usr/libexec/exampled")
    let metadata: [Int32: VisibleApplicationMetadata] = [10: VisibleApplicationMetadata(name: "Example", bundleIdentifier: "com.example", executablePath: main.executablePath)]
    let result = ProcessCollector.groupApplications([main, helper, daemon], metadata: metadata)
    #expect(result.applications.count == 1)
    #expect(result.applications[0].processes.map(\.identity.pid).sorted() == [10, 11])
    #expect(result.applications[0].bundleIdentifier == "com.example")
    #expect(result.applications[0].executablePath == main.executablePath)
    #expect(result.background.map(\.identity.pid) == [12])
}

@Test func processIdentityDistinguishesPIDReuse() {
    let first = ProcessIdentity(pid: 42, startTime: Date(timeIntervalSince1970: 1))
    let second = ProcessIdentity(pid: 42, startTime: Date(timeIntervalSince1970: 2))
    #expect(first.id != second.id)
}

@Test func liveCollectorsReturnRealMetricsAndInventory() async throws {
    let system = SystemCollector()
    _ = system.collectSystemSample()
    try await Task.sleep(for: .milliseconds(20))
    let sample = system.collectSystemSample()
    #expect(sample.memory.totalBytes > 0)
    #expect(!sample.cpu.coreUsage.isEmpty)
    #expect(sample.interfaces.contains { $0.bytesReceived > 0 && $0.bytesSent > 0 })
    // GPU discovery can return "Unknown" when the environment exposes no accelerator.
    #expect(!sample.gpuName.isEmpty)

    let processes = try #require(await ProcessCollector().collectProcessSnapshot(includePrivileged: false))
    let all = processes.applications.flatMap(\.processes) + processes.backgroundProcesses
    #expect(!all.isEmpty)
    if let current = all.first(where: { $0.identity.pid == getpid() }) {
        _ = await InventoryCollector().collectInventory(for: current, includePrivileged: false)
        #expect(current.threadCount > 0)
    }
}

@Test func snapshotBuilderComputesRatesFromCumulativeRecords() {
    let start = Date(timeIntervalSince1970: 1_000)
    let builder = ProcessSnapshotBuilder()
    let first = ProcessRecord(
        pid: 77, parentPID: 1, startTime: start, userID: 501, name: "example",
        executablePath: "/usr/bin/example", cpuTimeNanoseconds: 1_000_000_000,
        physicalFootprint: 2_048, bytesRead: 100, bytesWritten: 200,
        energyNanojoules: 1_000, threadCount: 4
    )
    let second = ProcessRecord(
        pid: 77, parentPID: 1, startTime: start, userID: 501, name: "example",
        executablePath: "/usr/bin/example", cpuTimeNanoseconds: 1_500_000_000,
        physicalFootprint: 4_096, bytesRead: 300, bytesWritten: 600,
        energyNanojoules: 3_000, threadCount: 4
    )

    _ = builder.build(records: [first], timestamp: start)
    let snapshot = builder.build(records: [second], timestamp: start.addingTimeInterval(1))
    let process = snapshot.backgroundProcesses.first

    #expect(process?.cpuUsage == 50)
    #expect(process?.memoryBytes == 4_096)
    #expect(process?.diskReadRate == 200)
    #expect(process?.diskWriteRate == 400)
    #expect(abs((process?.energyImpact ?? 0) - 0.000002) < 1e-12)
}

@Test func processSamplingIncludesTheCurrentProcess() {
    let records = ProcessSampling.records()
    #expect(records.contains { $0.pid == getpid() })
}

@Test func restrictedProcessSamplingSkipsUsageForOtherProcesses() {
    let records = ProcessSampling.records(restrictUsageToCurrentProcess: true)
    #expect(records.contains { $0.pid == getpid() })
    #expect(records.allSatisfy { $0.pid == getpid() || ($0.bytesRead == 0 && $0.bytesWritten == 0 && $0.energyNanojoules == nil) })
    // Memory falls back to resident size rather than zero.
    #expect(records.contains { $0.pid != getpid() && $0.physicalFootprint > 0 })
    #expect(ProcessSampling.allProcessIdentifiers(preferSysctl: true).contains(getpid()))
}

private func makeProcess(pid: Int32, path: String) -> ProcessMetrics {
    ProcessMetrics(
        identity: ProcessIdentity(pid: pid, startTime: Date(timeIntervalSince1970: 1)),
        name: "Example", parentPID: 1, bundleIdentifier: nil, executablePath: path, userName: nil,
        cpuUsage: 0, memoryBytes: 0, diskReadRate: 0, diskWriteRate: 0, energyImpact: nil,
        threadCount: 1, isApplication: false
    )
}
