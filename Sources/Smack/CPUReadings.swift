import Foundation

/// Pure helpers behind the CPU page, kept apart from the views so they can be tested.
enum CPUReadings {
    /// Hottest "PMU tdie" sensor (SoC die); nil when none is exposed. Other sensors (battery, NAND) do not stand
    /// in for the CPU.
    static func dieTemperature(_ sensors: [TemperatureSensor]) -> Double? {
        sensors.filter { $0.name.localizedCaseInsensitiveContains("tdie") }.map(\.celsius).max()
    }

    static func processes(_ snapshot: ProcessSnapshot) -> [ProcessMetrics] {
        snapshot.applications.flatMap(\.processes) + snapshot.backgroundProcesses
    }

    /// Fastest fan, or "Off" when every fan is stopped.
    static func fanSpeed(_ fans: [FanSample]) -> String {
        guard let fastest = fans.map(\.rpm).max(), fastest > 0 else { return "Off" }
        return "\(fastest.formatted(.number.precision(.fractionLength(0)))) rpm"
    }

    /// "3 d 4 h", "4 h 12 m" or "12 m".
    static func uptime(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval / 60))
        let days = minutes / 1440, hours = minutes % 1440 / 60, rest = minutes % 60
        if days > 0 { return "\(days) d \(hours) h" }
        if hours > 0 { return "\(hours) h \(rest) m" }
        return "\(rest) m"
    }
}
