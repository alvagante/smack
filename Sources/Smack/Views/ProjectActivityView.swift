import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

private let documentActivityTint = Color.teal

struct ProjectActivityView: View {
    let root: String
    @ObservedObject var saved: ProjectTranscriptHistory
    @ObservedObject var documents: DocumentsModel
    @ObservedObject var visibility: PanelVisibility
    let transcriptsEnabled: Bool
    let maxAge: TimeInterval
    let openCommit: (String) -> Void
    let openSession: (String) -> Void
    let openDocument: (String) -> Void
    var inspector = ProjectHistoryInspector()

    @State private var snapshot: Snapshot?
    @State private var revision = 0
    @State private var exportError: String?
    @State private var range = ProjectActivityReport.Range.week
    @State private var grouping = ProjectActivityReport.Grouping.day
    @State private var agentID: String?

    private struct Snapshot {
        let date: Date
        let commits: ProjectRecentCommits
        let revision: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MonitorStyle.spacing) { reportContents }
            .task(id: "\(visibility.visible)-\(transcriptsEnabled)-\(revision)") { await load() }
            .alert("CSV export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
    }

    @ViewBuilder private var reportContents: some View {
        let ready = snapshot.flatMap { $0.revision == revision ? $0 : nil }
        let report = ready.map {
            ProjectActivityReport(now: $0.date, range: range, agentID: transcriptsEnabled ? agentID : nil,
                                  commits: $0.commits.commits, commitsLimited: $0.commits.limited,
                                  sessions: saved.results[root]?.items, transcriptsEnabled: transcriptsEnabled,
                                  documents: documents.cachedEntries(forProject: root))
        }
        DetailContentTitle(title: "Activity", systemImage: ProjectSection.activity.systemImage, color: AppRoute.projects.tint,
                           caption: "Project history in local time.") {
            Menu {
                Button("Export CSV…") {
                    if let report { export(report.csv(grouping), name: "activity.csv", contentType: .commaSeparatedText) }
                }
                Button("Export Markdown…") {
                    if let report { export(report.markdown(grouping, title: "Project activity: \(projectName)"), name: "activity.md", contentType: .text) }
                }
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }.menuStyle(.borderlessButton).buttonStyle(.bordered).fixedSize()
                .disabled(report == nil || (transcriptsEnabled && saved.loading == root))
            RefreshButton(hint: "Refresh commits and saved sessions") { revision += 1 }
                .disabled(ready == nil || (transcriptsEnabled && saved.loading != nil))
        }
        if let report {
            ProjectActivityFilters(report: report, range: $range, grouping: $grouping, agentID: $agentID)
            ProjectActivityReportContent(report: report, grouping: grouping, gitMessage: ready?.commits.message,
                                         openCommit: openCommit, openSession: openSession, openDocument: openDocument)
        } else {
            ProgressView("Reading project activity…").controlSize(.small)
        }
    }

    private var projectName: String { URL(fileURLWithPath: root).lastPathComponent }

    private func export(_ text: String, name: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = projectName + "-" + name
        panel.allowedContentTypes = [contentType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func load() async {
        guard visibility.visible else { return }
        let revision = revision
        let now = Date()
        let current = snapshot
        let force = current?.revision != revision && revision != 0
        let sameDay = current.map { Calendar.current.isDate($0.date, inSameDayAs: now) } ?? false
        if current == nil || force || !sameDay {
            async let commits = inspector.recentCommits(root: root)
            if transcriptsEnabled { await saved.load(root: root, maxAge: maxAge, force: force) }
            let batch = await commits
            guard !Task.isCancelled else { return }
            snapshot = Snapshot(date: now, commits: batch, revision: revision)
        } else if transcriptsEnabled {
            await saved.load(root: root, maxAge: maxAge)
        }
    }
}

struct ProjectActivityFilters: View {
    let report: ProjectActivityReport
    @Binding var range: ProjectActivityReport.Range
    @Binding var grouping: ProjectActivityReport.Grouping
    @Binding var agentID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { periodFilters; agentFilter }
                VStack(alignment: .leading, spacing: 8) { periodFilters; agentFilter }
            }
            if !report.agents.isEmpty {
                Text(report.agents.map { "\(agentName($0.id)) \($0.count.formatted())" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Session starts by agent: " + report.agents.map {
                        "\(agentName($0.id)), \($0.count.formatted())"
                    }.joined(separator: "; "))
            }
        }.controlSize(.small)
    }

    private var periodFilters: some View {
        HStack(spacing: 8) {
            Picker("Date range", selection: $range) {
                ForEach(ProjectActivityReport.Range.allCases, id: \.self) {
                    Text("Last \($0.rawValue) days").tag($0)
                }
            }.labelsHidden().fixedSize()
            Picker("Group by", selection: $grouping) {
                ForEach(ProjectActivityReport.Grouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    @ViewBuilder private var agentFilter: some View {
        if report.sessionCoverage == .sampled && (!report.agents.isEmpty || agentID != nil) {
            Picker("Filter saved sessions by agent", selection: $agentID) {
                Text("All agents").tag(nil as String?)
                ForEach(report.agents) { agent in
                    Text(agentName(agent.id)).tag(Optional(agent.id))
                }
                if let agentID, !report.agents.contains(where: { $0.id == agentID }) {
                    Text(agentName(agentID)).tag(Optional(agentID))
                }
            }.labelsHidden().fixedSize()
        }
    }

    private func agentName(_ id: String) -> String {
        AgentDefinition.catalog.first { $0.id == id }?.name ?? id
    }
}

struct ProjectActivityReportContent: View {
    let report: ProjectActivityReport
    var grouping = ProjectActivityReport.Grouping.day
    let gitMessage: String?
    let openCommit: (String) -> Void
    let openSession: (String) -> Void
    var openDocument: (String) -> Void = { _ in }
    @State private var selection: Date?

    var body: some View {
        let buckets = report.buckets(grouping)
        let selected = selection.flatMap { date in buckets.first { ($0.start...$0.end).contains(date) } }
            ?? buckets.last { ($0.commitCount ?? 0) + ($0.sessionCount ?? 0) + ($0.documentCount ?? 0) > 0 }
            ?? buckets.last
        let commitPeak = max(1, buckets.compactMap(\.commitCount).max() ?? 0)
        let sessionPeak = max(1, buckets.compactMap(\.sessionCount).max() ?? 0)
        let documentPeak = max(1, buckets.compactMap(\.documentCount).max() ?? 0)
        let scrolls = grouping == .day && buckets.count > ProjectActivityReport.Range.week.rawValue
        let rows = LazyVStack(spacing: 2) {
            HStack(spacing: 8) {
                Text(grouping == .day ? "Day" : "Week").frame(maxWidth: .infinity, alignment: .leading)
                Text("Commits").frame(width: 64, alignment: .trailing)
                Text("Session starts").frame(width: 85, alignment: .trailing)
                if report.documentCoverage == .sampled {
                    Text("Files").frame(width: 52, alignment: .trailing).help("Recently modified documents")
                }
            }
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(scrolls ? Array(buckets.reversed()) : buckets) { bucket in
                let isSelected = selected?.id == bucket.id
                Button { selection = bucket.id } label: {
                    HStack(spacing: 8) {
                        Text(periodLabel(bucket))
                            .font(.callout.weight(isSelected ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        count(bucket.commitCount, peak: commitPeak, tint: AppRoute.projects.tint, label: "Commits")
                            .frame(width: 64)
                        VStack(alignment: .trailing, spacing: 2) {
                            count(bucket.sessionCount, peak: sessionPeak, tint: AppRoute.agents.tint, label: "Saved session starts",
                                  missing: report.sessionCoverage == .off ? "Off" : "Unavailable")
                                .frame(width: 85)
                            if let coverage = bucket.sessionCoverage, coverage > 0 {
                                Text(ProjectActivityReport.coverageText(coverage))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    .accessibilityLabel("Agent session coverage")
                                    .accessibilityValue(ProjectActivityReport.coverageText(coverage))
                            }
                        }.frame(width: 85)
                        if report.documentCoverage == .sampled {
                            count(bucket.documentCount, peak: documentPeak, tint: documentActivityTint, label: "Modified documents")
                                .frame(width: 52)
                        }
                    }.contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(DetailNavigationStyle(selected: isSelected))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        GroupBox {
            if scrolls {
                ScrollView { rows }.frame(height: 250)
            } else {
                rows
            }
        }
        DisclosureGroup("Activity patterns") {
            ProjectActivityPatternsView(report: report).padding(.top, 8)
        }
        if let selected { evidence(selected) }
        coverage
    }

    private func periodLabel(_ bucket: ProjectActivityReport.Bucket) -> String {
        if bucket.start == bucket.end {
            return bucket.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        let style = Date.FormatStyle().month(.abbreviated).day()
        return "\(bucket.start.formatted(style)) to \(bucket.end.formatted(style))"
    }

    private func count(_ value: Int?, peak: Int, tint: Color, label: String, missing: String = "Unavailable") -> some View {
        HStack(spacing: 6) {
            if let value {
                ProgressView(value: Double(value), total: Double(peak))
                    .tint(value == 0 ? .clear : tint).controlSize(.mini).accessibilityHidden(true)
                Text(value.formatted()).font(.callout.monospacedDigit())
            } else {
                Text(missing).font(.caption2).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .foregroundStyle(value == nil || value == 0 ? .secondary : .primary)
        .accessibilityLabel(label)
        .accessibilityValue(value?.formatted() ?? missing)
    }

    private var coverage: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch report.commitCoverage {
            case .unavailable:
                Label("Git unavailable", systemImage: "exclamationmark.triangle")
                if let gitMessage { Text(gitMessage).textSelection(.enabled) }
            case .limited:
                Text("Commits cover up to the latest \(ProjectRecentCommits.limit) reachable from HEAD. Counts may be partial.")
            default:
                Text("Commits reachable from the current HEAD, by commit date.")
            }
            switch report.sessionCoverage {
            case .off:
                Text("Saved sessions: Off. Enable Read session transcripts in Settings › AI Agents.")
            case .unavailable:
                Text("Saved sessions are unavailable. Refresh to try again.")
            default:
                Text("Session starts are sampled from up to \(ProjectTranscriptHistory.limit) saved Claude Code, Codex and OpenCode sessions. Spans end at the last recorded update. Codex coverage is limited to recent uncompressed transcripts.")
                if report.sessionsWithoutStart > 0 {
                    Text("Sessions omitted because their start is unavailable: \(report.sessionsWithoutStart).")
                }
                if let total = report.agentSessionCoverage {
                    Text("Agent session coverage: \(ProjectActivityReport.coverageText(total)) — the union of spans intersected with the selected range; overlaps counted once.")
                }
            }
            if report.documentCoverage == .sampled {
                Text("Files use the last modification timestamp in the cached Documents sample. Counts may be partial.")
            } else {
                Text("Document context is unavailable. Open Documents and browse recent files in this project or an enclosing folder.")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func evidence(_ bucket: ProjectActivityReport.Bucket) -> some View {
        let events = bucket.events
        return LazyVStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(grouping == .day ? bucket.start.formatted(date: .complete, time: .omitted) : periodLabel(bucket))
                    .font(.headline)
                if let coverage = bucket.sessionCoverage {
                    Text("Agent session coverage: " + ProjectActivityReport.coverageText(coverage))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(events) { event in
                let time = event.date.formatted(date: bucket.start == bucket.end ? .omitted : .abbreviated, time: .shortened)
                switch event.record {
                case .commit(let commit):
                    evidenceLink(commit.subject, detail: "\(time) · Commit \(commit.id.prefix(8)) · \(commit.author)",
                                 icon: "point.topleft.down.to.point.bottomright.curvepath") {
                        openCommit(commit.id)
                    }
                case .session(let session):
                    let span = session.duration.map { " · Span \(Formatting.duration($0))" } ?? ""
                    evidenceLink(session.title ?? "Untitled session", detail: "\(time) · \(session.agentName)\(span)", icon: "sparkles") {
                        openSession(session.id)
                    }
                case .document(let document):
                    evidenceLink(document.name, detail: "\(time) · File modified",
                                 icon: DocumentFileType.systemImage(path: document.path, contentType: document.contentType)) {
                        openDocument(document.path)
                    }.help(document.path)
                }
            }
            if events.isEmpty {
                let hasSource = bucket.commitCount != nil || bucket.sessionCount != nil || bucket.documentCount != nil
                Text(hasSource ? "No activity from the available sources." : "Activity is unavailable for this period.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func evidenceLink(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }.buttonStyle(DetailNavigationStyle(selected: false))
    }
}

struct ProjectActivityPatternsView: View {
    let report: ProjectActivityReport
    @State private var pattern = ProjectActivityReport.Pattern.hour

    var body: some View {
        let bins = report.frequency(pattern)
        let labels = pattern == .hour ? Array(stride(from: 0, to: bins.count, by: 4)) : Array(bins.indices)
        VStack(alignment: .leading, spacing: 8) {
            Picker("Group activity by", selection: $pattern) {
                ForEach(ProjectActivityReport.Pattern.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if report.commitCoverage == .unavailable && report.sessionCoverage != .sampled && report.documentCoverage != .sampled {
                Text("Activity is unavailable for this range.").font(.callout).foregroundStyle(.secondary)
            } else {
                Chart(bins) { bin in
                    if let commits = bin.commits { bar(bin, count: commits, source: "Commits") }
                    if let sessions = bin.sessions { bar(bin, count: sessions, source: "Session starts") }
                    if let documents = bin.documents { bar(bin, count: documents, source: "Modified files") }
                }
                .chartForegroundStyleScale(["Commits": AppRoute.projects.tint, "Session starts": AppRoute.agents.tint,
                                            "Modified files": documentActivityTint])
                .chartXScale(domain: -0.5...(Double(bins.count) - 0.5))
                .chartXAxis {
                    AxisMarks(values: labels.map(Double.init)) { value in
                        AxisTick()
                        AxisValueLabel {
                            if let x = value.as(Double.self), bins.indices.contains(Int(x)) { Text(bins[Int(x)].label) }
                        }
                    }
                }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 144)
                .accessibilityLabel("Project activity by " + pattern.rawValue.lowercased())
            }
        }
        .controlSize(.small)
    }

    private func bar(_ bin: ProjectActivityReport.FrequencyBin, count: Int, source: String) -> some ChartContent {
        BarMark(x: .value(pattern.rawValue, Double(bin.id)), y: .value("Count", count))
            .foregroundStyle(by: .value("Source", source))
            .accessibilityLabel(bin.label + ", " + source)
    }
}
