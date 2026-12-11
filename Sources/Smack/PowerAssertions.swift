import Foundation
#if !SMACK_APP_STORE
import IOKit.pwr_mgt
#endif

/// A claim one process holds against system or display sleep.
struct PowerAssertion: Equatable, Sendable {
    enum Prevents: String, Sendable {
        case systemSleep = "System sleep"
        case displaySleep = "Display sleep"
    }

    var prevents: Prevents
    /// The reason the process gives; nil when it gives none.
    var reason: String?
    /// Nil when macOS does not report it: the start time is not part of the public header.
    var since: Date?
}

struct PowerAssertionGroup: Equatable, Sendable, Identifiable {
    var pid: Int32
    var processName: String
    var assertions: [PowerAssertion]
    var id: Int32 { pid }
}

protocol PowerAssertionReading: Sendable {
    /// Nil when the system could not be asked; empty when nothing keeps the Mac awake.
    func read() -> [PowerAssertionGroup]?
}

enum PowerAssertions {
    private static let prevented: [String: PowerAssertion.Prevents] = [
        "PreventUserIdleSystemSleep": .systemSleep, "PreventSystemSleep": .systemSleep, "NoIdleSleepAssertion": .systemSleep,
        "PreventUserIdleDisplaySleep": .displaySleep, "NoDisplaySleepAssertion": .displaySleep,
    ]

    /// Groups the dictionaries of `IOPMCopyAssertionsByProcess` by process, by name.
    static func groups(_ raw: [Int32: [[String: Any]]]) -> [PowerAssertionGroup] {
        raw.compactMap { pid, entries -> PowerAssertionGroup? in
            let assertions = entries.compactMap { entry -> PowerAssertion? in
                guard let type = entry["AssertType"] as? String, let prevents = prevented[type],
                      (entry["AssertLevel"] as? Int) != 0 else { return nil }
                let reason = [entry["HumanReadableReason"], entry["AssertName"]]
                    .compactMap { $0 as? String }.first { !$0.isEmpty }
                return PowerAssertion(prevents: prevents, reason: reason, since: entry["AssertStartWhen"] as? Date)
            }
            guard !assertions.isEmpty else { return nil }
            let name = entries.compactMap { $0["Process Name"] as? String }.first
            return PowerAssertionGroup(pid: pid, processName: name ?? "Process \(pid)", assertions: assertions)
        }
        .sorted {
            let order = $0.processName.localizedStandardCompare($1.processName)
            return order == .orderedSame ? $0.pid < $1.pid : order == .orderedAscending
        }
    }
}

struct SystemPowerAssertionReader: PowerAssertionReading {
    func read() -> [PowerAssertionGroup]? {
#if SMACK_APP_STORE
        return nil
#else
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess else { return nil }
        // No dictionary at all means no assertions.
        guard let dictionary = raw?.takeRetainedValue() else { return [] }
        guard let byProcess = dictionary as? [NSNumber: [[String: Any]]] else { return nil }
        return PowerAssertions.groups(Dictionary(byProcess.map { ($0.key.int32Value, $0.value) }, uniquingKeysWith: +))
#endif
    }
}

@MainActor
final class PowerAssertionsModel: ObservableObject {
    enum State: Equatable {
        case notRead
        case unavailable
        case loaded([PowerAssertionGroup])
    }

    static let interval = Duration.seconds(5)
    @Published private(set) var state = State.notRead
    private let reader: PowerAssertionReading

    init(reader: PowerAssertionReading = SystemPowerAssertionReader()) {
        self.reader = reader
    }

    /// Reads every `interval` while `visible`, until the calling task is cancelled. Nothing runs while hidden.
    func monitor(visible: Bool, pause: () async throws -> Void = { try await Task.sleep(for: PowerAssertionsModel.interval) }) async {
        guard visible else { return }
        while !Task.isCancelled {
            let next = reader.read().map(State.loaded) ?? .unavailable
            if next != state { state = next }
            do { try await pause() } catch { return }
        }
    }
}
