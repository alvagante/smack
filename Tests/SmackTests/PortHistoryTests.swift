import Foundation
import Testing
@testable import Smack
import SmackIPC

private func listener(_ kind: ActivityEventKind, at time: Double, port: String = "3000", pid: String = "10",
                      address: String = "TCP 127.0.0.1:3000", name: String = "node") -> ActivityEvent {
    .make(kind: kind, timestamp: Date(timeIntervalSince1970: time), subject: address, processName: name,
          severity: .info, details: ["pid": pid, "port": port, "scope": "localhost"], dedupe: "\(pid)|\(address)")
}

private func live(pid: Int32 = 10, port: UInt16 = 3000, address: String = "127.0.0.1:3000") -> ListeningPort {
    ListeningPort(id: "\(pid)-\(address)", pid: pid, descriptor: 3, processName: "node", userName: nil,
                  protocolName: "TCP", localAddress: address, host: "127.0.0.1", port: port, clients: [])
}

@Test func portHistoryPairsOpenAndCloseNewestFirst() {
    let rows = PortHistory.intervals(port: 3000, events: [
        listener(.listenerClosed, at: 400, pid: "11"), listener(.listenerOpened, at: 100),
        listener(.listenerOpened, at: 300, pid: "11"), listener(.listenerClosed, at: 200),
    ], live: [])
    #expect(rows.map(\.pid) == ["11", "10"])
    #expect(rows.map(\.start) == [Date(timeIntervalSince1970: 300), Date(timeIntervalSince1970: 100)])
    #expect(rows.map(\.end) == [.closed(Date(timeIntervalSince1970: 400)), .closed(Date(timeIntervalSince1970: 200))])
}

@Test func portHistoryKeepsOverlappingListenersApart() {
    let rows = PortHistory.intervals(port: 3000, events: [
        listener(.listenerOpened, at: 100), listener(.listenerOpened, at: 150, address: "TCP [::1]:3000"),
        listener(.listenerClosed, at: 200), listener(.listenerClosed, at: 300, address: "TCP [::1]:3000"),
    ], live: [])
    #expect(rows.map(\.address) == ["TCP [::1]:3000", "TCP 127.0.0.1:3000"])
    #expect(rows.map(\.start) == [Date(timeIntervalSince1970: 150), Date(timeIntervalSince1970: 100)])
}

@Test func portHistoryMarksMissingEnds() {
    let closedOnly = PortHistory.intervals(port: 3000, events: [listener(.listenerClosed, at: 100)], live: [])
    #expect(closedOnly.first?.start == nil)
    // Open without a close: still open only when the live snapshot has the same listener.
    let opened = [listener(.listenerOpened, at: 100)]
    #expect(PortHistory.intervals(port: 3000, events: opened, live: [live()]).map(\.end) == [.stillOpen])
    #expect(PortHistory.intervals(port: 3000, events: opened, live: [live(pid: 99)]).map(\.pid) == ["99", "10"])
    #expect(PortHistory.intervals(port: 3000, events: opened, live: nil).map(\.end) == [.unknown])
    // Reopened without a close in between: the earlier end is unknown.
    let twice = PortHistory.intervals(port: 3000, events: [listener(.listenerOpened, at: 100), listener(.listenerOpened, at: 200)], live: [live()])
    #expect(twice.map(\.end) == [.stillOpen, .unknown])
    // A listener older than every event has no opening.
    let unrecorded = PortHistory.intervals(port: 3000, events: [], live: [live()])
    #expect(unrecorded.map(\.start) == [nil])
    #expect(unrecorded.map(\.end) == [.stillOpen])
}

@Test func portHistoryMatchesThePortExactly() {
    let rows = PortHistory.intervals(port: 300, events: [
        listener(.listenerOpened, at: 100), listener(.listenerOpened, at: 100, port: "300", address: "TCP *:300"),
    ], live: [live()])
    #expect(rows.map(\.address) == ["TCP *:300"])
    #expect(PortHistory.searchTerm(port: 300) == "\"port\":\"300\"")
    #expect(ActivityEvent.encodeDetails(["pid": "3000", "port": "300"]).contains(PortHistory.searchTerm(port: 300)))
    #expect(!ActivityEvent.encodeDetails(["pid": "300", "port": "3000"]).contains(PortHistory.searchTerm(port: 300)))
}

@Test func portHistoryRecordsSayWhatIsNotKnown() {
    let coverage = Date(timeIntervalSince1970: 50)
    let rows = PortHistory.records(PortHistory.intervals(port: 3000, events: [listener(.listenerClosed, at: 100)], live: []),
                                   port: 3000, coverageStart: coverage, limit: 10)
    #expect(rows.first?.fields["from"] == "before \(coverage.ISO8601Format())")
    #expect(rows.first?.fields["until"] == Date(timeIntervalSince1970: 100).ISO8601Format())
    let many = (0..<5).map { listener(.listenerOpened, at: Double($0), pid: "\($0)") }
    let bounded = PortHistory.records(PortHistory.intervals(port: 3000, events: many, live: nil), port: 3000, coverageStart: coverage, limit: 2)
    #expect(bounded.map { $0.fields["pid"] } == ["4", "3"])
    #expect(bounded.first?.fields["until"] == "end unknown")
}

@Test func portHistoryRequestFieldIsForWhoOnly() throws {
    var request = ControlRequest(op: "who", port: 3000)
    request.history = true
    #expect(try ControlRequest.decode(JSONEncoder().encode(request)).history == true)
    var other = ControlRequest(op: "ports", port: 3000)
    other.history = true
    #expect(throws: ControlError.self) { try other.validate() }
}

@Test func portHistoryTimelineLinkFiltersListenerEvents() {
    let link = DeepLinkParser.parse(PortHistory.timelineURL(port: 3000))
    #expect(link.route == .timeline)
    #expect(link.filters.search == "3000")
    #expect(link.filters.timelineKinds == [.listenerOpened, .listenerClosed])
    #expect(link.filters.timelineInterval == TimeInterval(604_800))
}

#if !SMACK_APP_STORE
@Test func portHistoryCLIExplainsAnOlderApp() async throws {
    let root = URL(fileURLWithPath: "/tmp/smack-ph-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let socket = root.appendingPathComponent("c.sock").path
    let server = try ControlServer(paths: [socket]) { request in
        // Port 1 plays an app that does not know the history field.
        if request.port == 1 { return ControlResponse(error: .invalidRequest) }
        return ControlResponse(records: [ControlRecord(id: "a", title: "node", fields: ["until": request.history == true ? "still open" : ""])])
    }
    defer { server.stop() }
    let executable = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/debug/SmackCLI")
    guard FileManager.default.isExecutableFile(atPath: executable.path) else { return }
    func run(_ arguments: [String]) async -> CommandRunner.Result {
        await CommandRunner.run(executable.path, arguments + ["--socket", socket], timeout: 3, outputLimit: 65_536)
    }
    let ok = await run(["who", "3000", "--history", "--format", "tsv"])
    #expect(ok.status == 0)
    #expect(ok.output.contains("coverageStart"))
    #expect(ok.output.contains("still open"))
    let old = await run(["who", "1", "--history"])
    #expect(old.status == 1)
    #expect(old.error.contains("update Smack"))
    #expect(await run(["ports", "--history"]).status == 2)
}
#endif
