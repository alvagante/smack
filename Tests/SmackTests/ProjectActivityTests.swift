import Foundation
import Synchronization
import Testing
@testable import Smack

@Test func projectActivityGroupsStartsAndCommitsByLocalDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }
    let now = date(10, hour: 12)
    func commit(_ id: String, _ when: Date) -> ProjectCommit {
        ProjectCommit(id: id, author: "Ada", date: when, subject: "Commit", references: "")
    }
    func session(_ id: String, _ start: Date?, _ update: Date) -> PastTranscript {
        PastTranscript(source: .file(path: "/project/\(id).jsonl", format: .claude), started: start, updated: update)
    }
    let report = ProjectActivityReport(
        now: now, calendar: calendar,
        commits: [commit("older", date(3)), commit("first", date(4)), commit("dst", date(8, hour: 23)),
                  commit("today", now), commit("future", date(10, hour: 13))],
        commitsLimited: false,
        sessions: [session("crosses-midnight", date(8, hour: 23), date(9, hour: 1)), session("missing-start", nil, now)],
        transcriptsEnabled: true
    )
    #expect(report.days.map { calendar.component(.day, from: $0.date) } == [4, 5, 6, 7, 8, 9, 10])
    #expect(report.days.map { $0.commits?.map(\.id) } == [["first"], [], [], [], ["dst"], [], ["today"]])
    #expect(report.days.map { $0.sessions?.count } == [0, 0, 0, 0, 1, 0, 0])
    #expect(report.sessionsWithoutStart == 1)
    #expect(report.csv(.day).contains("2026-03-08,1,1,available,sampled,all"))
}

@Test func projectActivityReadsOneBoundedCommitLogAndReportsPartialCoverage() async throws {
    let calls = Mutex<[[String]]>([])
    let inspector = ProjectHistoryInspector(run: { _, args in
        calls.withLock { $0.append(args) }
        return .init(status: 0, output: "abcdef1\0Ada\01700000000\0Fix parser\0HEAD -> main\nabcdef2\0partial",
                     error: "", truncated: true)
    })
    let batch = await inspector.recentCommits(root: "/project")
    #expect(calls.withLock { $0 } == [["log", "-100", "--date-order", "--format=%H%x00%an%x00%ct%x00%s%x00%D"]])
    #expect(batch.commits?.map(\.id) == ["abcdef1"])
    #expect(batch.limited)

    let failed = ProjectHistoryInspector(run: { _, _ in .unavailable("Git unavailable") })
    let missing = await failed.recentCommits(root: "/project")
    let report = ProjectActivityReport(now: Date(timeIntervalSince1970: 1_700_000_000),
        commits: missing.commits, commitsLimited: missing.limited, sessions: [], transcriptsEnabled: false)
    #expect(report.commitCoverage == .unavailable)
    #expect(report.sessionCoverage == .off)
    #expect(report.days.allSatisfy { $0.commits == nil && $0.sessions == nil })
    #expect(report.csv(.day).contains(",,,unavailable,off,all"))
}

@Test func projectActivityFiltersOneSnapshotAndExportsPartialCalendarWeeks() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    calendar.firstWeekday = 2
    func day(_ n: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: n, hour: 12))!
    }
    let sessions = [
        PastTranscript(source: .file(path: "/project/claude.jsonl", format: .claude), started: day(1), updated: day(20)),
        PastTranscript(source: .file(path: "/project/claude-new.jsonl", format: .claude), started: day(14), updated: day(14)),
        PastTranscript(source: .file(path: "/project/one.jsonl", format: .codex), started: day(8), updated: day(9)),
        PastTranscript(source: .file(path: "/project/two.jsonl", format: .codex), started: day(15), updated: day(15)),
        PastTranscript(source: .file(path: "/project/old.jsonl", format: .codex), started: day(4), updated: day(20))
    ]
    let commit = ProjectCommit(id: "abcdef1", author: "Ada", date: day(16), subject: "Commit", references: "")
    let report = ProjectActivityReport(now: day(20), calendar: calendar, range: .twoWeeks, agentID: "codex",
        commits: [commit], commitsLimited: true, sessions: sessions, transcriptsEnabled: true)
    let weeks = report.buckets(.week)
    #expect(weeks.map(\.start) == [7, 9, 16].map { calendar.startOfDay(for: day($0)) })
    #expect(weeks.map(\.sessionCount) == [1, 1, 0])
    #expect(weeks.map(\.commitCount) == [0, 0, 1])
    #expect(report.agents.map(\.id) == ["claude", "codex"])
    #expect(report.agents.map(\.count) == [1, 2])
    #expect(report.csv(.week).contains("2026-03-07,2026-03-08,0,1,limited,sampled,codex"))
}

@Test @MainActor func projectActivityUsesOnlyCachedProjectDocumentsAndOrdersEvidenceByTime() async throws {
    let calls = Mutex(0)
    let day = Date(timeIntervalSince1970: 1_700_000_000)
    let model = DocumentsModel(collector: DocumentsCollector(run: { _, _, _, _ in
        calls.withLock { $0 += 1 }
        return .init(status: 0, output: "/work/project/doc.md\0/work/project-other/sibling.md\0", error: "")
    }, metadata: { path in
        DocumentRecord(path: path, kind: "Text", modified: day.addingTimeInterval(60),
                       lastUsed: day.addingTimeInterval(600))
    }))
    #expect(model.cachedEntries(forProject: "/work/project") == nil)
    await model.refresh(scope: "/work", days: 30)
    let documents = try #require(model.cachedEntries(forProject: "/work/project"))
    #expect(documents.map(\.path) == ["/work/project/doc.md"])
    #expect(model.cachedEntries(forProject: "/outside/project") == nil)
    let report = ProjectActivityReport(now: day.addingTimeInterval(180), commits: nil, commitsLimited: false,
        sessions: [PastTranscript(source: .file(path: "/session.jsonl", format: .codex), started: day, updated: day)],
        transcriptsEnabled: true, documents: documents)
    let bucket = try #require(report.buckets(.day).last)
    #expect(bucket.events.map(\.date) == [day.addingTimeInterval(60), day])
    #expect(bucket.documentCount == 1)
    #expect(report.csv(.day).contains(",,1,unavailable,sampled,all,1,sampled"))
    #expect(!report.csv(.day).contains("doc.md"))
    #expect(calls.withLock { $0 } == 1)
}

@Test func projectActivityPatternsUseLocalHoursAndRespectTheSessionFilter() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
    calendar.firstWeekday = 2
    let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 9, minute: 30)))
    let session = PastTranscript(source: .file(path: "/project/session.jsonl", format: .codex),
                                 started: monday, updated: monday)
    let commit = ProjectCommit(id: "abcdef1", author: "Ada", date: monday, subject: "Commit", references: "")
    let report = ProjectActivityReport(now: monday, calendar: calendar, agentID: "claude", commits: [commit],
                                      commitsLimited: false, sessions: [session], transcriptsEnabled: true)
    #expect(report.frequency(.hour).map(\.commits).enumerated().filter { $0.element == 1 }.map(\.offset) == [9])
    let weekdays = report.frequency(.weekday)
    #expect(weekdays.map(\.commits) == [1, 0, 0, 0, 0, 0, 0])
    #expect(weekdays.allSatisfy { $0.sessions == 0 && $0.documents == nil })
}

@Test func projectActivitySessionCoverageUnionsSpansAcrossDays() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    func date(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }
    let now = date(9, 12)
    let sessions = [
        PastTranscript(source: .file(path: "/project/claude-1.jsonl", format: .claude), started: date(1), updated: date(4, 10)),
        PastTranscript(source: .file(path: "/project/claude-2.jsonl", format: .claude), started: date(4, 18), updated: date(5, 2)),
        PastTranscript(source: .file(path: "/project/codex.jsonl", format: .codex), started: date(4, 14), updated: date(4, 20)),
        PastTranscript(source: .file(path: "/project/unstarted.jsonl", format: .claude), started: nil, updated: date(9, 10))
    ]
    let report = ProjectActivityReport(now: now, calendar: calendar, range: .week,
                                       commits: nil, commitsLimited: false, sessions: sessions, transcriptsEnabled: true)
    // C: day3 00:00-day4 10:00 (34h). A: day4 18:00-day5 02:00 (8h). B: day4 14:00-20:00 (6h), unioned with A.
    #expect(report.agentSessionCoverage == 46 * 3600.0)
    let day3 = try #require(report.days.first { calendar.component(.day, from: $0.date) == 3 })
    let day4 = try #require(report.days.first { calendar.component(.day, from: $0.date) == 4 })
    let day5 = try #require(report.days.first { calendar.component(.day, from: $0.date) == 5 })
    let day9 = try #require(report.days.first { calendar.component(.day, from: $0.date) == 9 })
    #expect(day3.sessionCoverage == 24 * 3600.0)
    #expect(day4.sessionCoverage == 20 * 3600.0)
    #expect(day5.sessionCoverage == 2 * 3600.0)
    #expect(day9.sessionCoverage == 0.0)
    #expect(report.sessionsWithoutStart == 1)
    // Agent filter narrows coverage to Codex's span only.
    let codex = ProjectActivityReport(now: now, calendar: calendar, range: .week, agentID: "codex",
                                     commits: nil, commitsLimited: false, sessions: sessions, transcriptsEnabled: true)
    #expect(codex.agentSessionCoverage == 6 * 3600.0)
    // Unavailable sources report no coverage.
    let off = ProjectActivityReport(now: now, calendar: calendar, range: .week,
                                    commits: nil, commitsLimited: false, sessions: nil, transcriptsEnabled: false)
    #expect(off.agentSessionCoverage == nil)
    #expect(off.days.allSatisfy { $0.sessionCoverage == nil })
}

@Test func projectActivityCsvExportsAgentSessionCoverageSeconds() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }
    let now = date(9, 12)
    let session = PastTranscript(source: .file(path: "/project/s.jsonl", format: .codex),
                                 started: date(4, 9), updated: date(4, 12))
    let report = ProjectActivityReport(now: now, calendar: calendar, range: .week, agentID: "codex",
                                       commits: [], commitsLimited: false, sessions: [session], transcriptsEnabled: true)
    let rows = report.csv(.day).split(separator: "\n").map(String.init)
    #expect(rows.first == "date,commits,saved_session_starts,commit_coverage,saved_session_coverage,agent_filter,documents_modified,document_coverage,agent_session_coverage_seconds")
    let row = try #require(rows.first { $0.hasPrefix("2026-03-04") })
    #expect(row.hasSuffix(",10800"))
    #expect(rows.first { $0.hasPrefix("2026-03-05") }?.hasSuffix(",0") == true)
}

@Test func projectActivityExportsMarkdown() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }
    let now = date(9, 12)
    let commit = ProjectCommit(id: "abcdef1", author: "Ada", date: date(8, 6), subject: "Commit", references: "")
    let session = PastTranscript(source: .file(path: "/project/s.jsonl", format: .codex), started: date(4, 9), updated: date(4, 11))
    let report = ProjectActivityReport(now: now, calendar: calendar, range: .week, agentID: "codex",
                                       commits: [commit], commitsLimited: false, sessions: [session], transcriptsEnabled: true)
    let md = report.markdown(.week, title: "Project activity: smack")
    #expect(md.contains("# Project activity: smack"))
    #expect(md.contains("Agent filter: Codex"))
    #expect(md.contains("Last 7 days · weekly · "))
    #expect(md.contains("## Coverage"))
    #expect(md.contains("Commits: 1 (available)"))
    #expect(md.contains("Saved sessions: 1 starts (sampled)"))
    #expect(md.contains("Agent session coverage: 2h"))
    #expect(md.contains("Files modified: unavailable"))
    #expect(md.contains("| Period |"))
    #expect(md.contains("overlaps counted once"))
    #expect(!md.contains("s.jsonl"))
    // Blank cells for unavailable sources, not zeroes.
    let unavailable = ProjectActivityReport(now: now, calendar: calendar, range: .week,
                                            commits: nil, commitsLimited: false, sessions: nil, transcriptsEnabled: false)
    let plain = unavailable.markdown(.day, title: "Project activity: smack")
    #expect(plain.contains("- Commits: unavailable"))
    #expect(plain.contains("- Saved sessions: off"))
    #expect(plain.contains("Agent session coverage: off"))
}

@Test func projectActivityCoverageTextFormatsHoursAndMinutes() {
    #expect(ProjectActivityReport.coverageText(0) == "0m")
    #expect(ProjectActivityReport.coverageText(5 * 60 + 30) == "5m")
    #expect(ProjectActivityReport.coverageText(3600) == "1h")
    #expect(ProjectActivityReport.coverageText(5 * 3600 + 30 * 60) == "5h 30m")
}
