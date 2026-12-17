import Foundation
import SmackIPC
import Testing
@testable import Smack

private func insights(_ section: String?, since: Double? = nil, until: Double? = nil, metric: String? = nil) -> ControlRequest {
    var request = ControlRequest(op: "insights")
    request.action = section
    request.since = since
    request.until = until
    request.metric = metric
    return request
}

@Test func insightsRequestsAllowOnlyTheFieldsOfTheirSection() throws {
    for section in [nil, "summary", "disk", "churn", "destinations", "crashes", "pattern"] {
        #expect(throws: Never.self) { try insights(section).validate() }
    }
    #expect(throws: ControlError.self) { try insights("bogus").validate() }
    #expect(throws: Never.self) { try insights("disk", since: 100, until: 200).validate() }
    #expect(throws: Never.self) { try insights("pattern", since: 100, metric: "cpu").validate() }
    #expect(throws: ControlError.self) { try insights("disk", metric: "cpu").validate() }
    #expect(throws: ControlError.self) { try insights(nil, since: 100).validate() }
    #expect(throws: ControlError.self) { try insights("summary", since: 100).validate() }
    #expect(throws: ControlError.self) { try insights("destinations", since: 100).validate() }
    // Sections are not actions of other operations.
    var alerts = ControlRequest(op: "alerts")
    alerts.action = "disk"
    #expect(throws: ControlError.self) { try alerts.validate() }
    let decoded = try ControlRequest.decode(JSONEncoder().encode(insights("crashes", since: 100)))
    #expect(decoded.action == "crashes")
}

private struct Fixture {
    let directory: URL
    let repository: HistoryRepository
    init() throws {
        directory = try obsTemporaryDirectory()
        repository = try HistoryRepository(databaseURL: directory.appendingPathComponent("h.sqlite"))
    }
}

private func utc() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 1
    return calendar
}

private func respond(_ request: ControlRequest, _ fixture: Fixture, settings: CollectionSettings = CollectionSettings(),
                     scans: ScanCounter = ScanCounter(), reports: [ActivityEvent] = [], now: Date) async -> ControlResponse {
    await InsightsControl.response(request, history: fixture.repository,
                                   sources: InsightsSources(settings: settings, supportsConnections: true),
                                   supportsDestinations: true, supportsReports: true,
                                   scan: { _ in scans.increment(); return TimelineSources.Result(events: reports, message: nil) },
                                   calendar: utc(), now: now)
}

final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@Test func insightsDiskAndChurnSayOffWhenTheirRecordingIsOffAndNothingIsStored() async throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    var settings = CollectionSettings()
    settings.history.recordProcessHistory = false
    settings.activity.recordProcessEvents = false
    let now = Date(timeIntervalSince1970: 100_000)
    let disk = await respond(insights("disk"), fixture, settings: settings, now: now)
    #expect(disk.error == .unavailable)
    #expect(disk.metadata?["message"]?.hasPrefix("Off:") == true)
    let churn = await respond(insights("churn"), fixture, settings: settings, now: now)
    #expect(churn.metadata?["message"]?.hasPrefix("Off:") == true)
    // With the recordings on, an empty range is an empty answer, not an error.
    #expect(await respond(insights("disk"), fixture, now: now).error == nil)
    let destinations = await respond(insights("destinations"), fixture, now: now)
    #expect(destinations.metadata?["message"]?.hasPrefix("Off:") == true, "connection events are off by default")
}

@Test func insightsWindowsAreBoundedAndReportsAreScannedOnlyForCrashes() async throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let now = Date(timeIntervalSince1970: 10_000_000)
    let scans = ScanCounter()
    let tooWide = await respond(insights("disk", since: now.timeIntervalSince1970 - 32 * 86_400), fixture, scans: scans, now: now)
    #expect(tooWide.error == .invalidRequest)
    _ = await respond(insights("summary"), fixture, scans: scans, now: now)
    _ = await respond(insights("disk"), fixture, scans: scans, now: now)
    #expect(scans.value == 0)
    let report = ActivityEvent.make(kind: .diagnosticReport, timestamp: now.addingTimeInterval(-60),
                                    subject: "node-2026-12-17-101530.ips", severity: .notice, details: ["path": "/r/node.ips"])
    let crashes = await respond(insights("crashes"), fixture, scans: scans, reports: [report], now: now)
    #expect(scans.value == 1)
    #expect(crashes.records.map(\.title) == ["node"])
    #expect(crashes.records.first?.fields["crash"] == "1")
    #expect(crashes.records.first?.fields["latestPath"] == "/r/node.ips")
}

@Test func insightsPatternIsSevenRowsMondayFirstWithUnavailableHoursEmpty() async throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    // Thursday 1970-01-01 01:00 UTC.
    try await fixture.repository.save(system: obsSystem(at: 3_600, cpu: 40))
    let now = Date(timeIntervalSince1970: 86_400)
    let response = await respond(insights("pattern", metric: "cpu"), fixture, now: now)
    #expect(response.error == nil)
    #expect(response.records.map(\.id) == ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"])
    let thursday = response.records[3]
    #expect(thursday.fields["h01"] == "40.0")
    #expect(thursday.fields["h02"] == "")
    #expect(thursday.fields["hours"] == "1")
    #expect(thursday.fields["metric"] == "cpu")
    #expect(await respond(insights("pattern", metric: "bogus"), fixture, now: now).error == .invalidRequest)
}

@Test func insightsSummaryIsOneDigestRecord() async throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let now = Date(timeIntervalSince1970: 200_000)
    try await fixture.repository.save(system: obsSystem(at: now.timeIntervalSince1970 - 60, cpu: 70))
    let response = await respond(insights(nil), fixture, now: now)
    #expect(response.records.count == 1)
    #expect(response.records.first?.id == "summary")
    #expect(response.records.first?.fields["peakCPUPercent"] == "70.0")
    #expect(response.records.first?.fields["topCPUProgram"] == "")
}

#if !SMACK_APP_STORE
@Test func insightsCLISendsTheSectionAndPrintsItsColumns() async throws {
    let root = URL(fileURLWithPath: "/tmp/smack-in-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let socket = root.appendingPathComponent("c.sock").path
    let server = try ControlServer(paths: [socket]) { request in
        // Churn plays an app that does not know the section.
        if request.action == "churn" { return ControlResponse(error: .invalidRequest) }
        return ControlResponse(records: [ControlRecord(id: "node", title: request.action ?? "summary",
                                                       fields: ["total": request.since == nil ? "no since" : "since"])])
    }
    defer { server.stop() }
    let executable = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/debug/SmackCLI")
    guard FileManager.default.isExecutableFile(atPath: executable.path) else { return }
    func run(_ arguments: [String]) async -> CommandRunner.Result {
        await CommandRunner.run(executable.path, arguments + ["--socket", socket], timeout: 3, outputLimit: 65_536)
    }
    let crashes = await run(["insights", "crashes", "--since", "7d", "--format", "tsv"])
    #expect(crashes.status == 0)
    #expect(crashes.output.contains("latestPath"))
    #expect(crashes.output.contains("crashes\t"))
    #expect(crashes.output.contains("since"))
    let summary = await run(["insights", "--format", "tsv"])
    #expect(summary.output.contains("peakCPUPercent"))
    let old = await run(["insights", "churn"])
    #expect(old.status == 1)
    #expect(old.error.contains("update Smack"))
    #expect(await run(["insights", "bogus"]).status == 2)
    #expect(await run(["insights", "disk", "--metric", "cpu"]).status == 2)
}
#endif
