import Foundation
import Testing
@testable import Smack

@Test func turnedOffAgentsAreLeftOutOfSessionTracking() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = try HistoryRepository(databaseURL: directory.appendingPathComponent("history.sqlite"))
    var settings = CollectionSettings()
    settings.devTools.excludedAgents = ["claude"]
    let client = PrivilegedSamplingClient()
    let scheduler = CollectionScheduler(
        systemCollector: SystemCollector(),
        processCollector: ProcessSnapshotService(local: ProcessCollector(), privileged: client),
        inventoryCollector: InventoryCollector(privileged: client),
        networkPortCollector: NetworkPortCollector(privileged: client),
        history: history, settings: settings,
        onSystem: { _ in }, onProcesses: { _ in }
    )
    #expect(await !scheduler.trackedAgentIDs.contains("claude"))
    #expect(await scheduler.trackedAgentIDs.contains("codex"))

    settings.devTools.excludedAgents = ["codex"]
    await scheduler.updateFeatureSettings(settings)
    #expect(await scheduler.trackedAgentIDs.contains("claude"))
    #expect(await !scheduler.trackedAgentIDs.contains("codex"))
}

@Test @MainActor func turnedOffAgentsHaveNoSavedSessions() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = home.appendingPathComponent(".claude/projects/-repo")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try Data("{\"cwd\":\"/repo\",\"timestamp\":\"2026-01-01T00:00:00Z\"}\n".utf8)
        .write(to: folder.appendingPathComponent("session.jsonl"))
    let catalog = TranscriptCatalog(home: home, agents: ["claude"])
    let all = TranscriptHistoryModel(catalog: catalog)
    let project = ProjectTranscriptHistory(catalog: catalog)
    await all.load(maxAge: 60)
    await project.load(root: "/repo", maxAge: 60)
    #expect(all.result.items.count == 1)
    #expect(project.results["/repo"]?.items.count == 1)

    all.exclude(["claude"])
    project.exclude(["claude"])
    #expect(all.result.items.isEmpty)
    #expect(project.results.isEmpty)
    await all.load(maxAge: 60)
    await project.load(root: "/repo", maxAge: 60)
    #expect(all.result.items.isEmpty)
    #expect(project.results["/repo"]?.items.isEmpty == true)

    all.exclude([])
    await all.load(maxAge: 60)
    #expect(all.result.items.count == 1)
}

@Test @MainActor func agentSettingsReachTheSavedSessionModels() {
    let model = AgentMonitor()
    model.configure(excluded: ["codex"], customFolders: [], cache: .standard)
    #expect(model.transcripts.excluded == ["codex"])
    #expect(model.projectTranscripts.excluded == ["codex"])
}

@Test func turnedOffAgentTranscriptsAreNotReplayed() {
    var settings = DevToolsSettings()
    settings.excludedAgents = ["codex"]
    #expect(settings.readsTranscripts(of: "claude"))
    #expect(!settings.readsTranscripts(of: "codex"))
    settings.readSessionTranscripts = false
    #expect(!settings.readsTranscripts(of: "claude"))
}

@Test func nestedSessionNetworkRatesRollUpIntoTheParent() async {
    let tracker = AgentSessionTracker(mcp: McpConfigReader(home: URL(fileURLWithPath: "/nonexistent")),
        arguments: { _ in nil }, directory: { _ in nil })
    var outer = obsProcess(10, parent: nil, name: "claude")
    outer.networkThroughput = ProcessNetworkThroughput(receiveRate: 100, sendRate: 10)
    var inner = obsProcess(11, parent: 10, name: "codex")
    inner.networkThroughput = ProcessNetworkThroughput(receiveRate: 20, sendRate: 2)
    let result = await tracker.update(obsSnapshot([outer, inner], at: 1000))
    let parent = result.sessions.first { $0.root.pid == 10 }
    #expect(parent?.totals.networkReceive == 120)
    #expect(parent?.totals.networkSend == 12)
}
