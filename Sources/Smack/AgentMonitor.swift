import Foundation

@MainActor
final class AgentMonitor: ObservableObject {
    let live = AgentSessionsModel()
    /// Past Agent Session transcripts for the History list, kept for the Inventory Cache period.
    let transcripts = TranscriptHistoryModel()
    /// Saved sessions of individual Projects, looked up only while a Project's Agent sessions section is open.
    let projectTranscripts = ProjectTranscriptHistory()
    /// Read without observing; views that show sessions observe `live`.
    var sessions: [AgentSession] {
        get { live.sessions }
        set { live.receive(newValue, at: Date()) }
    }
    @Published private(set) var snapshot: AgentSnapshot?
    @Published private(set) var loading = false
    private let collector: AgentCollector
    private var task: Task<Void, Never>?
    /// From settings: catalog agents left out, and extra folders browsed as custom agents.
    private(set) var excluded: Set<String> = []
    private(set) var customFolders: [String] = []
    var cache = InventoryCachePreset.standard
    private var rerun = false

    /// Applies agent settings; a change rediscovers only if discovery has already run.
    func configure(excluded: [String], customFolders: [String], cache: InventoryCachePreset) {
        self.cache = cache
        let excluded = Set(excluded)
        transcripts.exclude(excluded)
        projectTranscripts.exclude(excluded)
        guard excluded != self.excluded || customFolders != self.customFolders else { return }
        self.excluded = excluded
        self.customFolders = customFolders
        guard snapshot != nil || loading else { return }
        Task { await refresh() }
    }

    var definitions: [AgentDefinition] {
        AgentDefinition.catalog.filter { !excluded.contains($0.id) } + customFolders.map(AgentDefinition.custom)
    }

    init(collector: AgentCollector = AgentCollector()) { self.collector = collector }

    func receive(_ sessions: [AgentSession], at date: Date) { live.receive(sessions, at: date) }

    func setVisible(_ visible: Bool) {
        task?.cancel()
        guard visible else { return }
        task = Task { [weak self] in
            guard let self else { return }
            if snapshot == nil || Date().timeIntervalSince(snapshot!.timestamp) > cache.slowInventory { await refresh() }
        }
    }

    func refresh() async {
        // A refresh requested while one runs is queued, so the last exclusions and folders always win.
        guard !loading else { rerun = true; return }
        loading = true
        defer { loading = false }
        repeat {
            rerun = false
            let collector = collector, definitions = definitions
            let worker = Task.detached(priority: .utility) { collector.discover(definitions: definitions) }
            let value = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            snapshot = value
        } while rerun
    }
}
