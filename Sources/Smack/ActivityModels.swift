import CryptoKit
import Foundation

enum ActivityEventKind: String, Codable, CaseIterable, Sendable {
    case agentSessionStarted, agentSessionEnded
    case processStarted, processExited
    case listenerOpened, listenerClosed
    case connectionOpened, connectionClosed
    case startupItemAdded, startupItemRemoved, startupItemChanged
    case volumeMounted, volumeUnmounted
    case networkInterfaceUp, networkInterfaceDown, networkAddressChanged
    case systemSleep, systemWake
    case powerSourceChanged
    case thermalPressureChanged
    case memoryPressureChanged
    case systemLog, diagnosticReport, fileLog

    case alertFired, postureChanged, persistenceFileChanged, driftDetected

    enum Group: String, CaseIterable, Sendable {
        case agents = "Agents"
        case processes = "Processes"
        case network = "Network"
        case startup = "Startup"
        case system = "System"
        case alerts = "Alerts"
        case security = "Security"
    }

    var group: Group {
        switch self {
        case .agentSessionStarted, .agentSessionEnded: .agents
        case .alertFired: .alerts
        case .postureChanged, .persistenceFileChanged, .driftDetected: .security
        case .processStarted, .processExited: .processes
        case .listenerOpened, .listenerClosed, .connectionOpened, .connectionClosed,
             .networkInterfaceUp, .networkInterfaceDown, .networkAddressChanged: .network
        case .startupItemAdded, .startupItemRemoved, .startupItemChanged: .startup
        case .volumeMounted, .volumeUnmounted, .systemSleep, .systemWake, .powerSourceChanged,
             .thermalPressureChanged, .memoryPressureChanged, .systemLog, .diagnosticReport, .fileLog: .system
        }
    }

    var title: String {
        switch self {
        case .agentSessionStarted: "Agent session started"
        case .agentSessionEnded: "Agent session ended"
        case .alertFired: "Alert fired"
        case .driftDetected: "Baseline drift detected"
        case .postureChanged: "Security posture changed"
        case .persistenceFileChanged: "Persistence file changed"
        case .processStarted: "Process started"
        case .processExited: "Process exited"
        case .listenerOpened: "Listener opened"
        case .listenerClosed: "Listener closed"
        case .connectionOpened: "Connection opened"
        case .connectionClosed: "Connection closed"
        case .startupItemAdded: "Startup item added"
        case .startupItemRemoved: "Startup item removed"
        case .startupItemChanged: "Startup item changed"
        case .volumeMounted: "Volume mounted"
        case .volumeUnmounted: "Volume unmounted"
        case .networkInterfaceUp: "Interface up"
        case .networkInterfaceDown: "Interface down"
        case .networkAddressChanged: "Address changed"
        case .systemSleep: "Sleep"
        case .systemWake: "Wake"
        case .powerSourceChanged: "Power source changed"
        case .thermalPressureChanged: "Thermal pressure changed"
        case .memoryPressureChanged: "Memory pressure changed"
        case .systemLog: "Unified log"
        case .diagnosticReport: "Diagnostic report"
        case .fileLog: "Log file"
        }
    }

    var systemImage: String {
        switch self {
        case .agentSessionStarted, .agentSessionEnded: "sparkles"
        case .alertFired: "bell.badge"
        case .driftDetected: "arrow.triangle.branch"
        case .postureChanged: "shield.lefthalf.filled"
        case .persistenceFileChanged: "doc.badge.gearshape"
        case .processStarted: "play.circle"
        case .processExited: "stop.circle"
        case .listenerOpened, .listenerClosed: "cable.connector"
        case .connectionOpened, .connectionClosed: "point.3.connected.trianglepath.dotted"
        case .startupItemAdded, .startupItemRemoved, .startupItemChanged: "power.circle"
        case .volumeMounted, .volumeUnmounted: "externaldrive"
        case .networkInterfaceUp, .networkInterfaceDown, .networkAddressChanged: "network"
        case .systemSleep: "moon.zzz"
        case .systemWake: "sun.max"
        case .powerSourceChanged: "powerplug"
        case .thermalPressureChanged: "thermometer.medium"
        case .memoryPressureChanged: "memorychip"
        case .systemLog: "text.alignleft"
        case .diagnosticReport: "doc.text.magnifyingglass"
        case .fileLog: "doc.text"
        }
    }
}

enum ActivityEventSeverity: String, Codable, Sendable {
    case info, notice, warning

    var rank: Int {
        switch self {
        case .info: 0
        case .notice: 1
        case .warning: 2
        }
    }
}

struct ActivityEvent: Identifiable, Sendable, Equatable {
    var id: String
    var timestamp: Date
    var kind: ActivityEventKind
    var subject: String
    var processID: String?
    var processName: String?
    var severity: ActivityEventSeverity
    var details: [String: String]

    /// Deterministic identity, so replaying the same observation is idempotent while the same subject can
    /// produce a new event at a different second. `dedupe` is a short stable string chosen per kind.
    /// The zero-padded second comes first so ids sort by time: the id is the events table's key, and a hash-only id
    /// put every insert, and every prune at the row cap, on a random index page. 128 bits of the digest follow.
    static func makeID(kind: ActivityEventKind, subject: String, processID: String?, timestamp: Date, dedupe: String) -> String {
        let second = Int(timestamp.timeIntervalSince1970)
        let seed = "\(kind.rawValue)|\(subject)|\(processID ?? "-")|\(second)|\(dedupe)"
        let digest = SHA256.hash(data: Data(seed.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return String(format: "%010d-", max(0, second)) + digest
    }

    static func make(
        kind: ActivityEventKind,
        timestamp: Date,
        subject: String,
        processID: String? = nil,
        processName: String? = nil,
        severity: ActivityEventSeverity,
        details: [String: String] = [:],
        dedupe: String = ""
    ) -> ActivityEvent {
        ActivityEvent(
            id: makeID(kind: kind, subject: subject, processID: processID, timestamp: timestamp, dedupe: dedupe),
            timestamp: timestamp,
            kind: kind,
            subject: subject,
            processID: processID,
            processName: processName,
            severity: severity,
            details: details
        )
    }

    static func encodeDetails(_ details: [String: String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(details)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// A malformed payload decodes to an empty dictionary instead of failing the read.
    static func decodeDetails(_ text: String) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(text.utf8))) ?? [:]
    }

    /// One line for list rows and search; details are shown in a stable key order.
    var detailSummary: String {
        details.keys.sorted().compactMap { key in details[key].map { "\(key): \($0)" } }.joined(separator: " · ")
    }

    func matches(search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return subject.localizedCaseInsensitiveContains(query)
            || (processName?.localizedCaseInsensitiveContains(query) ?? false)
            || details.values.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
