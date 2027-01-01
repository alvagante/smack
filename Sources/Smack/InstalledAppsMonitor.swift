import AppKit

@MainActor
final class InstalledAppsMonitor: ObservableObject {
    typealias Trash = @MainActor (URL) async throws -> Void
    typealias Running = @MainActor () -> Set<String>

    @Published private(set) var snapshot: InstalledAppsSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var measuring = false
    @Published private(set) var busy = false
    @Published var message: String?
    @Published var failed = false
    private let collector: InstalledAppsCollector
    private let trash: Trash
    private let running: Running
    private var task: Task<Void, Never>?
    private var discoveryWorker: Task<InstalledAppsSnapshot, Never>?
    private var measurementWorker: Task<[String: UInt64], Never>?
    private var sizeCache: [String: (String, UInt64, Date)] = [:]

    init(collector: InstalledAppsCollector = InstalledAppsCollector(),
         trash: @escaping Trash = { url in _ = try await NSWorkspace.shared.recycle([url]) },
         running: @escaping Running = {
             Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
         }) {
        self.collector = collector
        self.trash = trash
        self.running = running
    }

    func setVisible(_ visible: Bool) {
        task?.cancel()
        guard visible else { discoveryWorker?.cancel(); measurementWorker?.cancel(); return }
        task = Task { [weak self] in
            guard let self else { return }
            if snapshot == nil || Date().timeIntervalSince(snapshot!.timestamp) > 300 {
                await refresh()
            }
        }
    }

    func refresh() async {
        guard !loading, !measuring, !busy else { return }
        loading = true
        defer { loading = false; discoveryWorker = nil }
        let collector = collector
        let worker = Task.detached(priority: .utility) { collector.discover() }
        discoveryWorker = worker
        var value = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, !worker.isCancelled else { return }
        sizeCache = sizeCache.filter { path, entry in
            value.apps.contains { $0.path == path && $0.fingerprint == entry.0 } && Date().timeIntervalSince(entry.2) < 300
        }
        for i in value.apps.indices { value.apps[i].sizeBytes = sizeCache[value.apps[i].path]?.1 }
        value.measured = value.apps.allSatisfy { $0.sizeBytes != nil }
        snapshot = value
    }

    func measure() async {
        guard !loading, !measuring, !busy, let apps = snapshot?.apps else { return }
        measuring = true
        defer { measuring = false; measurementWorker = nil }
        let collector = collector
        let worker = Task.detached(priority: .utility) {
            var results: [String: UInt64] = [:]
            for app in apps where app.sizeBytes == nil {
                guard !Task.isCancelled else { break }
                let url = URL(fileURLWithPath: app.path)
                if let size = collector.measure(url), InstalledAppsCollector.fingerprint(url.resolvingSymlinksInPath()) == app.fingerprint {
                    results[app.path] = size
                }
            }
            return results
        }
        measurementWorker = worker
        let results = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, !worker.isCancelled, var value = snapshot else { return }
        for i in value.apps.indices where value.apps[i].sizeBytes == nil {
            let path = value.apps[i].path
            value.apps[i].sizeBytes = results[path]
            value.apps[i].sizeIncomplete = results[path] == nil
            if let size = results[path] { sizeCache[path] = (value.apps[i].fingerprint, size, Date()) }
        }
        value.measured = value.apps.allSatisfy { $0.sizeBytes != nil }
        snapshot = value
    }

    /// Moves the bundles to the Trash so the user can restore them. Running and protected apps are skipped.
    @discardableResult
    func uninstall(_ ids: Set<String>) async -> Set<String> {
        guard !busy, !measuring, let apps = snapshot?.apps.filter({ ids.contains($0.id) }), !apps.isEmpty else { return [] }
        busy = true
        defer { busy = false }
        var removed: Set<String> = []
        var freed: UInt64 = 0
        var problems: [String] = []
        for app in apps {
            if !app.removable { problems.append("\(app.name): protected or an application alias."); continue }
            if running().contains(URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path) {
                problems.append("\(app.name): quit the app first."); continue
            }
            do {
                try await trash(URL(fileURLWithPath: app.path))
                removed.insert(app.id)
                freed &+= app.sizeBytes ?? 0
            } catch { problems.append("\(app.name): \(error.localizedDescription)") }
        }
        snapshot?.apps.removeAll { removed.contains($0.id) }
        var lines: [String] = []
        if !removed.isEmpty {
            let unknownSize = apps.contains { removed.contains($0.id) && $0.sizeBytes == nil }
            let size = unknownSize ? "size unavailable" : Formatting.bytes(freed)
            lines.append("Moved \(removed.count) app\(removed.count == 1 ? "" : "s") to the Trash (\(size)).")
        }
        lines += problems
        message = lines.joined(separator: "\n")
        failed = !problems.isEmpty
        return removed
    }
}
