import Foundation

/// Average of one system metric per local weekday and hour, from hourly History averages. Each recorded hour
/// counts once, so a busy week and a quiet one weigh the same. Cells without samples are Unavailable.
struct WeeklyPattern: Sendable, Equatable {
    struct Cell: Sendable, Equatable {
        var average: Double?
        var peak: Double?
        /// Recorded hours averaged into this cell.
        var hours: Int
    }

    static let lookback: TimeInterval = 28 * 86_400
    static let resolution: TimeInterval = 3_600
    /// Metrics offered on the card; the CLI accepts every system metric.
    static let metrics: [SystemMetric] = [.cpu, .memoryPressure, .diskWriteRate, .networkReceiveRate]

    var metric: SystemMetric
    var window: DateInterval
    /// `cells[weekday - 1][hour]`, with Calendar weekdays (1 is Sunday).
    var cells: [[Cell]]
    /// Local days with at least one recorded hour.
    var coveredDays: Int
    /// Calendar weekdays in display order, starting at the calendar's first weekday.
    var weekdayOrder: [Int]

    static func window(endingAt now: Date) -> DateInterval { DateInterval(start: now.addingTimeInterval(-lookback), end: now) }

    /// Half-hour time zones bin by the local hour that contains the UTC hour start.
    static func make(points: [HistoricalPoint], metric: SystemMetric, window: DateInterval, calendar: Calendar) -> WeeklyPattern {
        var sums = Array(repeating: Array(repeating: (total: 0.0, peak: -Double.infinity, hours: 0), count: 24), count: 7)
        var days = Set<DateComponents>()
        for point in points where window.contains(point.timestamp) {
            let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour], from: point.timestamp)
            guard let weekday = parts.weekday, let hour = parts.hour, (1...7).contains(weekday), (0..<24).contains(hour) else { continue }
            sums[weekday - 1][hour].total += point.average
            sums[weekday - 1][hour].peak = max(sums[weekday - 1][hour].peak, point.peak)
            sums[weekday - 1][hour].hours += 1
            days.insert(DateComponents(year: parts.year, month: parts.month, day: parts.day))
        }
        let cells = sums.map { row in
            row.map { sum in
                sum.hours == 0 ? Cell(average: nil, peak: nil, hours: 0)
                    : Cell(average: sum.total / Double(sum.hours), peak: sum.peak, hours: sum.hours)
            }
        }
        let first = min(max(calendar.firstWeekday, 1), 7)
        return WeeklyPattern(metric: metric, window: window, cells: cells, coveredDays: days.count,
                             weekdayOrder: (0..<7).map { (first - 1 + $0) % 7 + 1 })
    }

    func cell(weekday: Int, hour: Int) -> Cell { cells[weekday - 1][hour] }

    var isEmpty: Bool { coveredDays == 0 }

    /// Busiest cell average.
    var maximum: Double? { cells.joined().compactMap(\.average).max() }

    /// 0...1 for shading: CPU and GPU are absolute percentages, pressure spans its three levels (0 to 2),
    /// everything else is relative to the busiest cell.
    func intensity(_ value: Double) -> Double {
        let scale: Double
        switch metric {
        case .cpu, .gpuUtilization: scale = 100
        case .memoryPressure: scale = 2
        default: scale = maximum ?? 0
        }
        return scale > 0 ? min(max(value / scale, 0), 1) : 0
    }
}
