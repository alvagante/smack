import Foundation

@MainActor
final class ProjectsMonitor: ObservableObject {
    typealias SizeMeasurer = @Sendable (String) async -> UInt64?

    @Published private(set) var snapshot: ProjectDiscovery?
    @Published private(set) var loading = false
    @Published private(set) var inspecting: String?
    @Published private(set) var reports: [String: ProjectGitReport] = [:]
    /// Language files at the root of each opened repository, read with its report and dropped with it.
    @Published private(set) var manifests: [String: [ProjectManifest]] = [:]
    @Published private(set) var folders: [String] = []
    /// Allocated size per repository, measured only when the user asks for it.
    @Published private(set) var sizes: [String: UInt64] = [:]
    /// Repositories whose size was attempted, including ones that came back Unavailable.
    @Published private(set) var measured: Set<String> = []
    @Published private(set) var measuring = false
    /// Git status per repository for the table, read only when the user asks for it.
    @Published private(set) var statuses: [String: ProjectGitReport] = [:]
    @Published private(set) var loadingStatuses = false
    private(set) var depth = 4
    var cache = InventoryCachePreset.standard
    /// Persists folders added from the page; settings then call `configure`, which rescans.
    var onFoldersChanged: (([String]) -> Void)?

    var hasUnmeasuredProjects: Bool {
        snapshot?.projects.contains { !measured.contains($0.root) } ?? false
    }

    var hasUnloadedStatuses: Bool {
        snapshot?.projects.contains { statuses[$0.root] == nil } ?? false
    }

    /// Repositories read at once; each `git status` walks the working tree.
    private static let statusConcurrency = 2

    private let inspector: ProjectGitInspector
    private let manifestReader: ProjectManifestReader
    private let measureSize: SizeMeasurer
    private let discover: @Sendable ([String], Int) async -> ProjectDiscovery
    private var task: Task<Void, Never>?
    private var measurementTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var generation = 0
    private var rerun = false
    private var reportOrder: [String] = []

    init(collector: ProjectCollector = ProjectCollector(), inspector: ProjectGitInspector = ProjectGitInspector(),
         manifestReader: ProjectManifestReader = ProjectManifestReader(),
         measureSize: @escaping SizeMeasurer = { root in
             let worker = Task.detached(priority: .utility) { () -> UInt64? in
                 let url = URL(fileURLWithPath: root)
                 if let size = DirectorySize.spotlight(url) { return size }
                 return DirectorySize.allocated(of: url, entryLimit: 50_000, timeLimit: 1.5)
             }
             return await withTaskCancellationHandler {
                 await worker.value
             } onCancel: {
                 worker.cancel()
             }
         },
         discover: (@Sendable ([String], Int) async -> ProjectDiscovery)? = nil) {
        self.inspector = inspector
        self.manifestReader = manifestReader
        self.measureSize = measureSize
        self.discover = discover ?? { folders, depth in
            let worker = Task.detached(priority: .utility) { collector.discover(folders: folders, depth: depth) }
            return await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
    }

    func project(root: String) -> ProjectRecord? {
        snapshot?.projects.first { $0.root == root }
    }

    /// Applies saved Project folders and scan depth; a change rescans only if discovery has already run.
    func configure(folders: [String], depth: Int, cache: InventoryCachePreset) {
        self.cache = cache
        guard folders != self.folders || depth != self.depth else { return }
        cancelMeasuring()
        cancelStatusLoading()
        self.folders = folders
        self.depth = depth
        guard snapshot != nil || loading else { return }
        Task { await refresh() }
    }

    func setVisible(_ visible: Bool) {
        task?.cancel()
        guard visible else { cancelMeasuring(); cancelStatusLoading(); return }
        task = Task { [weak self] in
            guard let self else { return }
            if snapshot == nil || Date().timeIntervalSince(snapshot!.timestamp) > cache.slowInventory { await refresh() }
        }
    }

    func addFolder(_ path: String) async {
        guard path.hasPrefix("/"), !folders.contains(path) else { return }
        if let onFoldersChanged {
            onFoldersChanged(folders + [path])
        } else {
            folders.append(path)
            await refresh()
        }
    }

    /// A refresh requested while one runs is queued, so the last folders and depth always win.
    func refresh() async {
        guard !loading else { rerun = true; return }
        cancelMeasuring()
        cancelStatusLoading()
        loading = true
        defer { loading = false }
        repeat {
            rerun = false
            generation += 1
            let value = await discover(folders, depth)
            guard !Task.isCancelled else { return }
            snapshot = value
            reports = [:]
            manifests = [:]
            reportOrder = []
            statuses = [:]
            let roots = Set(value.projects.map(\.root))
            sizes = sizes.filter { roots.contains($0.key) }
            measured.formIntersection(roots)
        } while rerun
    }

    /// Walks the discovered repositories in order, publishing each result so a long list shows progress.
    func measureSizes() async {
        guard !measuring, let projects = snapshot?.projects else { return }
        measuring = true
        defer { measuring = false }
        for project in projects {
            if Task.isCancelled { return }
            if measured.contains(project.root) { continue }
            let size = await measureSize(project.root)
            guard !Task.isCancelled else { return }
            measured.insert(project.root)
            if let size { sizes[project.root] = size }
        }
    }

    func startMeasuring() {
        guard !measuring else { return }
        measurementTask = Task { [weak self] in await self?.measureSizes() }
    }

    func cancelMeasuring() {
        measurementTask?.cancel()
        measurementTask = nil
    }

    /// Reads `git status` for every repository not yet read, two at a time, publishing each result as it lands.
    func loadStatuses() async {
        guard !loadingStatuses, let projects = snapshot?.projects else { return }
        loadingStatuses = true
        defer { loadingStatuses = false }
        let started = generation
        let inspector = inspector
        var pending = projects.map(\.root).filter { statuses[$0] == nil }.makeIterator()
        await withTaskGroup(of: (String, ProjectGitReport).self) { group in
            func addNext() {
                guard let root = pending.next() else { return }
                group.addTask { (root, await inspector.status(root: root)) }
            }
            for _ in 0..<Self.statusConcurrency { addNext() }
            while let (root, report) = await group.next() {
                guard !Task.isCancelled, started == generation else { group.cancelAll(); continue }
                statuses[root] = report
                addNext()
            }
        }
    }

    func startLoadingStatuses() {
        guard !loadingStatuses else { return }
        statusTask = Task { [weak self] in await self?.loadStatuses() }
    }

    func cancelStatusLoading() {
        statusTask?.cancel()
        statusTask = nil
    }

    /// Reads deep git state once per project, in memory only, bounded to the recently opened projects.
    func inspect(_ root: String, force: Bool = false) async {
        if !force, reports[root] != nil { return }
        while inspecting != nil {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard !Task.isCancelled, project(root: root) != nil else { return }
        let started = generation
        inspecting = root
        defer { if inspecting == root { inspecting = nil } }
        let value = await inspector.inspect(root: root)
        let reader = manifestReader
        let files = await Task.detached(priority: .utility) { reader.manifests(root: root) }.value
        guard !Task.isCancelled, started == generation, project(root: root) != nil else { return }
        reports[root] = value
        manifests[root] = files
        reportOrder.removeAll { $0 == root }
        reportOrder.append(root)
        while reportOrder.count > 24, let oldest = reportOrder.first {
            reports[oldest] = nil
            manifests[oldest] = nil
            reportOrder.removeFirst()
        }
    }
}
