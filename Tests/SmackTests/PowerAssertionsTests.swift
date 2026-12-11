import Foundation
import Testing
@testable import Smack

@Test func powerAssertionsKeepSleepPreventingOnesAndTolerateMissingKeys() {
    let since = Date(timeIntervalSince1970: 100)
    let groups = PowerAssertions.groups([
        20: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "backup", "Process Name": "backupd",
              "AssertStartWhen": since, "AssertLevel": 255],
             ["AssertType": "NoDisplaySleepAssertion", "HumanReadableReason": "Playing video", "AssertName": "video"]],
        10: [["AssertType": "PreventSystemSleep"]],
        30: [["AssertType": "UserIsActive"], ["AssertName": "no type"],
             ["AssertType": "PreventSystemSleep", "AssertLevel": 0]],
    ])
    #expect(groups.map(\.pid) == [20, 10])
    #expect(groups.map(\.processName) == ["backupd", "Process 10"])
    #expect(groups.first?.assertions.map(\.reason) == ["backup", "Playing video"])
    #expect(groups.first?.assertions.map(\.since) == [since, nil])
    #expect(groups.first?.assertions.map(\.prevents) == [.systemSleep, .displaySleep])
    #expect(groups.last?.assertions.first?.reason == nil)
}

private final class FakeAssertionReader: PowerAssertionReading, @unchecked Sendable {
    var reads = 0
    var result: [PowerAssertionGroup]?
    func read() -> [PowerAssertionGroup]? { reads += 1; return result }
}

@Test @MainActor func powerAssertionsFailureIsUnavailableAndEmptyIsNone() async {
    let reader = FakeAssertionReader()
    let model = PowerAssertionsModel(reader: reader)
    #expect(model.state == .notRead)
    await model.monitor(visible: true) { throw CancellationError() }
    #expect(model.state == .unavailable)
    reader.result = []
    await model.monitor(visible: true) { throw CancellationError() }
    #expect(model.state == .loaded([]))
}
