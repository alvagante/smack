import Foundation
import Testing
@testable import Smack

private var rome: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
    return calendar
}

/// A time on 10 June (day 10) or 11 June (day 11) 2026, local.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 6) -> Date {
    rome.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private func event(_ kind: ActivityEventKind, _ date: Date, details: [String: String] = [:]) -> ActivityEvent {
    .make(kind: kind, timestamp: date, subject: kind.rawValue, severity: .info, details: details)
}

private func level(_ date: Date, _ percent: Double, charging: Bool = false) -> BatteryHistory.Level {
    BatteryHistory.Level(date: date, percent: percent, charging: charging)
}

private let plainEvents = [event(.systemSleep, at(10, 23)), event(.systemWake, at(11, 7))]
private let plainLevels = [level(at(10, 22, 55), 80), level(at(11, 7, 5), 72)]

@Test func overnightDrainOfAPlainNight() throws {
    let night = try #require(BatteryAnalysis.overnight(levels: plainLevels, events: plainEvents, now: at(11, 15), calendar: rome).night)
    #expect(night.start == at(10, 23))
    #expect(night.end == at(11, 7))
    #expect(night.chargeLost == 8)
    #expect(night.asleep == TimeInterval(8 * 3600))
    #expect(night.wakes == 1)
}

@Test func overnightDrainCountsSeveralWakes() throws {
    let events = [event(.systemSleep, at(10, 15)), event(.systemSleep, at(10, 22)), event(.systemWake, at(11, 2)),
                  event(.systemSleep, at(11, 3)), event(.systemWake, at(11, 7)), event(.systemSleep, at(11, 13)), event(.systemWake, at(11, 14))]
    let levels = [level(at(10, 22), 90), level(at(11, 7), 80)]
    let night = try #require(BatteryAnalysis.overnight(levels: levels, events: events, now: at(11, 15), calendar: rome).night)
    #expect(night.start == at(10, 22))
    #expect(night.end == at(11, 7))
    #expect(night.wakes == 2)
    #expect(night.asleep == TimeInterval(8 * 3600))
}

@Test func overnightDrainIsUnavailableWhenItCannotBeMeasured() {
    func reason(_ levels: [BatteryHistory.Level], _ events: [ActivityEvent]) -> String? {
        BatteryAnalysis.overnight(levels: levels, events: events, now: at(11, 15), calendar: rome).reason
    }
    #expect(reason(plainLevels, []) == "No sleep was recorded last night.")
    #expect(reason(plainLevels, [event(.systemSleep, at(10, 23))]) == "No wake was recorded after last night's sleep.")
    // Level gap, and a Mac without a battery.
    #expect(reason([level(at(10, 20), 80), level(at(11, 7), 72)], plainEvents) == "No charge level was recorded near the start or end of the night.")
    #expect(reason([], plainEvents) == "No charge level was recorded near the start or end of the night.")
    let plugged = "The Mac was charging during the night."
    #expect(reason([level(at(10, 23), 80), level(at(11, 3), 90, charging: true), level(at(11, 7), 72)], plainEvents) == plugged)
    #expect(reason(plainLevels, plainEvents + [event(.powerSourceChanged, at(11, 2), details: ["charging": "yes"])]) == plugged)
    #expect(reason([level(at(10, 23), 50), level(at(11, 7), 100)], plainEvents) == plugged)
}

@Test func overnightWindowFollowsLocalTimeAcrossDaylightSaving() {
    // The clock jumps forward in the night of 28 to 29 March 2026: 18:00 to 12:00 is 17 hours, not 18.
    let window = BatteryAnalysis.nightWindow(now: at(29, 15, month: 3), calendar: rome)
    #expect(window.lowerBound == at(28, 18, month: 3))
    #expect(window.upperBound == at(29, 12, month: 3))
    #expect(window.upperBound.timeIntervalSince(window.lowerBound) == TimeInterval(17 * 3600))
    // Before noon the window ends now.
    #expect(BatteryAnalysis.nightWindow(now: at(11, 8), calendar: rome).upperBound == at(11, 8))
}
