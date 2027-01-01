import Combine
import Foundation
import Testing
@testable import Smack

@MainActor
@Test func recentProcessPointsStayBoundedAndForgetExitedProcesses() throws {
    let root = try obsTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let history = try HistoryRepository(databaseURL: root.appendingPathComponent("history.sqlite"))
    let defaultsName = "LivePoints-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: defaultsName))
    defer { defaults.removePersistentDomain(forName: defaultsName) }
    let settings = SettingsStore(defaults: defaults, legacyDefaults: nil)
    let scheduler = CollectionScheduler(
        systemCollector: SystemCollector(),
        processCollector: ProcessSnapshotService(local: ProcessCollector(), privileged: PrivilegedSamplingClient()),
        inventoryCollector: InventoryCollector(),
        networkPortCollector: NetworkPortCollector(),
        history: history, settings: settings.settings,
        onSystem: { _ in }, onProcesses: { _ in }
    )
    let store = MonitorStore(settingsStore: settings, history: history, scheduler: scheduler)

    for tick in 0..<70 {
        var process = obsProcess(10, cpu: Double(tick))
        process.networkThroughput = ProcessNetworkThroughput(receiveRate: Double(tick), sendRate: 2)
        store.receive(obsSnapshot([process, obsProcess(11)], at: 1_000 + Double(tick)))
    }
    let kept = try #require(store.recentProcessPoints[obsProcess(10).id])
    #expect(kept.count == 60)
    #expect(kept.first?.cpuUsage == 10)
    #expect(kept.last?.cpuUsage == 69)
    #expect(kept.last?.networkThroughput?.receiveRate == 69)
    #expect(kept.last?.networkThroughput?.sendRate == 2)

    store.receive(obsSnapshot([obsProcess(10)], at: 2_000))
    #expect(store.recentProcessPoints[obsProcess(11).id] == nil)
    #expect(store.recentProcessPoints[obsProcess(10).id]?.count == 60)
}

/// Background samples must not lay out a Page nobody sees, but alerts, the CLI and the next open need current values.
@MainActor
@Test func hiddenPanelIsNotToldAboutLiveDataUntilItIsShown() throws {
    let root = try obsTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let history = try HistoryRepository(databaseURL: root.appendingPathComponent("history.sqlite"))
    let defaultsName = "HiddenUpdates-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: defaultsName))
    defer { defaults.removePersistentDomain(forName: defaultsName) }
    let settings = SettingsStore(defaults: defaults, legacyDefaults: nil)
    let scheduler = CollectionScheduler(
        systemCollector: SystemCollector(),
        processCollector: ProcessCollector(),
        inventoryCollector: InventoryCollector(),
        networkPortCollector: NetworkPortCollector(),
        history: history, settings: settings.settings,
        onSystem: { _ in }, onProcesses: { _ in }
    )
    let store = MonitorStore(settingsStore: settings, history: history, scheduler: scheduler, defaults: defaults)
    store.announceLiveData(false)
    var storeChanges = 0, sessionChanges = 0, feedChanges = 0
    let observers = [
        store.objectWillChange.sink { storeChanges += 1 },
        store.environment.agentsModel.live.objectWillChange.sink { sessionChanges += 1 },
        store.activityFeed.objectWillChange.sink { feedChanges += 1 },
    ]
    defer { observers.forEach { $0.cancel() } }

    store.receive(obsSnapshot([obsProcess(10)], at: 1_000))
    store.receive(obsSnapshot([obsProcess(10), obsProcess(11)], at: 1_030))
    store.receive(NetworkPortSnapshot(timestamp: Date(timeIntervalSince1970: 1_030), ports: [], connections: [], warning: nil))
    store.activityFeed.receive([obsEvent(at: 1_030)])
    #expect(storeChanges == 0 && sessionChanges == 0 && feedChanges == 0)
    #expect(store.processes?.timestamp == Date(timeIntervalSince1970: 1_030), "values stay current while hidden")
    #expect(store.recentProcessPoints[obsProcess(10).id]?.count == 2)
    #expect(store.activityFeed.recentEvents.count == 1)

    store.announceLiveData(true)
    #expect(storeChanges == 1 && sessionChanges == 1 && feedChanges == 1, "one update for everything held back")
    store.receive(obsSnapshot([obsProcess(10)], at: 1_060))
    #expect(storeChanges > 1 && sessionChanges > 1)
}
