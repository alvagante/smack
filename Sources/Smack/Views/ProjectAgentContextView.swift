import AppKit
import SwiftUI

struct ProjectAgentContextView: View {
    @ObservedObject var model: AgentMonitor
    let root: String
    @State private var contexts: [ProjectAgentContext]?
    @State private var preview: ProjectAgentContext?
    @State private var expandedAgents: Set<String> = []
    @State private var collapsedScopes: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: MonitorStyle.spacing) {
            DetailContentTitle(title: "Agents context", systemImage: "sparkles", color: AppRoute.agents.tint,
                               caption: "Instruction, rule, skill and agent files available to each installed AI Agent in this repository.") {
                if contexts == nil, model.loading { ProgressView().controlSize(.small) }
                RefreshButton(hint: "Re-read agent context files") { Task { await load() } }
            }
            if let contexts {
                if contexts.isEmpty {
                    ContentUnavailableView("No installed agents", systemImage: "sparkles",
                        description: Text("Install an AI Agent or enable one in Settings › AI Agents to inspect its project context."))
                } else {
                    ForEach(contexts) { context in agentGroup(context) }
                }
                Text("The preview merges full instruction files (following @imports), the auto memory index where the agent has one, then the name and description of each skill, slash command and agent. Bodies and supporting files load only when used. Each agent lists what it receives that Smack cannot show. Up to 200 files are listed per scope and agent; contents are read only when this section or a preview is open.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading agent context files…").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: "\(root)-\(model.snapshot?.timestamp.timeIntervalSince1970 ?? 0)") { await load() }
        .sheet(item: $preview) { context in
            ProjectAgentDefaultContextView(context: context, root: root)
        }
    }

    private func load() async {
        if model.snapshot == nil { await model.refresh() }
        guard !Task.isCancelled else { return }
        let agents = model.snapshot?.agents ?? []
        let definitions = Dictionary(uniqueKeysWithValues: model.definitions.map { ($0.id, $0) })
        let reader = ProjectAgentContextReader()
        let root = root
        let worker = Task.detached(priority: .utility) {
            agents.map { agent in
                let definition = definitions[agent.id] ?? AgentDefinition.custom(folder: agent.roots.first?.path ?? "")
                return reader.inspect(agent: agent, definition: definition, projectRoot: root)
            }
        }
        let value = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        contexts = value
    }

    private func agentGroup(_ context: ProjectAgentContext) -> some View {
        GroupBox {
            DisclosureGroup(isExpanded: expansion(.agent, id: context.id, toggled: $expandedAgents)) {
                if context.files.isEmpty {
                    Text("No user or project context files found.")
                        .font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
                } else {
                    scopeGroup(context, scope: .user)
                    scopeGroup(context, scope: .project)
                }
                if context.truncated {
                    Label("Only the first 200 files are shown.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).padding(.top, 6)
                }
                let omitted = ProjectAgentOmittedContext.items(forAgent: context.agentID)
                DisclosureGroup {
                    OmittedContextList(items: omitted).padding(.vertical, 6)
                } label: {
                    Label("Not shown in the default context (\(omitted.count))", systemImage: "eye.slash")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                }
                .padding(.top, 6)
            } label: {
                HStack(spacing: 8) {
                    Text(context.name).font(.headline)
                    DetailBadge(text: "\(context.files.count) files", color: .secondary)
                    Spacer(minLength: 12)
                    Button("Show default context") { preview = context }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(!context.hasDefaultContext)
                        .help("Merge full instructions and the skill, command and agent summaries")
                }
            }
        }
    }

    private func scopeGroup(_ context: ProjectAgentContext, scope: ProjectAgentFileScope) -> some View {
        let files = context.files(for: scope)
        let id = context.id + ":" + scope.rawValue
        return DisclosureGroup(isExpanded: expansion(.scope, id: id, toggled: $collapsedScopes)) {
            if files.isEmpty {
                Text("No \(scope.rawValue.lowercased()) files found.")
                    .font(.caption).foregroundStyle(.secondary).padding(.vertical, 5)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        if index > 0 { Divider().padding(.vertical, 5) }
                        fileRow(file)
                    }
                }.padding(.vertical, 4)
            }
        } label: {
            Label("\(scope.rawValue) files (\(files.count))", systemImage: scope == .user ? "person" : "folder")
                .font(.callout.weight(.semibold))
                .foregroundStyle(scope == .project ? AppRoute.projects.tint : Color.secondary)
        }
        .padding(.top, 6)
    }

    private func expansion(_ level: ProjectAgentDisclosure, id: String, toggled: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { level.isExpanded(id, toggled: toggled.wrappedValue) },
                set: { level.set(id, expanded: $0, toggled: &toggled.wrappedValue) })
    }

    private func fileRow(_ file: ProjectAgentFile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon(file.category)).foregroundStyle(color(file.category)).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayPath(file)).font(.callout.monospaced()).textSelection(.enabled)
                    .lineLimit(2).truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(file.category.rawValue).font(.caption).foregroundStyle(.secondary)
                    if !file.includedInDefaultContext && file.category == .instructions {
                        DetailBadge(text: "Not loaded", systemImage: "minus.circle", color: .orange)
                    } else if file.includedInDefaultContext {
                        DetailBadge(text: "Full text", systemImage: "checkmark.circle", color: .green)
                    } else if file.summary != nil {
                        DetailBadge(text: "Summary at startup", systemImage: "text.badge.checkmark", color: .teal)
                        Text("Body loaded on demand").font(.caption).foregroundStyle(.secondary)
                    } else {
                        DetailBadge(text: "Loaded on demand", systemImage: "arrow.down.doc", color: .secondary)
                    }
                }
                if let note = file.inclusionNote {
                    Text(note).font(.caption)
                        .foregroundStyle(file.includedInDefaultContext ? Color.secondary : Color.orange)
                }
            }
            Spacer(minLength: 8)
            ToolbarIconButton(title: "Reveal in Finder", systemImage: "folder", color: .blue) {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            }
        }
    }

    private func displayPath(_ file: ProjectAgentFile) -> String {
        ProjectAgentPathDisplay.path(file.url, scope: file.scope, root: root)
    }

    private func icon(_ category: AgentCategory) -> String {
        switch category {
        case .instructions: "doc.text"
        case .skills: "puzzlepiece.extension"
        case .extensions: "person.crop.square"
        case .memory: "brain"
        default: "doc"
        }
    }

    private func color(_ category: AgentCategory) -> Color {
        switch category {
        case .instructions: AppRoute.agents.tint
        case .skills: .teal
        case .extensions: .orange
        case .memory: .purple
        default: .secondary
        }
    }
}

/// Default state of the Agents context groups; `toggled` holds the ids the user moved away from it.
enum ProjectAgentDisclosure {
    case agent, scope

    private var expandedByDefault: Bool { self == .scope }

    func isExpanded(_ id: String, toggled: Set<String>) -> Bool {
        toggled.contains(id) != expandedByDefault
    }

    func set(_ id: String, expanded: Bool, toggled: inout Set<String>) {
        if expanded == expandedByDefault { toggled.remove(id) } else { toggled.insert(id) }
    }
}

enum ProjectAgentPathDisplay {
    /// Project files relative to the repository, everything else with `~` for the home folder.
    static func path(_ url: URL, scope: ProjectAgentFileScope, root: String) -> String {
        if scope == .project {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if url.path.hasPrefix(prefix) { return String(url.path.dropFirst(prefix.count)) }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if url.path == home { return "~" }
        if url.path.hasPrefix(home + "/") { return "~" + url.path.dropFirst(home.count) }
        return url.path
    }
}

/// What the agent receives that Smack cannot show, one icon, title and sentence each.
private struct OmittedContextList: View {
    let items: [ProjectAgentOmittedContext]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .top)], alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.systemImage).foregroundStyle(.orange).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.callout.weight(.semibold))
                        Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

struct ProjectAgentDefaultContextView: View {
    let context: ProjectAgentContext
    let root: String
    @Environment(\.dismiss) private var dismiss
    @State private var merged: ProjectAgentMergedContext?
    @State private var expanded: Set<String> = []
    @State private var copied = false

    /// `merged` lets a preview or test supply an already merged context instead of reading the files.
    init(context: ProjectAgentContext, root: String, merged: ProjectAgentMergedContext? = nil) {
        self.context = context
        self.root = root
        _merged = State(initialValue: merged)
    }

    private static let sourceColumn: CGFloat = 270
    private static let collapsedLines = 14

    private enum Group: Equatable {
        case instructions, skills, agents
        var title: String {
            switch self {
            case .instructions: "Instructions and memory"
            case .skills: "Skills and slash commands"
            case .agents: "Agents"
            }
        }
        var systemImage: String {
            switch self {
            case .instructions: "doc.text"
            case .skills: "puzzlepiece.extension"
            case .agents: "person.crop.square"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(MonitorStyle.inset).padding(.bottom, 4)
            Divider()
            if let merged {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        omittedCard
                        if !merged.unreadableFiles.isEmpty {
                            Label("Could not read instructions or valid summary metadata: \(merged.unreadableFiles.map(\.path).joined(separator: ", "))",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        columnTitles
                        ForEach(rows(merged)) { row in
                            switch row.content {
                            case .group(let group, let count): groupHeader(group, count: count)
                            case .segment(let segment): segmentRow(segment)
                            }
                        }
                    }
                    .padding(MonitorStyle.inset)
                }
            } else {
                Spacer()
                HStack { Spacer(); ProgressView("Merging instruction files…"); Spacer() }
                Spacer()
            }
        }
        .frame(minWidth: 860, minHeight: 600)
        .task {
            guard merged == nil else { return }
            let reader = ProjectAgentContextReader()
            let worker = Task.detached(priority: .userInitiated) { reader.defaultContext(for: context) }
            let value = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            merged = value
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "sparkles").font(.title2).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(AppRoute.agents.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 6) {
                Text("\(context.name) default context").font(MonitorStyle.title)
                HStack(spacing: 6) {
                    DetailBadge(text: "\(context.defaultContextFiles.count) full-text files", systemImage: "doc.text", color: AppRoute.agents.tint)
                    DetailBadge(text: "\(context.summaryCount) summaries", systemImage: "text.badge.checkmark", color: .teal)
                    if let merged {
                        DetailBadge(text: Formatting.bytes(merged.byteCount), systemImage: "scalemass", color: .purple)
                    }
                }
                Text("User files first, then project. The right column is the text an agent would start with; the left column says where each block comes from and is not copied.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let selectionNote = context.selectionNote {
                    Text(selectionNote).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(merged?.text ?? "", forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy text", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent).tint(copied ? .green : AppRoute.agents.tint)
                .disabled(merged?.text.isEmpty != false)
                .help("Copies only the text in the right column")
            }
        }
    }

    private var omittedCard: some View {
        let items = ProjectAgentOmittedContext.items(forAgent: context.agentID)
        return VStack(alignment: .leading, spacing: 10) {
            Label("Not part of this text", systemImage: "eye.slash").font(.callout.weight(.semibold)).foregroundStyle(.orange)
            Text("The agent also receives the following, which Smack cannot read from files, so it is missing below.")
                .font(.caption).foregroundStyle(.secondary)
            OmittedContextList(items: items)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: MonitorStyle.radius))
        .overlay { RoundedRectangle(cornerRadius: MonitorStyle.radius).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.5) }
    }

    private var columnTitles: some View {
        HStack(spacing: 0) {
            Label("Source (not copied)", systemImage: "folder").padding(.leading, 12).frame(width: Self.sourceColumn, alignment: .leading)
            Label("Context text (copied)", systemImage: "doc.on.clipboard").padding(.leading, 11)
            Spacer()
        }
        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    // MARK: Rows

    private struct Row: Identifiable {
        enum Content { case group(Group, Int), segment(ProjectAgentContextSegment) }
        let id: String
        let content: Content
    }

    private func group(of segment: ProjectAgentContextSegment) -> Group {
        switch segment.summary {
        case nil: .instructions
        case .skill?, .command?: .skills
        case .subagent?: .agents
        }
    }

    private func rows(_ merged: ProjectAgentMergedContext) -> [Row] {
        var rows: [Row] = []
        var current: Group?
        for segment in merged.segments {
            let group = group(of: segment)
            if group != current {
                current = group
                rows.append(Row(id: "group:\(group.title)",
                                content: .group(group, merged.segments.filter { self.group(of: $0) == group }.count)))
            }
            rows.append(Row(id: segment.id, content: .segment(segment)))
        }
        return rows
    }

    private func groupHeader(_ group: Group, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: group.systemImage)
            Text(group.title).fontWeight(.semibold)
            Text("\(count)").foregroundStyle(.secondary)
            VStack { Divider() }
        }
        .font(.callout).foregroundStyle(.primary)
        .padding(.top, 10)
    }

    private func accent(_ segment: ProjectAgentContextSegment) -> Color {
        switch segment.summary {
        case .skill?, .command?: return .teal
        case .subagent?: return .orange
        case nil:
            if segment.category == .memory { return .purple }
            return segment.scope == .project ? AppRoute.projects.tint : .blue
        }
    }

    private func icon(_ segment: ProjectAgentContextSegment) -> String {
        switch segment.summary {
        case .skill?: "puzzlepiece.extension"
        case .command?: "slash.circle"
        case .subagent?: "person.crop.square"
        case nil: segment.category == .memory ? "brain" : "doc.text"
        }
    }

    @ViewBuilder
    private func segmentRow(_ segment: ProjectAgentContextSegment) -> some View {
        let color = accent(segment)
        if segment.summary != nil {
            compactRow(segment, color: color)
        } else {
            let long = segment.lineCount > Self.collapsedLines
            let open = expanded.contains(segment.id)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Label { Text(segment.url.lastPathComponent).fontWeight(.semibold) } icon: {
                        Image(systemName: icon(segment)).foregroundStyle(color)
                    }
                    .font(.callout)
                    Text(directory(segment)).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                    HStack(spacing: 4) {
                        DetailBadge(text: segment.category == .memory ? "Memory" : segment.scope.rawValue, color: color)
                        DetailBadge(text: segment.lineCount == 1 ? "1 line" : "\(segment.lineCount) lines", color: .secondary)
                    }
                    if let note = segment.note {
                        Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: Self.sourceColumn - 22, alignment: .leading)
                .padding(11)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(color.opacity(0.08))
                .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }

                VStack(alignment: .leading, spacing: 6) {
                    Text(segment.text)
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .lineLimit(long && !open ? Self.collapsedLines : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if long {
                        Button(open ? "Show less" : "Show all \(segment.lineCount) lines") {
                            if open { expanded.remove(segment.id) } else { expanded.insert(segment.id) }
                        }
                        .buttonStyle(.link).font(.caption)
                    }
                }
                .padding(11)
            }
            .background(MonitorStyle.surface)
            .clipShape(RoundedRectangle(cornerRadius: MonitorStyle.radius))
            .overlay { RoundedRectangle(cornerRadius: MonitorStyle.radius).strokeBorder(MonitorStyle.separator.opacity(0.6), lineWidth: 0.5) }
        }
    }

    /// One skill, command or agent line: the file it was read from beside its single listing line.
    private func compactRow(_ segment: ProjectAgentContextSegment, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Label {
                HStack(spacing: 4) {
                    Text(segment.url.pathComponents.suffix(2).joined(separator: "/"))
                        .font(.caption.monospaced().weight(.medium)).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 2)
                    Text(segment.scope.rawValue).font(.caption2).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon(segment)).foregroundStyle(color)
            }
            .frame(width: Self.sourceColumn - 22, alignment: .leading)
            .padding(.horizontal, 11)
            .help(segment.url.path)
            Text(segment.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 11)
        }
        .padding(.vertical, 5)
        .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }

    private func directory(_ segment: ProjectAgentContextSegment) -> String {
        ProjectAgentPathDisplay.path(segment.url.deletingLastPathComponent(), scope: segment.scope, root: root)
    }
}
