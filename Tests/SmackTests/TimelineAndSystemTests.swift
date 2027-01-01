import AppKit
import Foundation
import Synchronization
import SmackIPC
import Testing
@testable import Smack

// MARK: Timeline view model

@MainActor
@Test func extendedRangesAndFullRangeUseAvailableEvents() async {
    let model = TimelineViewModel()
    let now = Date(timeIntervalSince1970: 3_000_000)
    model.select(range: .days15)
    #expect(model.window(now: now).duration == 15 * 86_400)
    model.select(range: .month1)
    #expect(model.window(now: now).duration == 30 * 86_400)
    model.select(range: .full)
    let oldest = obsEvent(at: 100, subject: "old")
    let newest = obsEvent(at: 200, subject: "new")
    var queryStart: Date?
    await model.load { start, _, _ in
        queryStart = start
        return [newest, oldest]
    }
    #expect(queryStart == Date(timeIntervalSince1970: 0))
    #expect(model.window(now: now).start == oldest.timestamp)
}

@MainActor
@Test func checkedLogFilesJoinTheWindowAndCanBeFilteredByPath() async {
    let model = TimelineViewModel()
    let inside = obsEvent(.processStarted, at: 150, subject: "smack")
    var line = obsEvent(.fileLog, at: 160, subject: "line")
    line.details["path"] = "/logs/a.log"
    var late = obsEvent(.fileLog, at: 900, subject: "late")
    late.details["path"] = "/logs/a.log"
    model.customStart = Date(timeIntervalSince1970: 200)
    model.customEnd = Date(timeIntervalSince1970: 100)
    model.applyCustomWindow()
    #expect(model.customWindow == nil, "a reversed range is ignored")
    model.customStart = Date(timeIntervalSince1970: 100)
    model.customEnd = Date(timeIntervalSince1970: 200)
    model.applyCustomWindow()
    await model.load { _, _, _ in [inside] }
    model.fileSources = [TimelineFileSource(path: "/logs/a.log", start: line.timestamp, end: late.timestamp,
                                            sampled: false, events: [line, late])]
    #expect(model.filtered.map(\.subject) == ["smack"], "unchecked files add nothing")
    model.checkedFiles = ["/logs/a.log"]
    #expect(model.filtered.map(\.subject) == ["line", "smack"])
    #expect(model.graphSelectedIndex == 0)
    model.sourceFilter = "/logs/a.log"
    #expect(model.filtered.map(\.subject) == ["line"])
    model.sourceFilter = "File logs"
    #expect(model.filtered.map(\.subject) == ["line"])
    model.sourceFilter = "Smack"
    #expect(model.filtered.map(\.subject) == ["smack"])
}

@MainActor
@Test func aMissingPrivilegedHelperIsReportedBesideRecordedEvents() async {
    let model = TimelineViewModel()
    model.includeLogs = true
    model.useHelper = true
    await model.load { _, _, _ in [obsEvent(at: Date().timeIntervalSince1970 - 5, subject: "smack")] }
    #expect(model.loaded.map(\.subject) == ["smack"])
    #expect(model.sourceMessage?.contains("Privileged Helper unavailable") == true)
}

@MainActor
@Test func graphEventNavigationFollowsTimeAndCurrentFilters() async {
    let model = TimelineViewModel()
    let older = obsEvent(.processStarted, at: 100, subject: "older")
    let middle = obsEvent(.systemWake, at: 200, subject: "middle")
    let newer = obsEvent(.processExited, at: 300, subject: "newer")
    await model.load { _, _, _ in [middle, older, newer] }
    #expect(model.graphSelectedEvent?.id == older.id)
    model.navigateGraphEvent(.next)
    #expect(model.graphSelectedEvent?.id == middle.id)
    model.navigateGraphEvent(.last)
    #expect(model.graphSelectedEvent?.id == newer.id)
    model.navigateGraphEvent(.previous)
    #expect(model.graphSelectedEvent?.id == middle.id)
    model.query = "older"
    #expect(model.graphSelectedEvent?.id == older.id)
    model.navigateGraphEvent(.first)
    #expect(model.graphSelectedEvent?.id == older.id)
    model.query = "missing"
    #expect(model.graphSelectedEvent == nil)
}

@MainActor
@Test func timelineGroupsByMinuteNewestFirst() {
    let events = [
        obsEvent(at: 3_660, subject: "c"), obsEvent(at: 3_630, subject: "b"), obsEvent(at: 3_610, subject: "a"),
    ]
    let groups = TimelineViewModel.groups(of: events)
    #expect(groups.count == 2)
    #expect(groups[0].events.map(\.subject) == ["c"])
    #expect(groups[1].events.map(\.subject) == ["b", "a"])
    #expect(groups.flatMap(\.events).map(\.subject) == ["c", "b", "a"])
    #expect(groups[0].minute.timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0)
}

@MainActor
@Test func kindFiltersAndSearchRunInMemory() async {
    let model = TimelineViewModel()
    let events = [
        obsEvent(.processStarted, at: 100, subject: "alpha"),
        obsEvent(.listenerOpened, at: 101, subject: "TCP :80", processName: "nginx"),
        obsEvent(.systemWake, at: 102, subject: "wake"),
    ]
    await model.load { _, _, _ in events }
    #expect(model.filtered.count == 3)
    model.toggle(.listenerOpened)
    #expect(model.filtered.map(\.subject) == ["TCP :80"])
    model.selectedKinds = []
    model.toggle(group: .system)
    #expect(model.isSelected(group: .system))
    #expect(model.filtered.map(\.subject) == ["wake"])
    model.toggle(group: .system)
    #expect(model.selectedKinds.isEmpty)
    model.query = "nginx"
    #expect(model.filtered.count == 1)
}

@MainActor
@Test func visibleEventsAreCappedAt500() async {
    let model = TimelineViewModel()
    let events = (0..<650).map { obsEvent(at: 10_000 - Double($0), subject: "e\($0)") }
    await model.load { _, _, _ in events }
    #expect(model.visibleEvents.count == TimelineViewModel.visibleLimit)
    #expect(model.isCapped)
}

@MainActor
@Test func customWindowOverridesTheRangeUntilARangeIsChosen() {
    let model = TimelineViewModel()
    let window = DateInterval(start: Date(timeIntervalSince1970: 1_000), end: Date(timeIntervalSince1970: 2_000))
    model.open(window: window)
    #expect(model.window() == window)
    #expect(model.requestID.hasPrefix("custom"))
    model.select(range: .hours6)
    #expect(model.customWindow == nil)
    #expect(model.requestID == "6h")
    let now = Date(timeIntervalSince1970: 100_000)
    #expect(model.window(now: now).duration == TimelineRange.hours6.interval)
}

@MainActor
@Test func loadFailureIsReportedAndRecovers() async {
    struct Failure: Error {}
    let model = TimelineViewModel()
    await model.load { _, _, _ in throw Failure() }
    #expect(model.loadFailed)
    #expect(model.loaded.isEmpty)
    await model.load { _, _, _ in [obsEvent(at: 1)] }
    #expect(!model.loadFailed)
    #expect(model.loaded.count == 1)
}

@MainActor
@Test func graphLanesFollowTheKindFilter() {
    #expect(TimelineViewModel.lanes(for: []) == ActivityEventKind.Group.allCases)
    #expect(TimelineViewModel.lanes(for: [.systemWake, .processStarted, .processExited]) == [.processes, .system])
}

@Test func graphHitTestPicksTheLaneAndClosestEventsFirst() {
    let events = [
        obsEvent(.processStarted, at: 100, subject: "far"),
        obsEvent(.processStarted, at: 104, subject: "near"),
        obsEvent(.processExited, at: 107, subject: "nearer"),
        obsEvent(.listenerOpened, at: 105, subject: "other lane"),
    ]
    let hits = TimelineViewModel.events(near: Date(timeIntervalSince1970: 105), lane: .processes, in: events, tolerance: 3)
    #expect(hits.map(\.subject) == ["near", "nearer"])
}

@MainActor
@Test func truncationIsReportedOnlyAtTheReadLimit() async {
    let model = TimelineViewModel()
    await model.load { _, _, _ in [obsEvent(at: 5), obsEvent(at: 2)] }
    #expect(model.truncatedBefore == nil)
    let full = (0..<model.fetchLimit).map { obsEvent(at: 10_000 - Double($0), subject: "e\($0)") }
    await model.load { _, _, _ in full }
    #expect(model.truncatedBefore == Date(timeIntervalSince1970: 10_000 - Double(model.fetchLimit - 1)))
}

// MARK: Wakeups

@Test func wakeupRatesNeedTwoSamplesAndNeverSpikeOnReset() {
    let builder = ProcessSnapshotBuilder()
    func record(_ interrupt: UInt64?, idle: UInt64?, pid: Int32 = 5, start: Double = 1) -> ProcessRecord {
        ProcessRecord(
            pid: pid, parentPID: 1, startTime: Date(timeIntervalSince1970: start), userID: 0, name: "w", executablePath: nil,
            cpuTimeNanoseconds: 0, physicalFootprint: 0, bytesRead: 0, bytesWritten: 0, energyNanojoules: nil, threadCount: 1,
            interruptWakeups: interrupt, packageIdleWakeups: idle
        )
    }
    func first(_ snapshot: ProcessSnapshot) -> ProcessMetrics? {
        (snapshot.applications.flatMap(\.processes) + snapshot.backgroundProcesses).first
    }
    let t0 = Date(timeIntervalSince1970: 1_000)
    #expect(first(builder.build(records: [record(100, idle: 50)], timestamp: t0))?.wakeupsPerSecond == 0)
    let second = first(builder.build(records: [record(120, idle: 70)], timestamp: t0.addingTimeInterval(2)))
    #expect(second?.interruptWakeupsPerSecond == 10)
    #expect(second?.packageIdleWakeupsPerSecond == 10)
    // Counter reset.
    let reset = first(builder.build(records: [record(5, idle: 3)], timestamp: t0.addingTimeInterval(4)))
    #expect(reset?.wakeupsPerSecond == 0)
    // Unavailable counters.
    let missing = first(builder.build(records: [record(nil, idle: nil)], timestamp: t0.addingTimeInterval(6)))
    #expect(missing?.wakeupsPerSecond == 0)
    // Zero elapsed time.
    let same = first(builder.build(records: [record(50, idle: 50)], timestamp: t0.addingTimeInterval(6)))
    #expect(same?.wakeupsPerSecond == 0)
    // New process with the same PID is a new identity.
    let reused = first(builder.build(records: [record(1_000, idle: 1_000, start: 99)], timestamp: t0.addingTimeInterval(8)))
    #expect(reused?.wakeupsPerSecond == 0)
}

@Test func wakeupRecordsDecodeFromAnOlderHelperPayload() throws {
    let record = ProcessRecord(
        pid: 1, parentPID: 0, startTime: Date(timeIntervalSince1970: 1), userID: 0, name: "x", executablePath: nil,
        cpuTimeNanoseconds: 0, physicalFootprint: 0, bytesRead: 0, bytesWritten: 0, energyNanojoules: nil, threadCount: 1
    )
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    object.removeValue(forKey: "interruptWakeups")
    object.removeValue(forKey: "packageIdleWakeups")
    let decoded = try JSONDecoder().decode(ProcessRecord.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.interruptWakeups == nil)
}

// MARK: Formatting and system information

@Test func wakeupAndPressureFormatting() {
    // The decimal separator follows the locale.
    let tenth = 12.4.formatted(.number.precision(.fractionLength(1)))
    #expect(Formatting.wakeups(12.44) == "\(tenth)/s")
    #expect(Formatting.wakeups(-3) == "\(0.0.formatted(.number.precision(.fractionLength(1))))/s")
    #expect(Formatting.pressure(.unavailable) == "Unavailable")
    #expect(Formatting.pressure(.critical) == "Critical")
    #expect(Formatting.pressure(historyValue: 0.4) == "Normal")
    #expect(Formatting.pressure(historyValue: 1.2) == "Warning")
    #expect(Formatting.pressure(historyValue: 1.9) == "Critical")
}

// MARK: Observers

private final class EventBox: Sendable {
    private let items = Mutex<[String]>([])
    func add(_ item: String) { items.withLock { $0.append(item) } }
    var all: [String] { items.withLock { $0 } }
}

@MainActor
@Test func observersForwardNotificationsAndStopAfterRemoval() async throws {
    let box = EventBox()
    let center = NotificationCenter()
    let observers = ActivitySystemObservers(
        handlers: .init(
            volumeMounted: { path, name in box.add("mount:\(path):\(name)") },
            volumeUnmounted: { path in box.add("unmount:\(path)") },
            sleep: { box.add("sleep") },
            wake: { box.add("wake") },
            powerSource: { charging, _ in box.add("power:\(charging)") }
        ),
        notificationCenter: center,
        readPowerState: { nil }
    )
    observers.install()
    center.post(name: NSWorkspace.willSleepNotification, object: nil)
    center.post(name: NSWorkspace.didWakeNotification, object: nil)
    center.post(name: NSWorkspace.didMountNotification, object: nil, userInfo: [
        NSWorkspace.volumeURLUserInfoKey: URL(fileURLWithPath: "/Volumes/USB"),
        NSWorkspace.localizedVolumeNameUserInfoKey: "USB",
    ])
    center.post(name: NSWorkspace.didUnmountNotification, object: nil, userInfo: [NSWorkspace.volumeURLUserInfoKey: URL(fileURLWithPath: "/Volumes/USB")])
    for _ in 0..<50 where box.all.count < 4 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(Set(box.all) == ["sleep", "wake", "mount:/Volumes/USB:USB", "unmount:/Volumes/USB"])

    observers.remove()
    center.post(name: NSWorkspace.willSleepNotification, object: nil)
    try await Task.sleep(for: .milliseconds(100))
    #expect(box.all.count == 4)
}

@MainActor
@Test func onlyAPowerSourceChangeIsReported() {
    var state = ActivitySystemObservers.PowerState(onExternalPower: true, chargePercent: 50)
    let reported = EventBox()
    let observers = ActivitySystemObservers(
        handlers: .init(volumeMounted: { _, _ in }, volumeUnmounted: { _ in }, sleep: {}, wake: {}, powerSource: { charging, _ in reported.add(String(charging)) }),
        notificationCenter: NotificationCenter(),
        readPowerState: { state }
    )
    observers.install()
    defer { observers.remove() }
    observers.powerSourceChanged()
    state.chargePercent = 51
    observers.powerSourceChanged()
    #expect(reported.all.isEmpty)
    state.onExternalPower = false
    observers.powerSourceChanged()
    #expect(reported.all == ["false"])
}

// MARK: Settings

@Test func activitySettingsClampAndDefault() throws {
    var settings = CollectionSettings()
    #expect(settings.activity.eventRetentionDays == 7)
    #expect(!settings.activity.recordConnectionEvents)
    #expect(settings.activity.showEventsOnCharts)
    settings.activity.eventRetentionDays = 999
    settings.validate()
    #expect(settings.activity.eventRetentionDays == 30)
    settings.activity.eventRetentionDays = 0
    settings.validate()
    #expect(settings.activity.eventRetentionDays == 1)
    let legacy = try JSONDecoder().decode(CollectionSettings.self, from: Data("{}".utf8))
    #expect(legacy.activity.eventRetentionDays == 7)
}

@Test @MainActor func timelineDateFieldsFollowTheChosenRange() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let model = TimelineViewModel()
    #expect(abs(model.customEnd.timeIntervalSince(model.customStart) - 3_600) < 1, "the first range is one hour")
    model.select(range: .hour1, now: now)
    #expect(model.customStart == now.addingTimeInterval(-3_600))
    #expect(model.customEnd == now)
    let strip = DateInterval(start: now.addingTimeInterval(-500), duration: 300)
    model.open(window: strip)
    #expect(model.customStart == strip.start && model.customEnd == strip.end)
}
