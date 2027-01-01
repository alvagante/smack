import SwiftUI

struct MonitorNavigationSection: Identifiable {
    var id: String { title }
    let title: String
    let routes: [AppRoute]
    var category: RouteCategory? = nil
    /// Summary and Settings stay in reach.
    var isCollapsible: Bool { category != nil && category != .smack }
}

/// One navigation catalogue keeps the sidebar, page titles and detail-page selection in agreement.
enum MonitorNavigation {
    static func sections(settings: CollectionSettings, hasBattery: Bool) -> [MonitorNavigationSection] {
        [MonitorNavigationSection(title: "", routes: [.summary])] + RouteCategory.allCases.map { category in
            MonitorNavigationSection(title: category.title, routes: category.catalog.filter { $0.sidebarEntry == $0 }.filter { route in
                switch route {
                case .resource(.battery): hasBattery
                default: SummaryPage.allCases.first { $0.route == route }.map { settings.shows($0) } ?? true
                }
            }, category: category)
        }.filter { !$0.routes.isEmpty }
    }

    /// The Pages a section lists: all of them, or only the current one while the section is collapsed, so the
    /// sidebar always shows where you are.
    static func visibleRoutes(_ section: MonitorNavigationSection, collapsed: [String], current: AppRoute?) -> [AppRoute] {
        isCollapsed(section, in: collapsed) ? section.routes.filter { $0 == current } : section.routes
    }

    static func isCollapsed(_ section: MonitorNavigationSection, in collapsed: [String]) -> Bool {
        section.isCollapsible && collapsed.contains(section.title)
    }
}

/// The groups of Pages shared by the sidebar and Summary. Each owns a hue range; its Pages take shades across it.
enum RouteCategory: CaseIterable {
    case performance, health, activity, work, environment, smack

    var title: String {
        switch self {
        case .performance: "Performance"
        case .health: "Health"
        case .activity: "Activity"
        case .work: "Work"
        case .environment: "Environment"
        case .smack: "Smack"
        }
    }

    /// Every Page the category can list, in sidebar order. A Page's shade comes from its place here,
    /// so hiding another Page never recolors it.
    var catalog: [AppRoute] {
        switch self {
        case .performance: [.resource(.cpu), .resource(.gpu), .resource(.memory), .resource(.network), .resource(.disk)]
        case .health: [.resource(.storage), .resource(.thermal), .resource(.battery), .security]
        case .activity: [.applications, .timeline, .history, .insights, .networkPorts, .startupItems, .baseline]
        case .work: [.projects, .documents, .devServers, .docker, .agents]
        case .environment: [.homebrew, .devEnvironments, .userHome, .installedApps, .systemDetails]
        case .smack: [.settings]
        }
    }

    /// Hue range on the color wheel, 0 to 1; ranges never overlap.
    var hues: ClosedRange<Double> {
        switch self {
        case .performance: 0.53...0.66
        case .health: 0.27...0.44
        case .activity: 0.02...0.12
        case .work: 0.70...0.79
        case .environment: 0.84...0.94
        case .smack: 0...0
        }
    }

    /// Shade of the Page at `index` in `catalog`: hues spread evenly, alternating brightness separates neighbors.
    func tone(_ index: Int) -> (hue: Double, saturation: Double, brightness: Double) {
        guard self != .smack else { return (0, 0, 0.56) }
        let step = catalog.count > 1 ? Double(index) / Double(catalog.count - 1) : 0.5
        return (hues.lowerBound + (hues.upperBound - hues.lowerBound) * step, 0.72, index.isMultiple(of: 2) ? 0.92 : 0.8)
    }

    /// The middle shade, for headers that stand for the whole category.
    var color: Color {
        guard self != .smack else { return .gray }
        return Color(hue: (hues.lowerBound + hues.upperBound) / 2, saturation: 0.72, brightness: 0.86)
    }

    /// The category's hue for small heading text: dark enough to read on a light sidebar, light enough on a dark one.
    var headingColor: Color {
        guard self != .smack else { return .secondary }
        let hue = (hues.lowerBound + hues.upperBound) / 2
        let light: (red: CGFloat, green: CGFloat, blue: CGFloat) = switch self {
        case .performance: (0.11, 0.38, 0.74)
        case .health: (0.07, 0.45, 0.12)
        case .activity: (0.61, 0.31, 0.09)
        case .work: (0.47, 0.13, 0.86)
        case .environment: (0.72, 0.11, 0.51)
        case .smack: (0.4, 0.4, 0.4)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(hue: hue, saturation: 0.45, brightness: 0.95, alpha: 1)
                : NSColor(srgbRed: light.red, green: light.green, blue: light.blue, alpha: 1)
        })
    }
}

extension SummaryPage {
    var route: AppRoute {
        switch self {
        case .devServers: .devServers
        case .docker: .docker
        case .homebrew: .homebrew
        case .devEnvironments: .devEnvironments
        case .projects: .projects
        case .agents: .agents
        case .userHome: .userHome
        case .installedApps: .installedApps
        }
    }
}

extension AppRoute {
    var sidebarRoute: AppRoute? {
        switch self {
        case .application, .process: .applications
        case .project: .projects
        case .document: .documents
        case .agentSession: .agents
        default: self
        }
    }

    var title: String {
        switch self {
        case .summary: "Summary"
        case .resource(let resource): resource.rawValue
        case .applications: "Applications"
        case .application: "Application details"
        case .process: "Process details"
        case .networkPorts: "Connections"
        case .devServers: "Dev servers"
        case .docker: "Docker"
        case .homebrew: "Homebrew"
        case .devEnvironments: "Dev environments"
        case .projects: "Projects"
        case .documents: "Documents"
        case .document: "Document details"
        case .project: "Project detail"
        case .userHome: "User home"
        case .agents: "AI agents"
        case .agentSession: "Agent session"
        case .installedApps: "Installed apps"
        case .startupItems: "Startup items"
        case .timeline: "Timeline"
        case .history: "Historical data"
        case .insights: "Insights"
        case .settings: "App settings"
        case .systemDetails: "System details"
        case .security: "Security"
        case .baseline: "Baselines"
        }
    }

    var systemImage: String {
        switch self {
        case .summary: "square.grid.2x2"
        case .resource(let resource):
            switch resource {
            case .cpu: "cpu"
            case .gpu: "cpu.fill"
            case .memory: "memorychip"
            case .network: "network"
            case .disk: "internaldrive"
            case .storage: "externaldrive"
            case .battery: "battery.100"
            case .thermal: "thermometer.medium"
            }
        case .applications, .application, .process: "app"
        case .networkPorts: "cable.connector"
        case .devServers: "server.rack"
        case .docker: "shippingbox"
        case .homebrew: "mug"
        case .devEnvironments: "chevron.left.forwardslash.chevron.right"
        case .projects, .project: "folder"
        case .documents, .document: "doc.on.doc"
        case .userHome: "house"
        case .agents, .agentSession: "sparkles"
        case .installedApps: "square.grid.3x3"
        case .startupItems: "sunrise"
        case .timeline: "list.bullet.rectangle"
        case .history: "clock.arrow.circlepath"
        case .insights: "lightbulb"
        case .settings: "gearshape"
        case .systemDetails: "info.circle"
        case .security: "shield"
        case .baseline: "arrow.triangle.branch"
        }
    }

    /// The category a Page belongs to; detail pages belong to their parent's. Nil for Summary and Unavailable.
    var category: RouteCategory? {
        guard let route = sidebarRoute else { return nil }
        return RouteCategory.allCases.first { $0.catalog.contains(route) }
    }

    var tint: Color {
        guard let route = sidebarRoute, let category, let index = category.catalog.firstIndex(of: route) else { return .gray }
        let tone = category.tone(index)
        return Color(hue: tone.hue, saturation: tone.saturation, brightness: tone.brightness)
    }
}

extension MonitorStore {
    /// What a Detail Page is about, or the tab of a Page that has them, shown after the page title; nil for other
    /// pages or once it has exited.
    var routeSubject: String? {
        switch route {
        case .application(let id): application(id: id)?.name
        case .process(let id): process(id: id)?.name
        case .project(let root): environment.project(root: root)?.name
        case .document(let path): URL(fileURLWithPath: path).lastPathComponent
        case .agentSession(let id): environment.agentsModel.live.sessions.first { $0.id == id }.map { session in
            [session.agentName, session.project?.name].compactMap { $0 }.joined(separator: " · ")
        }
        default: route.tabTitle
        }
    }
}

struct MonitorSidebar: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        // The selection is drawn here rather than by `List(selection:)`: the panel is non-activating, so at launch the
        // window is not key and the system highlight is the inactive gray behind white text.
        ScrollView {
            VStack(alignment: .leading, spacing: SidebarStyle.rowSpacing) {
                ForEach(MonitorNavigation.sections(settings: settingsStore.settings, hasBattery: store.system?.battery?.isPresent == true)) { section in
                    if !section.title.isEmpty { header(section) }
                    ForEach(MonitorNavigation.visibleRoutes(section, collapsed: collapsed, current: store.route.sidebarEntry), id: \.self) { route in
                        Button { store.route = route } label: {
                            HStack(spacing: SidebarStyle.iconSpacing) {
                                ResourceIcon(systemImage: route.systemImage, color: route.tint, size: 22)
                                Text(route.pageTitle).lineLimit(1)
                            }
                        }
                        .buttonStyle(DetailNavigationStyle(selected: store.route.sidebarEntry == route, prominent: true))
                        .help(route.pageTitle)
                    }
                }
            }
            .padding(SidebarStyle.padding)
        }
        // Rows scroll out of sight at the titlebar's lower edge instead of passing under the window controls.
        .clipped()
        .background(MonitorStyle.sidebar)
        .accessibilityLabel("Pages")
    }

    private var collapsed: [String] { settingsStore.settings.panel.collapsedSidebarGroups }

    @ViewBuilder private func header(_ section: MonitorNavigationSection) -> some View {
        let title = SidebarHeader(title: section.title, color: section.category?.headingColor)
        if section.isCollapsible {
            let isCollapsed = MonitorNavigation.isCollapsed(section, in: collapsed)
            Button {
                settingsStore.update { settings in
                    settings.panel.collapsedSidebarGroups.removeAll { $0 == section.title }
                    if !isCollapsed { settings.panel.collapsedSidebarGroups.append(section.title) }
                }
            } label: {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    title
                    Spacer(minLength: 0)
                    if isCollapsed { Text(section.routes.count.formatted()).font(.caption).foregroundStyle(.secondary) }
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12)
                }
                .padding(.trailing, SidebarStyle.rowInset)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Show the \(section.title) pages" : "Collapse the \(section.title) pages")
            .accessibilityLabel(section.title)
            .accessibilityValue(isCollapsed ? "Collapsed, \(section.routes.count) pages" : "Expanded")
        } else {
            title
        }
    }
}
