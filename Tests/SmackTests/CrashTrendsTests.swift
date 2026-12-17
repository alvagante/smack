import Foundation
import Testing
@testable import Smack

@Test func crashTrendsClassifyReportsByFileNameOnly() {
    let cases: [(String, String, CrashTrends.Kind)] = [
        ("Safari-2026-12-17-101530.ips", "Safari", .crash),
        ("node-2026-12-17-101530.000.ips", "node", .crash),
        ("Google Chrome Helper (Renderer)-2026-12-17-101530.ips", "Google Chrome Helper (Renderer)", .crash),
        ("Legacy_2026-12-17-101530_host.crash", "Legacy", .crash),
        ("ExcUserFault_textunderstandingd-2026-12-17-101530.ips", "textunderstandingd", .fault),
        ("JetsamEvent-2026-12-17-101530.ips", "JetsamEvent", .jetsam),
        ("panic-full-2026-12-17-101530.0002.panic", "Kernel", .panic),
        ("panic-full-2026-12-17-101530.ips", "Kernel", .panic),
        ("Autoupdate_2026-12-17-101530_black.diag", "Autoupdate", .resource),
        ("spotlightknowledged_2026-12-17-101530_black.cpu_resource.diag", "spotlightknowledged", .resource),
        ("Finder_2026-12-17-101530_black.hang", "Finder", .hang),
        ("Mail_2026-12-17-101530_black.spin", "Mail", .hang),
        ("NoDate.ips", "NoDate", .crash),
    ]
    for (name, program, kind) in cases {
        let parsed = CrashTrends.classify(fileName: name)
        #expect(parsed?.program == program, "\(name)")
        #expect(parsed?.kind == kind, "\(name)")
    }
    #expect(CrashTrends.classify(fileName: "Retired") == nil)
    #expect(CrashTrends.classify(fileName: "readme.txt") == nil)
}

private func report(_ name: String, at time: Double) -> ActivityEvent {
    .make(kind: .diagnosticReport, timestamp: Date(timeIntervalSince1970: time), subject: name, severity: .notice,
          details: ["path": "/r/\(name)"], dedupe: name)
}

@Test func crashTrendsGroupPerProgramIntoLocalBucketsAndKeepTheLatestReport() {
    // UTC+1, daily buckets: local day 10 starts at 23:00 UTC of day 9.
    let offset: TimeInterval = 3_600
    let start = Date(timeIntervalSince1970: 86_400 * 10 - offset)
    let window = DateInterval(start: start, duration: 2 * 86_400 - 1)
    let day10 = start.timeIntervalSince1970 + 100, day11 = day10 + 86_400
    let events = [
        report("node-2026-12-10-000001.ips", at: day10),
        report("node-2026-12-11-000001.ips", at: day11),
        report("node-2026-12-11-000002.ips", at: day11 + 10),
        report("node_2026-12-11-000003_black.diag", at: day11 + 5),
        report("Safari-2026-12-10-000001.ips", at: day10),
        report("Retired", at: day10),
    ]
    let trends = CrashTrends.make(events: events, window: window, bucket: 86_400, utcOffset: offset, message: "partial")
    #expect(trends.total == 5)
    #expect(trends.programCount == 2)
    #expect(trends.bucketStarts == [start, start.addingTimeInterval(86_400)])
    #expect(trends.rows.map(\.name) == ["node", "Safari"])
    let node = trends.rows[0]
    #expect(node.total == 4)
    #expect(node.buckets == [1, 3])
    #expect(node.kinds == [.crash: 3, .resource: 1])
    #expect(node.latest == Date(timeIntervalSince1970: day11 + 10))
    #expect(node.latestPath == "/r/node-2026-12-11-000002.ips")
    #expect(trends.kindTotals == [.crash: 4, .resource: 1])
    #expect(trends.message == "partial")
    #expect(CrashTrends.make(events: events, window: window, bucket: 86_400, utcOffset: offset, message: nil, limit: 1).rows.count == 1)
}

@Test func diagnosticReportScanIncludesKernelPanics() {
    let files = MemoryLogFiles()
    files.folder("/reports")
    files.set("/reports/panic-full-2026-12-17-101530.0002.panic", Data(), modified: Date(timeIntervalSince1970: 1_000))
    let result = TimelineSources.reports(in: DateInterval(start: Date(timeIntervalSince1970: 500), duration: 1_000),
                                         folders: [URL(fileURLWithPath: "/reports")], files: files)
    #expect(result.events.map(\.subject) == ["panic-full-2026-12-17-101530.0002.panic"])
}
