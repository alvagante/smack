import Foundation

@MainActor
final class HomebrewMonitor: ObservableObject {
    @Published private(set) var installed = false
    @Published private(set) var snapshot: BrewSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published private(set) var searching = false
    @Published private(set) var results: [BrewPackage] = []
    @Published var operation: BrewOperation?
    @Published var output = ""
    @Published var failed = false
    private var task: Task<Void, Never>?
    private let collector: BrewCollector
    private let locate: () -> String?
    var detailsWanted = false
    var section = BrewSection.installed
    private var source: String?
    private var detailDates: [BrewSection: Date] = [:]
    /// From the Inventory cache setting.
    var cache = InventoryCachePreset.standard

    init(collector: BrewCollector = BrewCollector(), locate: @escaping () -> String? = BrewCollector.executable) {
        self.collector = collector
        self.locate = locate
    }

    func setVisible(_ visible: Bool) {
        task?.cancel()
        guard visible else { return }
        task = Task { [weak self] in
            guard let self else { return }
            // Brew queries are expensive. Cache between panel opens for the inventory cache lifetime.
            if snapshot == nil || Date().timeIntervalSince(snapshot!.timestamp) > cache.slowInventory {
                await refresh(automatic: true)
            }
        }
    }

    func showDetails() async {
        detailsWanted = true
        while loading || busy || searching {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        let current = snapshot
        let cached = section == .services ? current?.services != nil : section == .cleanup ? current?.cleanup != nil && current?.managedBytes != nil : current?.packages != nil
        let date = [.services, .cleanup].contains(section) ? detailDates[section] : current?.timestamp
        if cached, let date, Date().timeIntervalSince(date) < cache.slowInventory, source == locate() { return }
        await refresh()
    }

    func refresh(automatic: Bool = false) async {
        guard !loading, !busy, !searching else { return }
        let executable = locate()
        installed = executable != nil
        guard let executable else { snapshot = nil; return }
        loading = true
        defer { loading = false }
        if source != executable { snapshot = nil; detailDates = [:]; source = executable }
        let requested = section
        var value = await collector.collect(executable: executable, details: detailsWanted && !automatic, section: requested)
        guard !Task.isCancelled else { return }
        if detailsWanted && !automatic { detailDates[requested] = Date() }
        if requested != .services || automatic { value.services = snapshot?.services }
        if requested != .cleanup || automatic { value.cleanup = snapshot?.cleanup; value.managedBytes = snapshot?.managedBytes }
        snapshot = value
    }

    func search(_ query: String, kind: BrewKind) async {
        guard !loading, !busy, !searching, let executable = locate() else { return }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { results = []; return }
        searching = true
        defer { searching = false }
        do { results = try await collector.search(executable: executable, query: query, kind: kind) }
        catch { results = []; output = error.localizedDescription; failed = true; operation = nil }
    }

    func inspect(_ package: BrewPackage, read: BrewPackageRead) async throws -> String {
        while loading || busy || searching {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard let executable = locate() else { throw BrewError(message: "Homebrew CLI unavailable.") }
        loading = true
        defer { loading = false }
        return try await collector.inspect(executable: executable, package: package, read: read)
    }

    func perform(_ action: BrewOperation) async {
        while (loading || searching) && !busy {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard !Task.isCancelled, !busy, let executable = locate() else { return }
        busy = true
        operation = action
        output = ""
        failed = false
        let result = await collector.run(executable, action.arguments)
        do {
            _ = try BrewCollector.checked(result)
            output = result.output + result.error
            if output.isEmpty { output = "Completed successfully." }
        } catch { output = error.localizedDescription; failed = true }
        busy = false
        snapshot = nil
        detailDates = [:]
        await refresh()
    }
}
