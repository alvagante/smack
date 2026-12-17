import Foundation
import Testing
@testable import Smack

private func calendar(_ zone: String, firstWeekday: Int = 2) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func point(_ date: Date, _ average: Double, peak: Double? = nil) -> HistoricalPoint {
    HistoricalPoint(timestamp: date, average: average, peak: peak ?? average)
}

@Test func weeklyPatternAveragesHoursPerLocalWeekdayAndHour() {
    let cal = calendar("Europe/Rome")
    // Monday 2026-12-07 14:00 and the Monday after, local time.
    let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 14))!
    let nextMonday = cal.date(byAdding: .day, value: 7, to: monday)!
    let tuesday = cal.date(byAdding: .day, value: 1, to: monday)!
    let window = DateInterval(start: monday.addingTimeInterval(-3_600), end: nextMonday.addingTimeInterval(7_200))
    let pattern = WeeklyPattern.make(points: [point(monday, 10, peak: 40), point(nextMonday, 30, peak: 90), point(tuesday, 5)],
                                     metric: .cpu, window: window, calendar: cal)
    let cell = pattern.cell(weekday: 2, hour: 14)
    #expect(cell.average == 20)
    #expect(cell.peak == 90)
    #expect(cell.hours == 2)
    #expect(pattern.cell(weekday: 3, hour: 14).average == 5)
    // A cell without samples is Unavailable, never zero.
    #expect(pattern.cell(weekday: 2, hour: 15).average == nil)
    #expect(pattern.cell(weekday: 2, hour: 15).hours == 0)
    #expect(pattern.coveredDays == 3)
    #expect(pattern.maximum == 20)
    #expect(!pattern.isEmpty)
    #expect(pattern.weekdayOrder == [2, 3, 4, 5, 6, 7, 1])
    #expect(calendar("America/New_York", firstWeekday: 1).firstWeekday == 1)
    #expect(WeeklyPattern.make(points: [], metric: .cpu, window: window, calendar: calendar("UTC", firstWeekday: 1)).weekdayOrder == [1, 2, 3, 4, 5, 6, 7])
    #expect(WeeklyPattern.make(points: [], metric: .cpu, window: window, calendar: cal).isEmpty)
}

@Test func weeklyPatternFollowsDaylightSavingTime() {
    let cal = calendar("Europe/Rome")
    // Clocks went back on Sunday 2026-10-25: 12:00 UTC is 14:00 before and 13:00 after.
    let before = Date(timeIntervalSince1970: 1_792_497_600)   // Tuesday 2026-10-20 12:00 UTC, 14:00 local
    let after = before.addingTimeInterval(7 * 86_400)        // Tuesday 2026-10-27 12:00 UTC, 13:00 local
    let pattern = WeeklyPattern.make(points: [point(before, 1), point(after, 2)], metric: .cpu,
                                     window: DateInterval(start: before, end: after.addingTimeInterval(1)), calendar: cal)
    #expect(pattern.cell(weekday: 3, hour: 14).average == 1)
    #expect(pattern.cell(weekday: 3, hour: 13).average == 2)
}

@Test func weeklyPatternIntensityFollowsTheMetricScale() {
    let cal = calendar("UTC")
    let date = Date(timeIntervalSince1970: 0)
    let window = DateInterval(start: date, duration: 3_600)
    // CPU is absolute, so 25% is a quarter even when it is the busiest hour.
    #expect(WeeklyPattern.make(points: [point(date, 25)], metric: .cpu, window: window, calendar: cal).intensity(25) == 0.25)
    // Pressure spans three levels, 0 to 2.
    #expect(WeeklyPattern.make(points: [point(date, 1)], metric: .memoryPressure, window: window, calendar: cal).intensity(1) == 0.5)
    // Rates use the busiest hour.
    let rate = WeeklyPattern.make(points: [point(date, 400), point(date.addingTimeInterval(3_600), 100)], metric: .diskWriteRate,
                                  window: DateInterval(start: date, duration: 7_200), calendar: cal)
    #expect(rate.intensity(100) == 0.25)
}

@Test func repositoryHourlySeriesFeedsTheWeeklyPattern() async throws {
    let directory = try obsTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = try HistoryRepository(databaseURL: directory.appendingPathComponent("h.sqlite"))
    try await repository.save(system: obsSystem(at: 3_600, cpu: 10))
    try await repository.save(system: obsSystem(at: 3_660, cpu: 30))
    try await repository.save(system: obsSystem(at: 7_200, cpu: 50))
    let window = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 10_000))
    let pattern = try await InsightsModel.weeklyPattern(history: repository, metric: .cpu, window: window, calendar: calendar("UTC"))
    // 1970-01-01 was a Thursday.
    #expect(pattern.cell(weekday: 5, hour: 1).average == 20)
    #expect(pattern.cell(weekday: 5, hour: 2).average == 50)
}
