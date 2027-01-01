import Foundation

@MainActor
final class DevEnvironmentMonitor: ObservableObject {
    @Published private(set) var snapshot: DevDiscovery?
    @Published private(set) var loading = false
    @Published private(set) var inspecting: String?
    @Published private(set) var inspections: [String: DevInspection] = [:]
    @Published private(set) var folders: [String] = []
    private var task: Task<Void, Never>?
    private var generation = 0
    private var inspectionOrder: [String] = []
    /// Fixed by tests; otherwise read from the Memory budget setting on each inspection.
    private let fixedInspectionBudget: Int?
    private var inspectionBudget: Int { fixedInspectionBudget ?? MemoryBudget.current.withLock { $0 }.devInspectionBytes }

    private func cost(_ value: DevInspection) -> Int {
        value.version.utf8.count + value.reports.reduce(0) { $0 + $1.title.utf8.count + $1.command.utf8.count + $1.output.utf8.count }
    }
    private let collector: DevEnvironmentCollector
    private let discover: @Sendable ([String], Int) async -> DevDiscovery
    /// Project folder scan depth, from settings.
    private(set) var depth = 4
    var cache = InventoryCachePreset.standard
    /// Persists folders added from the page; settings then call `configure`, which rescans.
    var onFoldersChanged: (([String]) -> Void)?
    private var rerun = false

    init(collector: DevEnvironmentCollector = DevEnvironmentCollector(), inspectionBudget: Int? = nil,
         discover: @escaping @Sendable ([String], Int) async -> DevDiscovery = { folders, depth in
             let worker = Task.detached(priority: .utility) { DevEnvironmentCollector.discover(folders: folders, depth: depth) }
             return await withTaskCancellationHandler {
                 await worker.value
             } onCancel: {
                 worker.cancel()
             }
         }) {
        fixedInspectionBudget = inspectionBudget
        self.collector = collector
        self.discover = discover
    }

    func setVisible(_ visible: Bool) {
        task?.cancel()
        guard visible else { return }
        task = Task { [weak self] in
            guard let self else { return }
            if snapshot == nil || Date().timeIntervalSince(snapshot!.timestamp) > cache.slowInventory { await refresh() }
        }
    }

    func addFolder(_ path: String) async {
        guard !folders.contains(path) else { return }
        if let onFoldersChanged {
            onFoldersChanged(folders + [path])
        } else {
            folders.append(path)
            await refresh()
        }
    }

    /// Applies saved project folders and scan depth; a change rescans only if discovery has already run.
    func configure(folders: [String], depth: Int, cache: InventoryCachePreset) {
        self.cache = cache
        guard folders != self.folders || depth != self.depth else { return }
        self.folders = folders
        self.depth = depth
        guard snapshot != nil || loading else { return }
        Task { await refresh() }
    }

    /// A refresh requested while one runs is queued, so the last folders and depth always win.
    func refresh() async {
        guard !loading else { rerun = true; return }
        loading = true
        defer { loading = false }
        repeat {
            rerun = false
            generation += 1
            let value = await discover(folders, depth)
            guard !Task.isCancelled else { return }
            snapshot = value
            inspections = [:]
            inspectionOrder = []
        } while rerun
    }

    func inspect(_ item: DevEnvironment) async {
        if inspections[item.id] != nil {
            inspectionOrder.removeAll { $0 == item.id }
            inspectionOrder.append(item.id)
            return
        }
        while inspecting != nil {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard !Task.isCancelled, inspections[item.id] == nil else { return }
        let started = generation
        inspecting = item.id
        defer { if inspecting == item.id { inspecting = nil } }
        let value = await collector.inspect(item)
        guard !Task.isCancelled else { return }
        guard started == generation else { return }
        guard cost(value) <= inspectionBudget else { return }
        while inspections.values.reduce(0, { $0 + cost($1) }) + cost(value) > inspectionBudget,
              let oldest = inspectionOrder.first {
            inspections[oldest] = nil
            inspectionOrder.removeFirst()
        }
        inspections[item.id] = value
        inspectionOrder.append(item.id)
    }
}
