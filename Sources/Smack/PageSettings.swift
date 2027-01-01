import Combine
import Foundation

extension AppRoute {
    /// The Settings Pane behind this Page's Settings button. Detail Pages use their parent's, and Pages showing the
    /// same collection share one. Nil only for Settings itself.
    var settingsPane: SettingsPane? {
        switch self {
        case .summary: .summary
        case .resource(.network), .networkPorts: .network
        case .resource, .systemDetails: .system
        case .applications, .application, .process: .processes
        case .security, .startupItems, .baseline: .security
        case .timeline: .activity
        case .history, .insights: .history
        case .projects, .project: .projects
        case .documents, .document: .documents
        case .devServers: .devServers
        case .docker: .docker
        case .agents, .agentSession: .agents
        case .homebrew: .homebrew
        case .devEnvironments: .devEnvironments
        case .userHome: .userHome
        case .installedApps: .installedApps
        case .settings: nil
        }
    }
}

extension AppRoute {
    /// Pages that open with their most important information and keep the rest behind Details.
    var hasDetails: Bool {
        switch self {
        case .summary, .timeline, .resource(.cpu), .resource(.gpu), .resource(.memory), .resource(.network), .resource(.disk): true
        default: false
        }
    }
}

extension SummaryTileID {
    /// The Page the tile opens.
    var route: AppRoute {
        switch self {
        case .cpu: .resource(.cpu)
        case .memory: .resource(.memory)
        case .gpu: .resource(.gpu)
        case .network: .resource(.network)
        case .applications: .applications
        case .disk: .resource(.disk)
        case .thermal: .resource(.thermal)
        case .storage: .resource(.storage)
        case .battery: .resource(.battery)
        case .security: .security
        case .connections: .networkPorts
        case .startupItems: .startupItems
        case .activity: .timeline
        case .insights: .insights
        case .devServers: .devServers
        case .projects: .projects
        case .documents: .documents
        case .agents: .agents
        case .docker: .docker
        case .homebrew: .homebrew
        case .devEnvironments: .devEnvironments
        case .installedApps: .installedApps
        case .userHome: .userHome
        case .history: .history
        case .baseline: .baseline
        case .systemDetails: .systemDetails
        }
    }
}

extension PanelSettings {
    func showsDetails(_ page: AppRoute) -> Bool { !page.hasDetails || pagesShowingDetails.contains(page.title) }

    mutating func toggleDetails(_ page: AppRoute) {
        guard page.hasDetails else { return }
        let shown = showsDetails(page)
        pagesShowingDetails.removeAll { $0 == page.title }
        if !shown { pagesShowingDetails.append(page.title) }
    }
}

/// Whether the current Page shows its Settings. Kept apart from `MonitorStore`, so opening them redraws only the
/// button and the panel, not the Page.
@MainActor
final class PageSettingsState: ObservableObject {
    @Published private(set) var isOpen = false

    func open() { isOpen = true }
    func close() { if isOpen { isOpen = false } }
    func toggle() { isOpen.toggle() }
}
