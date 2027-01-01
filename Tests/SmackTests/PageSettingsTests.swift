import Foundation
import Testing
@testable import Smack

@Suite @MainActor struct PageSettingsTests {
    private func withStore(_ body: (MonitorStore) throws -> Void) throws {
        let directory = try obsTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let suiteName = "PageSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SettingsStore(defaults: defaults, legacyDefaults: nil, loginItemEnabled: { false })
        // No environment page is visited with discovery on, so the test never looks at the real system.
        settings.update { $0.hiddenPages = SummaryPage.allCases }
        let history = try HistoryRepository(databaseURL: directory.appendingPathComponent("history.sqlite"))
        let client = PrivilegedSamplingClient()
        let scheduler = CollectionScheduler(
            systemCollector: SystemCollector(),
            processCollector: ProcessSnapshotService(local: ProcessCollector(), privileged: client),
            inventoryCollector: InventoryCollector(privileged: client),
            networkPortCollector: NetworkPortCollector(privileged: client),
            history: history, settings: settings.settings,
            onSystem: { _ in }, onProcesses: { _ in }, onInventory: { _, _ in }, onNetworkPorts: { _ in }
        )
        try body(MonitorStore(settingsStore: settings, history: history, scheduler: scheduler))
    }

    @Test func everyPageButSettingsHasASettingsPane() {
        let pages = MonitorNavigation.sections(settings: CollectionSettings(), hasBattery: true).flatMap(\.routes)
        for page in pages where page != .settings { #expect(page.settingsPane != nil, "\(page.title)") }
        #expect(AppRoute.settings.settingsPane == nil)
        #expect(AppRoute.process("1").settingsPane == AppRoute.applications.settingsPane, "Detail Pages use their parent's")
        #expect(AppRoute.agentSession("1").settingsPane == .agents)
    }

    @Test func aPagePaneOpensAPageThatShowsIt() {
        for pane in SettingsPane.pagePanes {
            #expect(pane.route?.settingsPane == pane, "\(pane)")
            #expect(!pane.pages.isEmpty)
        }
        #expect(SettingsPane.network.pages == [.resource(.network), .networkPorts])
        #expect(PageSettingsPanel.scope(.network) == "Shared by Network and Connections")
        #expect(PageSettingsPanel.scope(.docker) == "For this page")
    }

    @Test func openingAPagePaneGoesToItsPage() throws {
        try withStore { store in
            store.openSettings(.activity)
            #expect(store.route == .timeline && store.pageSettings.isOpen)
            store.route = .resource(.memory)
            #expect(!store.pageSettings.isOpen, "leaving the Page closes its Settings")
            store.openSettings(.system)
            #expect(store.route == .resource(.memory), "a Page that shares the pane is not left")
            #expect(store.pageSettings.isOpen)
            store.openSettings(.security)
            #expect(store.route == .security && store.pageSettings.isOpen, "navigating closes the old pane, then opens the new one")
        }
    }

    @Test func eachPageRemembersItsOwnDetails() throws {
        var settings = CollectionSettings()
        #expect(!settings.panel.showsDetails(.resource(.cpu)), "Pages open concise")
        #expect(settings.panel.showsDetails(.docker), "a Page without Details shows everything")
        settings.panel.toggleDetails(.resource(.cpu))
        settings.panel.toggleDetails(.docker)
        #expect(settings.panel.pagesShowingDetails == ["CPU"])
        let decoded = try JSONDecoder().decode(CollectionSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.panel.showsDetails(.resource(.cpu)) && !decoded.panel.showsDetails(.summary))
        settings.panel.toggleDetails(.resource(.cpu))
        #expect(settings.panel.pagesShowingDetails.isEmpty)
    }

    @Test func everySummaryTileOpensItsOwnPage() {
        let routes = SummaryTileID.allCases.map(\.route)
        #expect(Set(routes).count == routes.count)
        #expect(routes.allSatisfy { $0.category != nil })
    }

    @Test func openingAnAppPaneGoesToSettings() throws {
        try withStore { store in
            store.openSettings(.alerts)
            #expect(store.route == .settings && !store.pageSettings.isOpen)
            #expect(store.settingsViewModel.pane == .alerts)
        }
    }
}
