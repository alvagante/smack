import Foundation
import Testing
@testable import Smack

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let english = Locale(identifier: "en_US")

@Test func relativeDatesReadAsElapsedTime() {
    #expect(Formatting.relative(now.addingTimeInterval(-3), to: now, locale: english) == "now")
    #expect(Formatting.relative(now.addingTimeInterval(-30), to: now, locale: english) == "30 seconds ago")
    #expect(Formatting.relative(now.addingTimeInterval(-300), to: now, locale: english) == "5 minutes ago")
    #expect(Formatting.relative(now.addingTimeInterval(-7_200), to: now, locale: english) == "2 hours ago")
    #expect(Formatting.relative(now.addingTimeInterval(-3 * 86_400), to: now, locale: english) == "3 days ago")
    #expect(Formatting.relative(now.addingTimeInterval(600), to: now, locale: english) == "in 10 minutes")
}

@Test func datedAppendsRelativeTimeToTheAbsoluteDate() {
    #expect(Formatting.dated("14:03", now.addingTimeInterval(-120), to: now, locale: english) == "14:03 (2 minutes ago)")
    #expect(Formatting.dated("14:03", now, to: now, locale: english) == "14:03 (now)")
}

/// The shared formatters must give what a fresh formatter gives, including on either side of the one-hour switch.
@Test func sharedFormattersMatchFreshOnes() async {
    let bytes = ByteCountFormatter()
    bytes.countStyle = .memory
    bytes.allowsNonnumericFormatting = false
    #expect(Formatting.bytes(0) == bytes.string(fromByteCount: 0))
    #expect(Formatting.bytes(1_048_576) == bytes.string(fromByteCount: 1_048_576))
    #expect(Formatting.rate(-10) == bytes.string(fromByteCount: 0) + "/s")
    let short = DateComponentsFormatter()
    short.allowedUnits = [.minute, .second]
    short.unitsStyle = .abbreviated
    let long = DateComponentsFormatter()
    long.allowedUnits = [.hour, .minute]
    long.unitsStyle = .abbreviated
    #expect(Formatting.duration(95) == short.string(from: 95))
    #expect(Formatting.duration(3_660) == long.string(from: 3_660))
    #expect(Formatting.duration(95) == short.string(from: 95))
    // Collectors format off the main actor; concurrent use must stay consistent.
    let results = await withTaskGroup(of: String.self) { group in
        for _ in 0..<64 { group.addTask { Formatting.bytes(2_048) + Formatting.duration(3_660) } }
        return await group.reduce(into: Set<String>()) { $0.insert($1) }
    }
    #expect(results == [bytes.string(fromByteCount: 2_048) + (long.string(from: 3_660) ?? "")])
}
