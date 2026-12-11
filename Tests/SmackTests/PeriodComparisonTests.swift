import Foundation
import Testing
@testable import Smack

private func points(from start: Date, count: Int, step: TimeInterval = 60, value: Double) -> [HistoricalPoint] {
    (0..<count).map { HistoricalPoint(timestamp: start.addingTimeInterval(Double($0) * step), average: value, peak: value * 2) }
}

@Test func periodComparisonPreviousWindowKeepsItsLengthAcrossDaylightSaving() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
    // 29 March 2026: the local day is 23 hours long; the window stays 24 hours of elapsed time.
    let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12)))
    let window = end.addingTimeInterval(-86_400)...end
    let previous = PeriodComparison.previous(of: window)
    #expect(previous.upperBound == window.lowerBound)
    #expect(previous.upperBound.timeIntervalSince(previous.lowerBound) == TimeInterval(86_400))
}

@Test func periodComparisonReportsCoverageAndChange() throws {
    let start = Date(timeIntervalSince1970: 100_000)
    let window = start...start.addingTimeInterval(3600)
    let previous = PeriodComparison.previous(of: window)
    let summary = PeriodComparison.summary(current: points(from: start, count: 61, value: 30),
        previous: points(from: previous.lowerBound, count: 31, value: 20), window: window)
    #expect(summary.currentCoverage == 1)
    #expect(abs(summary.previousCoverage - 0.5) < 0.01)
    #expect(summary.averageChange == 50)
    #expect(summary.peakChange == 50)
}

@Test func periodComparisonHasNoChangeWithoutDataOrFromZero() {
    let start = Date(timeIntervalSince1970: 100_000)
    let window = start...start.addingTimeInterval(3600)
    let current = points(from: start, count: 61, value: 30)
    let missing = PeriodComparison.summary(current: current, previous: [], window: window)
    #expect(missing.previousCoverage == 0)
    #expect(missing.previousAverage == nil)
    #expect(missing.averageChange == nil)
    let zero = PeriodComparison.summary(current: current,
        previous: points(from: PeriodComparison.previous(of: window).lowerBound, count: 61, value: 0), window: window)
    #expect(zero.previousAverage == 0)
    #expect(zero.averageChange == nil)
    #expect(zero.peakChange == nil)
}

@Test func periodComparisonNeedsTwiceTheWindowInRetention() {
    #expect(PeriodComparison.unavailableReason(hours: 1, retentionDays: 7) == nil)
    #expect(PeriodComparison.unavailableReason(hours: 24, retentionDays: 2) == nil)
    #expect(PeriodComparison.unavailableReason(hours: 24, retentionDays: 1) != nil)
    #expect(PeriodComparison.unavailableReason(hours: 168, retentionDays: 7) == "Unavailable: comparing 7 days needs 14 days of history; 7 are kept.")
    #expect(PeriodComparison.unavailableReason(hours: 168, retentionDays: 14) == nil)
}
