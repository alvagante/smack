import Foundation

/// Diagnostic reports per program over the Insights range. Kinds and programs come from the file name only;
/// reports are never opened, so a kind is what macOS named the file, not a reading of its contents.
struct CrashTrends: Sendable, Equatable {
    enum Kind: String, CaseIterable, Sendable {
        case crash, hang, resource, jetsam, fault, panic

        var title: String {
            switch self {
            case .crash: "Crash"
            case .hang: "Hang"
            case .resource: "Resource limit"
            case .jetsam: "Jetsam"
            case .fault: "Fault"
            case .panic: "Kernel panic"
            }
        }
    }

    struct Row: Identifiable, Sendable, Equatable {
        var id: String { name }
        var name: String
        var total: Int
        var kinds: [Kind: Int]
        var buckets: [Int]
        var latest: Date
        var latestPath: String
    }

    static let rowLimit = 25

    var window: DateInterval
    var bucketStarts: [Date]
    var rows: [Row]
    /// Every report in the range, not just the listed rows.
    var total: Int
    var programCount: Int
    var kindTotals: [Kind: Int]
    /// Why the scan may be incomplete: unreadable folders or the entry cap.
    var message: String?

    static func classify(fileName: String) -> (program: String, kind: Kind)? {
        let url = URL(fileURLWithPath: fileName)
        let ext = url.pathExtension.lowercased()
        guard TimelineSources.reportExtensions.contains(ext) else { return nil }
        var program = url.deletingPathExtension().lastPathComponent
        // `<program>-YYYY-MM-DD-HHMMSS…` (.ips) or `<program>_YYYY-MM-DD-HHMMSS_<host>…` (.diag, .crash, .hang).
        if let match = program.firstMatch(of: /[-_]\d{4}-\d{2}-\d{2}-\d{6}/) { program = String(program[..<match.range.lowerBound]) }
        if ext == "panic" || program.hasPrefix("panic-") { return ("Kernel", .panic) }
        if program.hasPrefix("JetsamEvent") { return ("JetsamEvent", .jetsam) }
        if program.hasPrefix("ExcUserFault_") { return (String(program.dropFirst("ExcUserFault_".count)), .fault) }
        switch ext {
        case "diag": return (program, .resource)
        case "hang", "spin": return (program, .hang)
        default: return (program, .crash)
        }
    }

    /// Builds from the Timeline's diagnostic report events: the subject is the file name, `path` its location.
    static func make(events: [ActivityEvent], window: DateInterval, bucket: TimeInterval, utcOffset: TimeInterval,
                     message: String?, limit: Int = rowLimit) -> CrashTrends {
        let keys = InsightsBuckets.keys(window: window, bucket: bucket, utcOffset: utcOffset)
        var rows: [String: Row] = [:]
        var kindTotals: [Kind: Int] = [:]
        for event in events where event.kind == .diagnosticReport && window.contains(event.timestamp) {
            guard let (program, kind) = classify(fileName: event.subject) else { continue }
            let index = min(max(InsightsBuckets.key(event.timestamp, bucket: bucket, utcOffset: utcOffset) - keys.lowerBound, 0), keys.count - 1)
            let path = event.details["path"] ?? event.subject
            var row = rows[program] ?? Row(name: program, total: 0, kinds: [:], buckets: Array(repeating: 0, count: keys.count),
                                           latest: event.timestamp, latestPath: path)
            row.total += 1
            row.kinds[kind, default: 0] += 1
            row.buckets[index] += 1
            if event.timestamp >= row.latest { row.latest = event.timestamp; row.latestPath = path }
            rows[program] = row
            kindTotals[kind, default: 0] += 1
        }
        let sorted = rows.values.sorted { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return lhs.latest == rhs.latest ? lhs.name < rhs.name : lhs.latest > rhs.latest
        }
        return CrashTrends(window: window, bucketStarts: InsightsBuckets.starts(keys, bucket: bucket, utcOffset: utcOffset),
                           rows: Array(sorted.prefix(limit)), total: sorted.reduce(0) { $0 + $1.total },
                           programCount: sorted.count, kindTotals: kindTotals, message: message)
    }
}
