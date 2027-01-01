import SwiftUI
import AppKit

struct DevEnvironmentSummaryTile: View {
    @ObservedObject var model: DevEnvironmentMonitor
    var open: () -> Void
    @Environment(\.summaryTileSize) private var tileSize

    private var languages: [String] {
        let environments = model.snapshot?.environments ?? []
        let groups: [DevLanguage: [DevEnvironment]] = Dictionary(grouping: environments, by: \.language)
        let sorted = groups.sorted { lhs, rhs in
            if lhs.value.count != rhs.value.count {
                return lhs.value.count > rhs.value.count
            }
            return lhs.key.rawValue < rhs.key.rawValue
        }
        return sorted.map { $0.key.rawValue }
    }

    var body: some View {
        let languages = languages
        SummaryTile(route: .devEnvironments,
            headline: model.snapshot.map { "\($0.environments.count) environments" } ?? (model.loading ? "Discovering…" : "Explore runtimes"),
            caption: model.snapshot.map { _ in "\(languages.count) languages detected" } ?? "Languages, packages and paths", open: open) {
            if tileSize == .large {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach((model.snapshot?.environments ?? []).prefix(tileSize.rowLimit)) { environment in
                        HStack(spacing: 8) {
                            Text(environment.language.rawValue).font(.caption.weight(.medium))
                            Text(environment.source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 4)
                            if environment.onPath {
                                Text("PATH").font(.caption2).foregroundStyle(.teal)
                            }
                        }
                        Text(environment.executable).font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            } else if !languages.isEmpty {
                TagChips(tags: languages, color: .teal)
            }
        }
    }
}

struct DevEnvironmentDetailView: View {
    @ObservedObject var model: DevEnvironmentMonitor
    @State private var language: DevLanguage?
    @State private var selected: String?
    @State private var query = ""
    @State private var showingDiscoveryScope = false

    private var environments: [DevEnvironment] {
        (model.snapshot?.environments ?? []).filter {
            (language == nil || $0.language == language) &&
            (query.isEmpty || "\($0.language.rawValue) \($0.source) \($0.executable)".localizedCaseInsensitiveContains(query))
        }
    }
    private var current: DevEnvironment? { environments.first { $0.id == selected } ?? environments.first }

    private var overview: some View {
        ResourceStatsRow(headline: model.snapshot.map { String($0.environments.count) } ?? "–", unit: "installations", stats: [
            ResourceStat(title: "Languages", systemImage: "chevron.left.forwardslash.chevron.right", value: model.snapshot.map { String(Set($0.environments.map(\.language)).count) } ?? "Unavailable"),
            ResourceStat(title: "On PATH", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: model.snapshot.map { String($0.environments.filter(\.onPath).count) } ?? "Unavailable")
        ], headlineWidth: 150)
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailPageHeader {
                ResourceTitle(title: "Dev environments", systemImage: "chevron.left.forwardslash.chevron.right", color: AppRoute.devEnvironments.tint,
                              subtitle: model.snapshot.map { "Checked \(Formatting.dated($0.timestamp.formatted(date: .omitted, time: .shortened), $0.timestamp))" })
            } actions: {
                if model.loading { ProgressView().controlSize(.small) }
                ToolbarIconButton(title: "Discovery scope and limitations", systemImage: "info.circle", color: .teal) { showingDiscoveryScope.toggle() }
                    .popover(isPresented: $showingDiscoveryScope, arrowEdge: .bottom) {
                        discoveryScope
                    }
                ToolbarIconButton(title: "Add project folder…", systemImage: "folder.badge.plus", color: .blue, action: addFolder).disabled(model.loading)
                RefreshButton { Task { await model.refresh() } }.disabled(model.loading || model.inspecting != nil)
            } overview: {
                overview
            }
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: SidebarStyle.rowSpacing) {
                        languageButton(nil)
                        ForEach(DevLanguage.allCases) { language in languageButton(language) }
                    }.padding(SidebarStyle.padding)
                }.frame(width: 184)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: MonitorStyle.spacing) {
                        TextField("Filter language, manager or path", text: $query).textFieldStyle(.roundedBorder)
                        Text("Discovers concrete runtimes in PATH, standard locations and common version managers. Versions and package details load when selected. PATH refers to Smack's inherited environment; shell activation may differ.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let snapshot = model.snapshot {
                            ForEach(snapshot.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        if environments.isEmpty {
                            ContentUnavailableView(model.loading ? "Discovering environments" : "No matching environments", systemImage: "terminal",
                                description: Text("Add a project or installation folder to discover local virtualenvs and custom runtimes."))
                        } else {
                            Text("\(environments.count) matching installations").font(.headline)
                            installationList
                        }
                        if let item = current { details(item) }
                    }.padding(MonitorStyle.inset).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(MonitorStyle.page)
        .task { if model.snapshot == nil { await model.refresh() } }
        .task(id: "\(current?.id ?? ""):\(model.snapshot?.timestamp.timeIntervalSince1970 ?? 0)") { if let item = current { await model.inspect(item) } }
        .onChange(of: model.snapshot?.timestamp) { selected = nil }
    }

    /// Bounded, so the selected installation's details stay in view under it.
    private var installationList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(environments) { item in
                    Button { selected = item.id } label: {
                        HStack(spacing: 10) {
                            Text(item.language.rawValue).fontWeight(.medium).frame(width: 90, alignment: .leading)
                            Text(item.executable).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            // The PATH mark already says it for runtimes found there.
                            Text(item.source == "Inherited PATH" ? "" : item.source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text(item.onPath ? "PATH" : "").font(.caption2.weight(.semibold)).foregroundStyle(.teal)
                                .frame(width: 34, alignment: .trailing)
                                .help(item.onPath ? "On inherited PATH" : "Outside inherited PATH")
                        }
                    }
                    .buttonStyle(DetailNavigationStyle(selected: item.id == current?.id))
                    .help(item.executable)
                }
            }
            .padding(4)
        }
        .frame(height: min(CGFloat(environments.count) * (SidebarStyle.rowHeight + 2) + 8, 400))
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private var discoveryScope: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Discovery scope and limitations").font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Supports \(DevLanguage.allCases.map(\.rawValue).joined(separator: ", ")). Project scans stop at \(model.depth) directory levels (set in Projects › Settings) and skip dependency caches. Version-manager shims are skipped to avoid selecting or installing a runtime implicitly.")
                    Text("Python uses isolated mode, excluding PYTHONPATH; user-site packages are listed separately. Ruby gems, Node global packages, R packages, Cargo binaries, OTP libraries and runtime search paths are queried where supported. Project dependencies and language-server environments are not inferred. Go modules and Rust crates are project-specific; cache paths and installed tools are shown instead. Missing tools and failed probes are reported explicitly.")
                    Text("Runtime probes execute the selected local installation with a 10-second limit per command. No login shell is loaded. Custom runtime startup hooks can still run.")
                    ForEach(model.folders, id: \.self) { Text("Project: " + $0).font(.caption.monospaced()) }
                    ForEach(model.snapshot?.roots ?? [], id: \.self) { Text($0).font(.caption.monospaced()) }
                }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 520, height: 440)
    }

    private func languageButton(_ item: DevLanguage?) -> some View {
        let count = (model.snapshot?.environments ?? []).filter { item == nil || $0.language == item }.count
        return Button { language = item; selected = nil } label: {
            HStack {
                Text(item?.rawValue ?? "All languages")
                Spacer()
                Text("\(count)").foregroundStyle(.secondary)
            }
        }.buttonStyle(DetailNavigationStyle(selected: language == item))
    }

    @ViewBuilder private func details(_ item: DevEnvironment) -> some View {
        Divider()
        DevEnvironmentInspectionView(model: model, item: item).id(item.id)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let path = panel.url?.path {
            Task { await model.addFolder(path) }
        }
    }
}

/// One installation's paths and its on-demand runtime and package reports. Showing it never runs a probe;
/// the page that shows it calls `inspect` for the selected installation.
struct DevEnvironmentInspectionView: View {
    @ObservedObject var model: DevEnvironmentMonitor
    let item: DevEnvironment
    @State private var packageQuery = ""

    var body: some View {
        VStack(alignment: .leading, spacing: MonitorStyle.spacing) {
            Text("\(item.language.rawValue) installation").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("Executable: " + item.executable)
                Text("Resolved path: " + item.resolvedPath)
                Button("Reveal executable") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.executable)]) }
            }.font(.caption.monospaced()).textSelection(.enabled)
            if let inspection = model.inspections[item.id] {
                TextField("Filter package and diagnostic output", text: $packageQuery).textFieldStyle(.roundedBorder)
                if inspection.reports.count == 1 {
                    Text("Only runtime version metadata is available for this language. Project package inventories are not collected.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(inspection.reports) { report in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(report.title, systemImage: report.failed ? "exclamationmark.triangle" : "terminal")
                                .font(.headline).foregroundStyle(report.failed ? Color.orange : Color.primary)
                            DisclosureGroup("Command") { Text(report.command).font(.caption.monospaced()).textSelection(.enabled) }
                            let lines = report.output.components(separatedBy: .newlines).filter {
                                packageQuery.isEmpty || $0.localizedCaseInsensitiveContains(packageQuery)
                            }
                            Text(lines.isEmpty ? "No matching output." : lines.joined(separator: "\n"))
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Copy output") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(report.output, forType: .string)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ProgressView("Reading runtime and packages…").controlSize(.small)
            }
        }
    }
}
