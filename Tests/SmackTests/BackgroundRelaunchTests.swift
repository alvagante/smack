import Foundation
import Testing
@testable import Smack

@Test func relaunchHandoffIsReadOnceAndOnlyWhenFresh() throws {
    let directory = try obsTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = RelaunchHandoff.file(in: directory)
    let saved = Date(timeIntervalSince1970: 1_000)
    let session = AgentSession(agentID: "claude", root: ProcessIdentity(pid: 10, startTime: saved), startedAt: saved)
    let handoff = RelaunchHandoff(savedAt: saved, route: .resource(.memory), agentSessions: [session])

    #expect(RelaunchHandoff.take(from: file, now: saved) == nil)
    try handoff.save(to: file)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    let taken = try #require(RelaunchHandoff.take(from: file, now: saved.addingTimeInterval(3)))
    #expect(taken.route == .resource(.memory) && taken.agentSessions.map(\.id) == [session.id])
    #expect(RelaunchHandoff.take(from: file, now: saved.addingTimeInterval(3)) == nil)

    try handoff.save(to: file)
    #expect(RelaunchHandoff.take(from: file, now: saved.addingTimeInterval(RelaunchHandoff.maximumAge + 1)) == nil)
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test func relaunchPassesThePathAsAnArgument() {
    let arguments = BackgroundRelaunch.arguments(pid: 42, app: URL(fileURLWithPath: "/Apps/A \"b\" $c.app"))
    #expect(arguments.first == "-c" && Array(arguments.suffix(2)) == ["42", "/Apps/A \"b\" $c.app"])
    #expect(!arguments[1].contains("/Apps") && arguments[1].contains("--args --background"))
}

@Test func resumedAgentSessionsKeepTheirFootprintAndReportTheirEnd() async throws {
    func tracker(_ resuming: [AgentSession] = []) -> AgentSessionTracker {
        AgentSessionTracker(resuming: resuming, mcp: McpConfigReader(home: URL(fileURLWithPath: "/nonexistent")),
                            arguments: { _ in nil }, directory: { _ in nil })
    }
    let staying = obsProcess(10, parent: nil, name: "claude", cpu: 50)
    let leaving = obsProcess(11, parent: nil, name: "codex", cpu: 50)
    let other = obsProcess(99, parent: nil)
    let first = tracker()
    _ = await first.update(obsSnapshot([staying, leaving, other], at: 1_000))
    _ = await first.update(obsSnapshot([staying, leaving, other], at: 1_060))

    let second = tracker(await first.handoff())
    let result = await second.update(obsSnapshot([staying, other], at: 1_063))
    #expect(result.events.map(\.kind) == [.agentSessionEnded])
    #expect(result.events.first?.details["footprintObservedSeconds"] == "60")
    let next = await second.update(obsSnapshot([staying, other], at: 1_123))
    #expect(next.events.isEmpty)
    #expect(next.sessions.first { $0.root.pid == 10 }?.footprint.observedSeconds == 120)
}
