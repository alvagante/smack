import Foundation

/// Historical Data's current window against the one of the same length just before it.
enum PeriodComparison {
    struct Summary: Equatable, Sendable {
        /// Share of each window that has samples, 0 to 1.
        var currentCoverage: Double
        var previousCoverage: Double
        var currentAverage: Double?
        var previousAverage: Double?
        var currentPeak: Double?
        var previousPeak: Double?

        /// Percent change from the previous window; nil without data on both sides or from zero.
        var averageChange: Double? { Self.change(currentAverage, previousAverage) }
        var peakChange: Double? { Self.change(currentPeak, previousPeak) }

        private static func change(_ current: Double?, _ previous: Double?) -> Double? {
            guard let current, let previous, previous != 0 else { return nil }
            return (current - previous) / previous * 100
        }
    }

    /// Elapsed time, not calendar days, so both windows stay the same length across a clock change.
    static func previous(of window: ClosedRange<Date>) -> ClosedRange<Date> {
        window.lowerBound.addingTimeInterval(-window.upperBound.timeIntervalSince(window.lowerBound))...window.lowerBound
    }

    static func summary(current: [HistoricalPoint], previous points: [HistoricalPoint], window: ClosedRange<Date>,
                        minimumGap: TimeInterval = 0) -> Summary {
        func average(_ points: [HistoricalPoint]) -> Double? {
            points.isEmpty ? nil : points.reduce(0) { $0 + $1.average } / Double(points.count)
        }
        return Summary(currentCoverage: coverage(current, in: window, minimumGap: minimumGap),
                       previousCoverage: coverage(points, in: previous(of: window), minimumGap: minimumGap),
                       currentAverage: average(current), previousAverage: average(points),
                       currentPeak: current.map(\.peak).max(), previousPeak: points.map(\.peak).max())
    }

    static func unavailableReason(hours: Double, retentionDays: Int) -> String? {
        guard 2 * hours > Double(retentionDays) * 24 else { return nil }
        let days = Int((hours / 24).rounded(.up))
        return "Unavailable: comparing \(days) days needs \(2 * days) days of history; \(retentionDays) are kept."
    }

    private static func coverage(_ points: [HistoricalPoint], in window: ClosedRange<Date>, minimumGap: TimeInterval) -> Double {
        let length = window.upperBound.timeIntervalSince(window.lowerBound)
        guard length > 0, let threshold = HistoricalPoint.gapThreshold(points, minimum: minimumGap),
              let first = points.first else { return 0 }
        let times = [window.lowerBound, first.timestamp] + points.dropFirst().map(\.timestamp) + [window.upperBound]
        let covered = zip(times.dropFirst(), times).reduce(0.0) { total, pair in
            let step = pair.0.timeIntervalSince(pair.1)
            return step > 0 && step <= threshold ? total + step : total
        }
        return min(1, covered / length)
    }
}
