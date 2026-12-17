import Foundation
import SmackIPC

/// `smack insights`: the Insights cards and the Summary digest as control records. It runs the same bounded
/// queries as the Page, only when asked, and never collects. Sections whose recording is off and that have
/// nothing stored answer "Off", like `who --history`.
enum InsightsControl {
    static let maximumWindow: TimeInterval = 31 * 86_400

    static func response(_ request: ControlRequest, history: HistoryRepository, sources: InsightsSources,
                         supportsDestinations: Bool, supportsReports: Bool,
                         scan: @escaping @Sendable (DateInterval) -> TimelineSources.Result,
                         calendar: Calendar = .current, now: Date = Date()) async -> ControlResponse {
        let section = request.action ?? "summary"
        let end = request.until.map(Date.init(timeIntervalSince1970:)) ?? now
        let lookback = section == "pattern" ? WeeklyPattern.lookback : InsightsRange.day.seconds
        let start = request.since.map(Date.init(timeIntervalSince1970:)) ?? end.addingTimeInterval(-lookback)
        guard start <= end, end.timeIntervalSince(start) <= maximumWindow else { return invalid("The range must be at most 31 days.") }
        let window = DateInterval(start: start, end: end)
        let bucket = InsightsBuckets.size(for: window)
        do {
            switch section {
            case "summary":
                return ControlResponse(records: [record(try await InsightsModel.digest(history: history, sources: sources, now: now))])
            case "disk":
                let ledger = try await InsightsModel.ledger(history: history, window: window, bucket: bucket, limit: request.limit)
                if ledger.rows.isEmpty, !sources.processHistory { return off("process history is not recorded.") }
                return ControlResponse(records: records(ledger, lowerBound: sources.processHistoryTopCount > 0))
            case "churn":
                let rows = ProcessChurn.classify(try await history.processChurn(from: window.start, to: window.end),
                                                 hours: window.duration / 3_600, limit: request.limit)
                if rows.isEmpty, !sources.processEvents { return off("process events are not recorded.") }
                return ControlResponse(records: records(rows, hours: window.duration / 3_600))
            case "destinations":
                guard supportsDestinations else { return ControlResponse(error: .unavailable) }
                let report = try await InsightsModel.destinations(history: history, window: InsightsRange.day.window(endingAt: now))
                if report.programs.isEmpty, !sources.connectionEvents { return off("connection events are not recorded.") }
                return ControlResponse(records: Array(records(report).prefix(request.limit)))
            case "crashes":
                guard supportsReports else { return ControlResponse(error: .unavailable) }
                let trends = await InsightsModel.crashTrends(window: window, bucket: bucket, limit: request.limit, scan: scan)
                var response = ControlResponse(records: records(trends))
                if let message = trends.message { response.metadata = ["message": message] }
                return response
            case "pattern":
                guard let metric = SystemMetric(rawValue: request.metric ?? SystemMetric.cpu.rawValue) else {
                    return invalid("Unknown metric; use one of: " + SystemMetric.allCases.map(\.rawValue).joined(separator: ", ") + ".")
                }
                return ControlResponse(records: records(try await InsightsModel.weeklyPattern(
                    history: history, metric: metric, window: window, calendar: calendar)))
            default:
                return ControlResponse(error: .invalidRequest)
            }
        } catch {
            return ControlResponse(error: .unavailable)
        }
    }

    private static func invalid(_ message: String) -> ControlResponse {
        var response = ControlResponse(error: .invalidRequest)
        response.metadata = ["message": message]
        return response
    }

    private static func off(_ reason: String) -> ControlResponse {
        var response = ControlResponse(error: .unavailable)
        response.metadata = ["message": "Off: " + reason]
        return response
    }

    private static func number(_ value: Double?) -> String { value.map { String($0) } ?? "" }

    static func record(_ digest: InsightsDigest) -> ControlRecord {
        ControlRecord(id: "summary", title: "Last 24 hours", fields: [
            "from": digest.window.start.ISO8601Format(), "until": digest.window.end.ISO8601Format(),
            "peakCPUPercent": number(digest.peakCPU),
            "peakPressure": digest.peakPressure.map { Formatting.pressure(historyValue: $0).lowercased() } ?? "",
            "topCPUProgram": digest.topCPU?.name ?? "", "topCPUPercent": number(digest.topCPU?.value),
            "topWriterProgram": digest.topWriter?.name ?? "", "topWriterBytes": number(digest.topWriter?.value),
            "bytesWritten": String(digest.bytesWritten),
            "alertsFired": String(digest.count(.alertFired)), "baselineDrifts": String(digest.count(.driftDetected)),
            "postureChanges": String(digest.count(.postureChanged)),
            "startupChanges": String(digest.count(.startupItemAdded, .startupItemRemoved, .startupItemChanged)),
            "newListeners": String(digest.count(.listenerOpened)),
            "restartsOften": digest.restartingPrograms.joined(separator: ", "),
            "newExternalPrograms": digest.newExternalPrograms.joined(separator: ", ")])
    }

    static func records(_ ledger: DiskWriteLedger, lowerBound: Bool) -> [ControlRecord] {
        ledger.rows.map { row in
            ControlRecord(id: row.name, title: row.name, fields: [
                "bytesWritten": String(row.total),
                "sharePercent": ledger.attributedTotal > 0 ? String(row.total / ledger.attributedTotal * 100) : "",
                "from": ledger.window.start.ISO8601Format(), "until": ledger.window.end.ISO8601Format(),
                "lowerBound": String(lowerBound)])
        }
    }

    static func records(_ rows: [ProcessChurnRow], hours: Double) -> [ControlRecord] {
        rows.map { row in
            ControlRecord(id: row.name, title: row.name, fields: [
                "path": row.path ?? "", "starts": String(row.starts), "startsPerHour": String(Double(row.starts) / max(hours, 1)),
                "launchdStarts": String(row.launchdStarts), "matchedExits": String(row.matchedExits),
                "averageLifetimeSeconds": number(row.averageLifetime), "shortLived": String(row.shortLived),
                "restartsOften": String(row.restartsOften)])
        }
    }

    static func records(_ report: DestinationReport) -> [ControlRecord] {
        let coverage = report.coverageStart?.ISO8601Format() ?? ""
        return report.programs.flatMap { program -> [ControlRecord] in
            let hosts = program.newHosts.map { host in
                ControlRecord(id: host.id, title: program.name, fields: [
                    "program": program.name, "host": host.host, "ports": host.ports.map(String.init).joined(separator: ","),
                    "firstSeen": host.firstSeen.ISO8601Format(), "connections": String(host.connections),
                    "newProgram": String(program.isNew), "coverageStart": coverage])
            }
            // A new program whose hosts fell past the host limit still gets a row.
            return hosts.isEmpty ? [ControlRecord(id: program.name, title: program.name, fields: [
                "program": program.name, "host": "", "ports": "", "firstSeen": program.firstSeen.ISO8601Format(),
                "connections": "", "newProgram": String(program.isNew), "coverageStart": coverage])] : hosts
        }
    }

    static func records(_ trends: CrashTrends) -> [ControlRecord] {
        trends.rows.map { row in
            var fields = ["total": String(row.total), "latest": row.latest.ISO8601Format(), "latestPath": row.latestPath]
            for kind in CrashTrends.Kind.allCases { fields[kind.rawValue] = String(row.kinds[kind] ?? 0) }
            return ControlRecord(id: row.name, title: row.name, fields: fields)
        }
    }

    /// Seven rows, Monday first whatever the locale, so scripts can rely on the order. Empty hours are Unavailable.
    static func records(_ pattern: WeeklyPattern) -> [ControlRecord] {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        return [2, 3, 4, 5, 6, 7, 1].map { weekday in
            var fields = ["metric": pattern.metric.rawValue, "weekday": String((weekday + 5) % 7 + 1),
                          "hours": String(pattern.cells[weekday - 1].reduce(0) { $0 + $1.hours })]
            for hour in 0..<24 {
                fields[String(format: "h%02d", hour)] = number(pattern.cell(weekday: weekday, hour: hour).average)
            }
            return ControlRecord(id: names[weekday - 1], title: names[weekday - 1].capitalized, fields: fields)
        }
    }
}
