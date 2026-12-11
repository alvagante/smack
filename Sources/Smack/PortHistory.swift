import Foundation
import SmackIPC

/// One stretch during which a process listened on a port, rebuilt from listener Activity Events.
struct PortInterval: Equatable, Sendable {
    enum End: Equatable, Sendable {
        case closed(Date)
        /// Open, and the live snapshot has the same listener.
        case stillOpen
        case unknown
    }

    var id: String
    var processName: String
    var pid: String
    /// Protocol and local address, as the event subject records them.
    var address: String
    var scope: String
    /// Nil when no opening was recorded.
    var start: Date?
    var end: End
}

enum PortHistory {
    static let eventLimit = 2000

    /// Matches the port inside the stored details text, so process ids and addresses do not fill the query limit.
    static func searchTerm(port: UInt16) -> String { "\"port\":\"\(port)\"" }

    static func timelineURL(port: UInt16) -> URL {
        URL(string: "smack://timeline?q=\(port)&kind=listenerOpened,listenerClosed&since=7d")!
    }

    /// Newest first. `live` is nil when there is no fresh snapshot to confirm an open listener with.
    static func intervals(port: UInt16, events: [ActivityEvent], live: [ListeningPort]?) -> [PortInterval] {
        var open: [String: PortInterval] = [:]
        var result: [PortInterval] = []
        for event in events.sorted(by: { $0.timestamp == $1.timestamp ? $0.id < $1.id : $0.timestamp < $1.timestamp })
        where event.details["port"] == String(port) {
            let pid = event.details["pid"] ?? ""
            let key = "\(pid)|\(event.subject)"
            let interval = PortInterval(id: event.id, processName: event.processName ?? "", pid: pid, address: event.subject,
                                        scope: event.details["scope"] ?? "", start: event.timestamp, end: .unknown)
            switch event.kind {
            case .listenerOpened:
                if let earlier = open.updateValue(interval, forKey: key) { result.append(earlier) }
            case .listenerClosed:
                var closed = open.removeValue(forKey: key) ?? interval
                if closed.id == interval.id { closed.start = nil }
                closed.end = .closed(event.timestamp)
                result.append(closed)
            default:
                continue
            }
        }
        for listener in live ?? [] where listener.port == port {
            let address = "\(listener.protocolName) \(listener.localAddress)"
            let key = "\(listener.pid)|\(address)"
            if var confirmed = open.removeValue(forKey: key) {
                confirmed.end = .stillOpen
                result.append(confirmed)
            } else if !result.contains(where: { $0.end == .stillOpen && "\($0.pid)|\($0.address)" == key }) {
                result.append(PortInterval(id: listener.id, processName: listener.processName, pid: String(listener.pid),
                                           address: address, scope: listener.scope.rawValue, start: nil, end: .stillOpen))
            }
        }
        result += open.values
        func newest(_ interval: PortInterval) -> Date {
            switch interval.end {
            case .closed(let date): date
            case .stillOpen: .distantFuture
            case .unknown: interval.start ?? .distantPast
            }
        }
        return result.sorted {
            let (left, right) = (newest($0), newest($1))
            return left == right ? ($0.start ?? .distantPast) > ($1.start ?? .distantPast) : left > right
        }
    }

    static func records(_ intervals: [PortInterval], port: UInt16, coverageStart: Date?, limit: Int) -> [ControlRecord] {
        let coverage = coverageStart?.ISO8601Format()
        return intervals.prefix(limit).map { interval in
            let until: String
            switch interval.end {
            case .closed(let date): until = date.ISO8601Format()
            case .stillOpen: until = "still open"
            case .unknown: until = "end unknown"
            }
            return ControlRecord(id: interval.id, title: interval.processName, fields: [
                "port": String(port), "pid": interval.pid, "address": interval.address, "scope": interval.scope,
                "from": interval.start?.ISO8601Format() ?? coverage.map { "before \($0)" } ?? "start unknown",
                "until": until, "coverageStart": coverage ?? ""])
        }
    }
}
