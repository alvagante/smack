import Foundation
import Testing
@testable import Smack

private func tracker() -> AgentSessionTracker {
    AgentSessionTracker(mcp: McpConfigReader(home: URL(fileURLWithPath: "/nonexistent")), arguments: { _ in nil }, directory: { _ in nil })
}

private func process(_ pid: Int32, parent: Int32? = nil, name: String, cpu: Double = 0, memory: UInt64 = 0,
                     read: Double = 0, write: Double = 0, start: Double = 1) -> ProcessMetrics {
    var value = obsProcess(pid, parent: parent, name: name, start: start, cpu: cpu)
    value.memoryBytes = memory; value.diskReadRate = read; value.diskWriteRate = write
    return value
}

@Test func sessionFootprintIntegratesSamplesAndKeepsThePeak() async throws {
    let tracker = tracker()
    _ = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 50, memory: 100)], at: 1000))
    _ = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 50, memory: 900, read: 10, write: 20)], at: 1010))
    let result = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 200, memory: 200, read: 1, write: 2)], at: 1020))
    let footprint = try #require(result.sessions.first?.footprint)
    #expect(footprint.cpuSeconds == 25)
    #expect(footprint.peakMemoryBytes == 900)
    #expect(footprint.bytesRead == 110)
    #expect(footprint.bytesWritten == 220)
    #expect(footprint.observedSeconds == 20)
}

@Test func sessionFootprintCapsASleepGapAndTheSessionAge() async throws {
    let tracker = tracker()
    _ = await tracker.update(obsSnapshot([process(99, name: "idle")], at: 1000))
    // Started 5 seconds before this sample: only those count, not the whole interval.
    _ = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 100, start: 1095)], at: 1100))
    var result = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 100, start: 1095)], at: 30_000))
    #expect(result.sessions.first?.footprint.observedSeconds == TimeInterval(305))
    #expect(result.sessions.first?.footprint.cpuSeconds == 305)
    result = await tracker.update(obsSnapshot([process(10, name: "claude", cpu: 100, start: 1095)], at: 30_010))
    #expect(result.sessions.first?.footprint.observedSeconds == TimeInterval(315))
}

@Test func sessionFootprintOfAParentIncludesItsNestedSession() async throws {
    let tracker = tracker()
    let processes = [process(10, name: "claude", cpu: 10, memory: 100), process(11, parent: 10, name: "codex", cpu: 30, memory: 50)]
    _ = await tracker.update(obsSnapshot(processes, at: 1000))
    let result = await tracker.update(obsSnapshot(processes, at: 1100))
    #expect(result.sessions.first { $0.root.pid == 10 }?.footprint.cpuSeconds == 40)
    #expect(result.sessions.first { $0.root.pid == 10 }?.footprint.peakMemoryBytes == 150)
    #expect(result.sessions.first { $0.root.pid == 11 }?.footprint.cpuSeconds == 30)
}

@Test func sessionFootprintIsWrittenToTheEndEvent() async throws {
    let tracker = tracker()
    let agent = process(10, name: "claude", cpu: 100, memory: 2048, read: 3, write: 4)
    let idle = process(99, name: "idle")
    _ = await tracker.update(obsSnapshot([agent, idle], at: 1000))
    _ = await tracker.update(obsSnapshot([agent, idle], at: 1010))
    let ended = await tracker.update(obsSnapshot([idle], at: 1020))
    let details = try #require(ended.events.first { $0.kind == .agentSessionEnded }?.details)
    #expect(SessionFootprint(details: details) == SessionFootprint(cpuSeconds: 10, peakMemoryBytes: 2048,
        bytesRead: 30, bytesWritten: 40, observedSeconds: 10))
    #expect(ActivityEvent.encodeDetails(details).utf8.count < 400)
}

@Test func sessionFootprintWithoutFiguresIsUnavailable() async throws {
    // Events written before footprints existed, and sessions seen only once, carry no figures.
    #expect(SessionFootprint(details: ["agentID": "claude", "pid": "10"]) == nil)
    let tracker = tracker()
    let idle = process(99, name: "idle")
    _ = await tracker.update(obsSnapshot([process(10, name: "claude"), idle], at: 1000))
    let ended = await tracker.update(obsSnapshot([idle], at: 1010))
    let details = try #require(ended.events.first { $0.kind == .agentSessionEnded }?.details)
    #expect(SessionFootprint(details: details) == nil)
}
