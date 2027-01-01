import SwiftUI

/// A Page made of several views of the same subject, listed once in the sidebar and switched by tabs in its header.
/// Each tab keeps its own route, so deep links, Summary Tiles and Page History still reach it directly.
struct PageTabGroup: Equatable {
    struct Tab: Equatable {
        let route: AppRoute
        let title: String
    }

    let title: String
    let tabs: [Tab]

    static let all = [
        PageTabGroup(title: "Disk", tabs: [Tab(route: .resource(.disk), title: "Activity"), Tab(route: .resource(.storage), title: "Space")]),
        PageTabGroup(title: "History", tabs: [Tab(route: .history, title: "Charts"), Tab(route: .insights, title: "Insights")]),
    ]
}

extension AppRoute {
    var tabGroup: PageTabGroup? { PageTabGroup.all.first { $0.tabs.contains { $0.route == self } } }
    var tabTitle: String? { tabGroup?.tabs.first { $0.route == self }?.title }
    /// The sidebar row that stands for this Page: its parent's for Detail Pages, the first tab's for tabs.
    var sidebarEntry: AppRoute? { tabGroup?.tabs.first?.route ?? sidebarRoute }
    /// The Page's name in the sidebar and title bar.
    var pageTitle: String { tabGroup?.title ?? title }
}

private struct PageTabRouteKey: EnvironmentKey {
    static var defaultValue: Binding<AppRoute>? { nil }
}

extension EnvironmentValues {
    /// Set by the Panel for the current Page, so the shared page header can offer its tabs.
    var pageTabRoute: Binding<AppRoute>? {
        get { self[PageTabRouteKey.self] }
        set { self[PageTabRouteKey.self] = newValue }
    }
}

/// The tabs of a Page that has them, next to its title. Nothing beside other titles.
struct PageTabPicker: View {
    let title: String
    @Environment(\.pageTabRoute) private var route

    var body: some View {
        if let route, let group = route.wrappedValue.tabGroup, group.title == title {
            Picker(group.title, selection: route) {
                ForEach(group.tabs, id: \.route) { Text($0.title).tag($0.route) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
}
