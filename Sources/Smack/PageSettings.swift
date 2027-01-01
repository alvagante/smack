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

/// Whether the current Page shows its Settings. Kept apart from `MonitorStore`, so opening them redraws only the
/// button and the panel, not the Page.
@MainActor
final class PageSettingsState: ObservableObject {
    @Published private(set) var isOpen = false

    func open() { isOpen = true }
    func close() { if isOpen { isOpen = false } }
    func toggle() { isOpen.toggle() }
}
