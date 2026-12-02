import Foundation

struct ProjectActivityReport {
    enum Range: Int, CaseIterable {
        case week = 7, twoWeeks = 14, month = 30
    }

    enum Grouping: String, CaseIterable {
        case day = "Daily", week = "Weekly"
    }

    enum Pattern: String, CaseIterable {
        case hour = "Hour of day", weekday = "Weekday"
    }

    struct FrequencyBin: Identifiable {
        let id: Int
        let label: String
        let commits: Int?
        let sessions: Int?
        let documents: Int?
    }

    enum Coverage: String {
        case available, limited, sampled, unavailable, off
    }

    struct Day: Identifiable {
        let date: Date
        let commits: [ProjectCommit]?
        let sessions: [PastTranscript]?
        let documents: [DocumentRecord]?
        /// Union of Saved Session spans intersected with the day, or nil when sessions are unavailable or off.
        let sessionCoverage: TimeInterval?
        var id: Date { date }
    }

    struct Event: Identifiable {
        enum Record {
            case commit(ProjectCommit), session(PastTranscript), document(DocumentRecord)
        }

        let date: Date
        let record: Record

        var id: String {
            switch record {
            case .commit(let commit): "commit:" + commit.id
            case .session(let session): "session:" + session.id
            case .document(let document): "document:" + document.id
            }
        }
    }

    struct Bucket: Identifiable {
        let days: [Day]
        var start: Date { days[0].date }
        var end: Date { days[days.count - 1].date }
        var id: Date { start }
        var commitCount: Int? { days[0].commits.map { _ in days.reduce(0) { $0 + ($1.commits?.count ?? 0) } } }
        var sessionCount: Int? { days[0].sessions.map { _ in days.reduce(0) { $0 + ($1.sessions?.count ?? 0) } } }
        var documentCount: Int? { days[0].documents.map { _ in days.reduce(0) { $0 + ($1.documents?.count ?? 0) } } }
        var sessionCoverage: TimeInterval? {
            days[0].sessionCoverage.map { _ in days.reduce(0) { $0 + ($1.sessionCoverage ?? 0) } }
        }

        var events: [Event] {
            let events = days.flatMap { day -> [Event] in
                let commits = (day.commits ?? []).map { Event(date: $0.date, record: .commit($0)) }
                let sessions = (day.sessions ?? []).compactMap { session -> Event? in
                    guard let date = session.started else { return nil }
                    return Event(date: date, record: .session(session))
                }
                let documents = (day.documents ?? []).compactMap { document -> Event? in
                    guard let date = document.modified else { return nil }
                    return Event(date: date, record: .document(document))
                }
                return commits + sessions + documents
            }
            return events.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        }
    }

    struct AgentCount: Identifiable {
        let id: String
        let count: Int
    }

    let days: [Day]
    let commitCoverage: Coverage
    let sessionCoverage: Coverage
    let documentCoverage: Coverage
    /// Wall-clock union of Saved Session spans intersected with the range: overlaps counted once.
    /// Nil when sessions are unavailable or off.
    let agentSessionCoverage: TimeInterval?
    let sessionsWithoutStart: Int
    let agents: [AgentCount]
    let agentID: String?
    let range: Range
    let now: Date
    private let calendar: Calendar

    /// Short, honest rendering for coverage values, e.g. "1h 5m" or "0m".
    private static func mergedSpans(_ sessions: [PastTranscript], agentID: String?, first: Date, now: Date) -> [(start: Date, end: Date)] {
        var merged = [(start: Date, end: Date)]()
        let spans = sessions
            .filter { agentID == nil || $0.agentID == agentID }
            .compactMap { session -> (start: Date, end: Date)? in
                guard let start = session.started else { return nil }
                let s = max(start, first)
                let e = min(session.updated, now)
                guard e > s else { return nil }
                return (s, e)
            }
            .sorted { $0.start < $1.start }
        for (start, end) in spans {
            if let last = merged.last, start <= last.end {
                if end > last.end { merged[merged.count - 1] = (last.start, end) }
            } else {
                merged.append((start, end))
            }
        }
        return merged
    }

    static func coverageText(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "0m" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
    }

    init(now: Date, calendar: Calendar = .current, range: Range = .week, agentID: String? = nil,
         commits: [ProjectCommit]?, commitsLimited: Bool,
         sessions: [PastTranscript]?, transcriptsEnabled: Bool, documents: [DocumentRecord]? = nil) {
        self.calendar = calendar
        self.agentID = agentID
        self.range = range
        self.now = now
        let today = calendar.startOfDay(for: now)
        let dates = (1 - range.rawValue...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { calendar.startOfDay(for: $0) }
        let first = dates.first ?? today
        commitCoverage = commits == nil ? .unavailable : commitsLimited ? .limited : .available
        let sessions = transcriptsEnabled ? sessions : nil
        sessionCoverage = transcriptsEnabled ? (sessions == nil ? .unavailable : .sampled) : .off
        documentCoverage = documents == nil ? .unavailable : .sampled
        sessionsWithoutStart = sessions?.count(where: { $0.started == nil }) ?? 0
        let commitsByDay = commits.map {
            Dictionary(grouping: $0.filter { $0.date >= first && $0.date <= now }.sorted { $0.date > $1.date }) {
                calendar.startOfDay(for: $0.date)
            }
        }
        let starts = sessions?.compactMap { session -> (Date, PastTranscript)? in
            guard let start = session.started, start >= first, start <= now else { return nil }
            return (start, session)
        }
        agents = Dictionary(grouping: starts ?? [], by: { $0.1.agentID })
            .map { AgentCount(id: $0.key, count: $0.value.count) }.sorted { $0.id < $1.id }
        let sessionsByDay = starts.map {
            let filtered = $0.filter { agentID == nil || $0.1.agentID == agentID }.sorted { $0.0 > $1.0 }
            return Dictionary(grouping: filtered, by: { calendar.startOfDay(for: $0.0) }).mapValues { $0.map(\.1) }
        }
        let documentsByDay = documents.map {
            let modified = $0.compactMap { document -> (Date, DocumentRecord)? in
                guard let date = document.modified, date >= first, date <= now else { return nil }
                return (date, document)
            }
            return Dictionary(grouping: modified, by: { calendar.startOfDay(for: $0.0) }).mapValues { $0.map(\.1) }
        }
        // Wall-clock coverage: spans intersected with the range, overlaps unioned, split at day boundaries.
        let merged = sessions.map {
            Self.mergedSpans($0, agentID: agentID, first: first, now: now)
        } ?? []
        var coverageByDay: [Date: TimeInterval] = [:]
        for (start, end) in merged {
            var day = calendar.startOfDay(for: start)
            let lastDay = calendar.startOfDay(for: end)
            while day <= lastDay {
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                let pieceStart = max(start, day)
                let pieceEnd = min(end, next)
                if pieceEnd > pieceStart { coverageByDay[day, default: 0] += pieceEnd.timeIntervalSince(pieceStart) }
                day = next
            }
        }
        let agentSessionCoverage = sessions == nil ? nil : merged.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        days = dates.map { day in
            return Day(date: day, commits: commitsByDay.map { $0[day, default: []] },
                       sessions: sessionsByDay.map { $0[day, default: []] },
                       documents: documentsByDay.map { $0[day, default: []] },
                       sessionCoverage: sessions == nil ? nil : coverageByDay[day] ?? 0)
        }
        self.agentSessionCoverage = agentSessionCoverage
    }

    func buckets(_ grouping: Grouping) -> [Bucket] {
        if grouping == .day { return days.map { Bucket(days: [$0]) } }
        return Dictionary(grouping: days) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
            .values.map { Bucket(days: $0) }.sorted { $0.start < $1.start }
    }

    func frequency(_ pattern: Pattern) -> [FrequencyBin] {
        let component: Calendar.Component = pattern == .hour ? .hour : .weekday
        let keys = pattern == .hour ? Array(0..<24) : (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        let byValue = Dictionary(grouping: Bucket(days: days).events) { calendar.component(component, from: $0.date) }
        return keys.enumerated().map { index, key in
            let events = byValue[key, default: []]
            let label = pattern == .hour ? String(format: "%02d:00", key) : calendar.shortWeekdaySymbols[key - 1]
            let commits = commitCoverage == .unavailable ? nil : events.count { if case .commit = $0.record { true } else { false } }
            let sessions = sessionCoverage == .sampled ? events.count { if case .session = $0.record { true } else { false } } : nil
            let documents = documentCoverage == .sampled ? events.count { if case .document = $0.record { true } else { false } } : nil
            return FrequencyBin(id: index, label: label, commits: commits, sessions: sessions, documents: documents)
        }
    }

    /// CSV export of the selected range, grouping and agent filter. Blank cells mean the source was unavailable or off.
    func csv(_ grouping: Grouping) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        let rows = buckets(grouping).map { bucket in
            let start = format.string(from: bucket.start)
            let dates = grouping == .day ? start : start + "," + format.string(from: bucket.end)
            let commits = bucket.commitCount.map(String.init) ?? ""
            let sessions = bucket.sessionCount.map(String.init) ?? ""
            let documents = bucket.documentCount.map(String.init) ?? ""
            let coverage = bucket.sessionCoverage.map { String(Int($0.rounded())) } ?? ""
            return "\(dates),\(commits),\(sessions),\(commitCoverage.rawValue),\(sessionCoverage.rawValue),\(agentID ?? "all"),\(documents),\(documentCoverage.rawValue),\(coverage)"
        }
        let dates = grouping == .day ? "date" : "period_start,period_end"
        let header = dates + ",commits,saved_session_starts,commit_coverage,saved_session_coverage,agent_filter,documents_modified,document_coverage,agent_session_coverage_seconds"
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    /// Markdown export of the selected range, grouping and agent filter, with the same blank-cell convention.
    func markdown(_ grouping: Grouping, title: String) -> String {
        let dateFormat = DateFormatter()
        dateFormat.locale = Locale(identifier: "en_US_POSIX")
        dateFormat.calendar = Calendar(identifier: .gregorian)
        dateFormat.timeZone = calendar.timeZone
        dateFormat.dateFormat = "yyyy-MM-dd"
        let generatedFormat = DateFormatter()
        generatedFormat.locale = Locale(identifier: "en_US_POSIX")
        generatedFormat.calendar = Calendar(identifier: .gregorian)
        generatedFormat.timeZone = calendar.timeZone
        generatedFormat.dateFormat = "yyyy-MM-dd HH:mm"
        let agentName = agentID.flatMap { id in AgentDefinition.catalog.first { $0.id == id }?.name ?? id } ?? "All agents"
        let buckets = buckets(grouping)
        let rows = buckets.map { bucket in
            let period = grouping == .day ? dateFormat.string(from: bucket.start)
                : "\(dateFormat.string(from: bucket.start)) to \(dateFormat.string(from: bucket.end))"
            let commits = bucket.commitCount.map(String.init) ?? "—"
            let starts = bucket.sessionCount.map(String.init) ?? "—"
            let coverage = bucket.sessionCoverage.map(Self.coverageText) ?? "—"
            let files = bucket.documentCount.map(String.init) ?? "—"
            return "| \(period) | \(commits) | \(starts) | \(coverage) | \(files) |"
        }
        let total = buckets.reduce(0) { $0 + ($1.commitCount ?? 0) }
        let startCount = buckets.reduce(0) { $0 + ($1.sessionCount ?? 0) }
        let fileCount = buckets.reduce(0) { $0 + ($1.documentCount ?? 0) }
        var lines = [
            "# \(title)",
            "",
            "Last \(days.count) days · \(grouping.rawValue.lowercased()) · Agent filter: \(agentName) · Generated \(generatedFormat.string(from: now))",
            "",
            grouping == .day ? "| Date | Commits | Session starts | Session coverage | Files |"
                             : "| Period | Commits | Session starts | Session coverage | Files |",
            "| --- | ---: | ---: | ---: | ---: |"
        ] + rows
        lines += [
            "",
            "## Coverage",
            "- Commits: \(commitCoverage == .unavailable ? "unavailable" : "\(total) (\(commitCoverage.rawValue))")",
            "- Saved sessions: \(sessionCoverage == .sampled ? "\(startCount) starts (sampled)" : sessionCoverage.rawValue)",
            "- Agent session coverage: \(agentSessionCoverage.map(Self.coverageText) ?? (sessionCoverage == .off ? "off" : "unavailable")) — the union of spans intersected with the selected range, overlaps counted once.",
            "- Files modified: \(documentCoverage == .sampled ? "\(fileCount) (sampled)" : "unavailable")"
        ]
        if commitCoverage == .limited {
            lines.append("  Commits cover up to the latest \(ProjectRecentCommits.limit) reachable from HEAD. Counts may be partial.")
        }
        if sessionsWithoutStart > 0 {
            lines.append("  Sessions omitted because their start is unavailable: \(sessionsWithoutStart).")
        }
        lines += [
            "",
            "Commits are reachable from the current HEAD, by commit date. Saved Sessions are sampled from up to \(ProjectTranscriptHistory.limit) saved sessions; spans end at the last recorded update, and Codex coverage is limited to recent uncompressed transcripts. Files use the last modification timestamp in the cached Documents sample.",
            ""
        ]
        return lines.joined(separator: "\n")
    }
}
