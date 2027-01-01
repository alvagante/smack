import Foundation

@MainActor
final class DockerMonitor: ObservableObject {
    @Published private(set) var installed = false
    @Published private(set) var snapshot: DockerSnapshot?
    @Published private(set) var loading = false
    @Published var query = ""
    @Published private(set) var busy = false
    @Published private(set) var operation: DockerContainerOperation?
    @Published private(set) var operationOutput = ""
    @Published private(set) var operationFailed = false
    /// Pages on screen that asked for details (the Docker page, a Project's Docker tab). Counted, because the page
    /// that appears next can ask before the one leaving releases.
    private var detailRequests = 0
    var detailsWanted: Bool { detailRequests > 0 }
    var section = DockerSection.containers

    /// A page showing Docker details appeared; balance every call with `releaseDetails()`.
    func requestDetails(_ section: DockerSection) {
        detailRequests += 1
        self.section = section
    }

    func releaseDetails() { detailRequests = max(0, detailRequests - 1) }
    private var detailDates: [DockerSection: Date] = [:]
    private var source = ""

    private func sourceKey(_ executable: String) -> String {
        let env = ProcessInfo.processInfo.environment
        let config = (env["DOCKER_CONFIG"] ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".docker").path) + "/config.json"
        let attributes = try? FileManager.default.attributesOfItem(atPath: config)
        return "\(executable):\(env["DOCKER_HOST"] ?? ""):\(env["DOCKER_CONTEXT"] ?? ""):\(attributes?[.modificationDate] ?? "")"
    }
    private var task: Task<Void, Never>?
    private let collector: DockerCollector
    private let locate: () -> String?
    private var visible = false
    /// Auto-refresh period while visible; 0 refreshes once on open and then only on request.
    private(set) var refreshSeconds = 15
    private(set) var liveStats = true
    private(set) var cache = InventoryCachePreset.standard

    /// Applies the Docker settings; a new refresh period restarts the loop if the panel is open.
    func configure(refreshSeconds: Int, liveStats: Bool, cache: InventoryCachePreset) {
        let restart = refreshSeconds != self.refreshSeconds
        self.refreshSeconds = refreshSeconds
        self.cache = cache
        if liveStats != self.liveStats {
            self.liveStats = liveStats
            if !liveStats, var current = snapshot { current.stats = []; snapshot = current }
        }
        if restart && visible { setVisible(true, force: true) }
    }

    init(collector: DockerCollector = DockerCollector(), locate: @escaping () -> String? = DockerCollector.executable) {
        self.collector = collector
        self.locate = locate
    }

    func setVisible(_ visible: Bool, force: Bool = false) {
        guard force || visible != self.visible else { return }
        self.visible = visible
        task?.cancel()
        guard visible else { return }
        let period = refreshSeconds
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh(automatic: true)
                guard period > 0 else { return }
                do { try await Task.sleep(for: .seconds(period)) } catch { return }
            }
        }
    }

    func showDetails() async {
        while loading || busy {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        if let executable = locate(), sourceKey(executable) == source,
           let date = detailDates[section], Date().timeIntervalSince(date) < (section == .storage ? cache.slowInventory : cache.dockerInventory) { return }
        await refresh()
    }

    func refresh(automatic: Bool = false) async {
        guard !loading, !busy else { return }
        let executable = locate()
        installed = executable != nil
        guard let executable else { snapshot = nil; return }
        loading = true
        defer { loading = false }
        let key = sourceKey(executable)
        if key != source { snapshot = nil; detailDates = [:]; source = key }
        let requested = section
        let age = detailDates[requested].map { Date().timeIntervalSince($0) } ?? .infinity
        // Storage is explicit-only. Inventory sections retry at most once per cache lifetime while selected.
        let wantsDetails = detailsWanted && (!automatic || (requested != .storage && (requested == .containers || age >= cache.dockerInventory)))
        var value = await collector.collect(executable: executable, details: wantsDetails, section: requested, stats: liveStats)
        guard !Task.isCancelled else { return }
        guard key == sourceKey(executable) else { snapshot = nil; detailDates = [:]; return }
        if value.engine != nil {
            if wantsDetails { detailDates[requested] = Date() }
            value.stats = wantsDetails && requested == .containers ? value.stats : liveStats ? snapshot?.stats ?? [] : []
            if requested != .storage || !wantsDetails { value.disk = snapshot?.disk }
            if requested != .images || !wantsDetails { value.images = snapshot?.images }
            if requested != .volumes || !wantsDetails { value.volumes = snapshot?.volumes }
            if requested != .networks || !wantsDetails { value.networks = snapshot?.networks }
        } else { detailDates = [:] }
        snapshot = value
    }
    func inspect(_ target: DockerInspectionTarget) async throws -> String {
        while loading || busy { try await Task.sleep(for: .milliseconds(50)) }
        try Task.checkCancellation()
        loading = true
        defer { loading = false }
        guard let executable = locate() else { throw DockerCollectionError(message: "Docker CLI unavailable.") }
        return try await collector.inspect(executable: executable, target: target)
    }

    func dismissOperation() {
        guard !busy else { return }
        operation = nil
        operationOutput = ""
    }

    func perform(_ value: DockerContainerOperation) async {
        // A periodic collection may begin while the confirmation dialog is open.
        while loading && !busy {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !busy, !Task.isCancelled else { return }
        operation = value
        operationOutput = ""
        operationFailed = false
        guard let current = snapshot?.containers?.first(where: { $0.id == value.container.id }),
              value.action.isAvailable(for: current) else {
            operationFailed = true
            operationOutput = "This action is no longer available for this container. Refresh its state and try again."
            return
        }
        guard let executable = locate() else {
            operationFailed = true
            operationOutput = "Docker CLI unavailable."
            return
        }
        guard sourceKey(executable) == source else {
            operationFailed = true
            operationOutput = "Docker context changed. Refresh its state and try again."
            return
        }
        busy = true
        do {
            let output = try DockerCollector.checked(await collector.run(executable, value.arguments))
            operationOutput = output.isEmpty ? "Completed successfully." : output
        } catch {
            operationFailed = true
            operationOutput = error.localizedDescription
        }
        busy = false
        detailDates = [:]
        snapshot = nil
        await refresh()
    }

}
