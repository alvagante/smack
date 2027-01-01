import SwiftUI
import AppKit

struct HomebrewSummaryTile: View {
    @ObservedObject var model: HomebrewMonitor
    var open: () -> Void
    @Environment(\.summaryTileSize) private var tileSize

    var body: some View {
        if model.installed {
            let snapshot = model.snapshot
            let outdated = (snapshot?.packages ?? []).filter(\.isOutdated).map(\.name)
            let services = snapshot?.services.map { $0.count { $0.status == "started" } }
            SummaryTile(route: .homebrew,
                headline: snapshot?.packages.map { "\($0.count) installed" } ?? (model.loading ? "Collecting…" : "Unavailable"),
                caption: [snapshot?.updateCount.map { "\($0) updates available" } ?? "Updates unavailable",
                          services.map { "\($0) services started" }].compactMap { $0 }.joined(separator: " · "),
                tone: outdated.isEmpty ? nil : .orange, open: open) {
                if tileSize == .large {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach((snapshot?.packages ?? []).sorted {
                            if $0.isOutdated != $1.isOutdated { return $0.isOutdated }
                            return $0.name < $1.name
                        }.prefix(tileSize.rowLimit)) { package in
                            HStack(spacing: 8) {
                                Text(package.name).font(.caption.weight(.medium)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(package.installedVersion).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                if let version = package.availableVersion {
                                    Text("→ " + version).font(.caption).foregroundStyle(.orange).lineLimit(1)
                                }
                            }
                        }
                    }
                } else if snapshot?.updatesKnown == true, !outdated.isEmpty {
                    TagChips(tags: outdated, color: .orange)
                }
            }
        }
    }
}

enum BrewSection: String, CaseIterable, Sendable {
    case installed = "Installed", updates = "Updates", unused = "Not used lately"
    case services = "Services", cleanup = "Clean up", discover = "Find packages"
}

struct HomebrewDetailView: View {
    @ObservedObject var model: HomebrewMonitor
    @State private var section = BrewSection.installed
    @State private var query = ""
    @State private var kind = BrewKind.formula
    @State private var pending: BrewOperation?
    @State private var inspectedPackage: BrewPackage?
    @State private var inspectionRead = BrewPackageRead.info

    private var blocked: Bool { model.busy || model.loading || model.searching }
    private var packages: [BrewPackage] {
        (model.snapshot?.packages ?? []).filter {
            (section != .updates || $0.isOutdated) &&
            (query.isEmpty || "\($0.name) \($0.fullName) \($0.description)".localizedCaseInsensitiveContains(query))
        }
    }

    private var overview: some View {
        ResourceStatsRow(headline: model.snapshot?.packages.map { String($0.count) } ?? "–", unit: "installed", stats: [
            ResourceStat(title: "Updates", systemImage: "arrow.down.circle", value: model.snapshot?.updateCount.map(String.init) ?? "Unavailable"),
            ResourceStat(title: "Tool storage", systemImage: "internaldrive", value: model.snapshot?.managedBytes.map(Formatting.bytes) ?? "Unavailable", detail: "Cellar only",
                         help: "Formula files only. Cask application bundles and caches are excluded.")
        ], headlineWidth: 150)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: SidebarStyle.rowSpacing) {
                    ForEach(BrewSection.allCases, id: \.self) { item in
                        Button { section = item } label: {
                            HStack {
                                Text(item.rawValue)
                                Spacer()
                                if item == .installed, let count = model.snapshot?.packages?.count { Text("\(count)") }
                                if item == .updates, let count = model.snapshot?.updateCount { Text("\(count)") }
                            }
                        }.buttonStyle(DetailNavigationStyle(selected: section == item))
                    }
                    Spacer()
                }
                .padding(SidebarStyle.padding).frame(width: 184)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: MonitorStyle.spacing) {
                        if let snapshot = model.snapshot {
                            ForEach(snapshot.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                            }
                        }
                        if model.busy || !model.output.isEmpty { commandResult }
                        content
                    }
                    .padding(MonitorStyle.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(MonitorStyle.page)
        .task(id: section) {
            model.section = section
            await model.showDetails()
        }
        .onDisappear { model.detailsWanted = false }
        .sheet(item: $inspectedPackage) { package in
            BrewPackageDetailView(model: model, package: package, read: inspectionRead)
        }
        .confirmationDialog(pending?.title ?? "Homebrew", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible) {
            if let action = pending {
                Button(action.confirmationLabel, role: action.destructive ? .destructive : nil) {
                    pending = nil
                    Task { await model.perform(action) }
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("brew \(pending?.arguments.joined(separator: " ") ?? "")\n" +
                 (pending?.explanation ?? "Homebrew may change dependencies or restart services.") +
                 "\nCommands requiring an interactive administrator password must be run in Terminal.")
        }
    }

    private var header: some View {
        DetailPageHeader {
            ResourceTitle(title: "Homebrew", systemImage: "mug", color: AppRoute.homebrew.tint, subtitle: model.snapshot.map { snapshot in
                let counts = snapshot.packages.map { packages in
                    "\(packages.filter { $0.kind == .formula }.count) tools · \(packages.filter { $0.kind == .cask }.count) apps · "
                } ?? ""
                return counts + "Checked \(Formatting.dated(snapshot.timestamp.formatted(date: .omitted, time: .shortened), snapshot.timestamp))"
            })
        } actions: {
            if blocked { ProgressView().controlSize(.small) }
            RefreshButton { Task { await model.refresh() } }.disabled(blocked)
            ToolbarIconButton(title: "Check for updates", systemImage: "arrow.down.circle", color: .orange) {
                pending = BrewOperation(title: "Refresh Homebrew repositories?", arguments: ["update"])
            }.disabled(blocked)
        } overview: {
                overview
            }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .installed, .updates:
            Text(section.rawValue).font(.headline)
            TextField("Filter installed names and descriptions", text: $query)
                .textFieldStyle(.roundedBorder)
            if section == .updates {
                Text("Version changes are shown per package. Dependency changes and service restarts are determined by Homebrew.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Update all") { pending = BrewOperation(title: "Upgrade all outdated packages?", arguments: ["upgrade"]) }
                    .disabled(blocked || model.snapshot?.updateCount == nil || model.snapshot?.updateCount == 0)
            }
            if model.snapshot?.packages == nil {
                Text(model.loading ? "Collecting installed packages…" : "Installed packages unavailable.")
            } else if section == .updates && model.snapshot?.updatesKnown != true {
                Text("Available updates could not be checked. Refresh to try again.")
            } else if packages.isEmpty {
                Text(query.isEmpty ? (section == .updates ? "All packages are up to date." : "No installed packages.") : "No matching packages.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(packages) { package in packageRow(package, installed: true); Divider() }
                }
            }
        case .unused:
            Text("Usage history unavailable").font(.headline)
            Text("Homebrew does not record when tools or apps were last used. Smack cannot reliably identify unused packages.")
                .foregroundStyle(.secondary)
        case .services:
            Text("User services").font(.headline)
            Text("Start registers a service at login. Stop unregisters it. System services managed as root are excluded.")
                .font(.caption).foregroundStyle(.secondary)
            if let services = model.snapshot?.services {
                if services.isEmpty { Text("No Homebrew services.").foregroundStyle(.secondary) }
                ForEach(services) { service in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(service.name).font(.headline)
                            Text("\(service.status)\(service.user.map { " · \($0)" } ?? "")").foregroundStyle(.secondary)
                        }
                        Spacer()
                        ForEach(["start", "stop", "restart"], id: \.self) { verb in
                            Button(verb.capitalized) {
                                let name = model.snapshot?.packages?.first { $0.kind == .formula && $0.name == service.name }?.fullName ?? service.name
                                pending = BrewOperation(title: "\(verb.capitalized) \(service.name)?", arguments: ["services", verb, name])
                            }.disabled(blocked)
                        }
                    }
                    Divider()
                }
            } else { Text(model.loading ? "Checking services…" : "Services unavailable.") }
        case .cleanup:
            Text("Old versions and cached downloads").font(.headline)
            Text("Preview from Homebrew. Cleanup removes eligible old versions and downloads; it does not uninstall current packages.")
                .font(.caption).foregroundStyle(.secondary)
            if let preview = model.snapshot?.cleanup {
                Text(preview.isEmpty ? "Nothing eligible for cleanup." : preview)
                    .font(.caption.monospaced()).textSelection(.enabled)
                Button("Clean up…") { pending = BrewOperation(title: "Remove old versions and cached downloads?", arguments: ["cleanup"]) }
                    .disabled(blocked || preview.isEmpty)
            } else { Text(model.loading ? "Estimating cleanup…" : "Cleanup estimate unavailable.") }
        case .discover:
            Text("Find packages to install").font(.headline)
            HStack {
                TextField("Package name", text: $query).textFieldStyle(.roundedBorder)
                    .onSubmit { search() }
                Picker("Type", selection: $kind) {
                    Text("Tools").tag(BrewKind.formula)
                    Text("Apps").tag(BrewKind.cask)
                }.frame(width: 145)
                Button("Search") { search() }.disabled(blocked || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Search uses Homebrew's package catalog. Installations and upgrades may download software.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(model.results) { package in
                let installed = model.snapshot?.packages?.first { $0.id == package.id || ($0.kind == package.kind && $0.name == package.name) }
                packageRow(installed ?? package, installed: installed != nil)
                Divider()
            }
        }
    }

    private func search() {
        Task { await model.search(query, kind: kind) }
    }

    private func packageRow(_ package: BrewPackage, installed: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: package.kind == .formula ? "terminal" : "app").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(package.name).font(.headline)
                    Text(package.kind.label + (installed && !package.installedVersion.isEmpty ? " · \(package.installedVersion)" : "") + (package.pinned ? " · Pinned" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if package.fullName != package.name {
                    Text(package.fullName).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if !package.description.isEmpty { Text(package.description).font(.caption).foregroundStyle(.secondary) }
                if let available = package.availableVersion {
                    Text("\(package.installedVersion) → \(available)").font(.callout.monospaced()).foregroundStyle(.orange)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                if !installed {
                    Button("Install…") {
                        pending = BrewOperation(title: "Install \(package.name)?", arguments: package.arguments("install"))
                    }
                } else if package.isOutdated, BrewPackageAction.upgrade.isAvailable(for: package) {
                    Button(BrewPackageAction.upgrade.title + "…") { pending = BrewPackageAction.upgrade.operation(for: package) }
                }
                Menu {
                    Button("Details", systemImage: "info.circle") { inspectionRead = .info; inspectedPackage = package }
                    if installed {
                        Button("Files", systemImage: "folder") { inspectionRead = .files; inspectedPackage = package }
                        Divider()
                        ForEach([BrewPackageAction.upgrade, .reinstall, .pin, .unpin, .uninstall].filter { $0.isAvailable(for: package) }, id: \.self) { action in
                            Button(action.title + "…", role: action == .uninstall ? .destructive : nil) {
                                pending = action.operation(for: package)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .help("Details and actions for \(package.name)")
                .accessibilityLabel("Actions for \(package.name)")
            }
            .disabled(blocked)
            .buttonStyle(.bordered)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)

        }
        .textSelection(.enabled)
    }

    private var commandResult: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(model.busy ? (model.operation?.title ?? "Running Homebrew") : model.failed ? "Command failed" : "Completed",
                          systemImage: model.busy ? "hourglass" : model.failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(model.failed ? Color.red : Color.primary)
                    Spacer()
                    if !model.busy {
                        Button("Close") { model.output = ""; model.operation = nil }
                    }
                }
                if let operation = model.operation {
                    Text("brew \(operation.arguments.joined(separator: " "))").font(.caption.monospaced())
                }
                if model.busy { Text("Homebrew is running. Output appears when it finishes.").font(.caption) }
                else {
                    Text(model.output).font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        Button("Copy output") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.output, forType: .string) }
                        if model.failed, let action = model.operation {
                            Button("Try again…") { pending = action }.disabled(blocked)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BrewPackageDetailView: View {
    @ObservedObject var model: HomebrewMonitor
    let package: BrewPackage
    @State var read = BrewPackageRead.info
    @Environment(\.dismiss) private var dismiss
    @State private var output = ""
    @State private var error: String?
    @State private var loading = true
    @State private var refreshID = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(package.name).font(.title2.weight(.semibold))
                    if package.fullName != package.name {
                        Text(package.fullName).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                RefreshButton { refreshID += 1 }.disabled(loading)
                ToolbarIconButton(title: "Copy", systemImage: "doc.on.doc", color: .blue) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                }.disabled(loading || error != nil)
                ToolbarIconButton(title: "Done", systemImage: "checkmark", color: .green) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Details", selection: $read) {
                ForEach(BrewPackageRead.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Text("brew " + read.arguments(for: package).joined(separator: " "))
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Divider()
            if loading {
                ProgressView("Reading Homebrew details…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    Text(error ?? (output.isEmpty ? "No details reported." : output))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(error == nil ? Color.primary : Color.red)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .frame(minWidth: 600, idealWidth: 800, minHeight: 400, idealHeight: 550)
        .task(id: read.rawValue + String(refreshID)) {
            loading = true
            error = nil
            do {
                let value = try await model.inspect(package, read: read)
                guard !Task.isCancelled else { return }
                output = value
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}
