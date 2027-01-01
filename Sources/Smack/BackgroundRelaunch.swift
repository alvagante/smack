import Foundation

/// What a restart must not lose. Written just before Smack quits, read once by the copy that replaces it.
struct RelaunchHandoff: Codable, Sendable {
    /// Older than this, the file is left from a restart that failed and is ignored.
    static let maximumAge: TimeInterval = 120

    var savedAt: Date
    var route: AppRoute
    /// Running and recently ended Agent Sessions, whose Session Footprint cannot be measured again.
    var agentSessions: [AgentSession]

    static func file(in directory: URL) -> URL { directory.appendingPathComponent("relaunch.json") }

    func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Removes the file, so a later launch starts afresh.
    static func take(from url: URL, now: Date = Date()) -> RelaunchHandoff? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        guard let handoff = try? JSONDecoder().decode(RelaunchHandoff.self, from: data),
              (0...maximumAge).contains(now.timeIntervalSince(handoff.savedAt)) else { return nil }
        return handoff
    }
}

/// Replaces Smack with a fresh copy that has no window. macOS keeps most of the memory an interface used for as long
/// as the process runs: about 140 MB after the window closed, against 23 MB when it was never opened.
enum BackgroundRelaunch {
    static let argument = "--background"

    /// Waits up to 15 s for this process to quit, because two copies would fight over the helper and the control
    /// socket, then opens the app without bringing it forward. A copy that is still running is left alone.
    private static let script = """
        n=0
        while kill -0 "$1" 2>/dev/null; do n=$((n+1)); [ "$n" -gt 150 ] && exit 1; sleep 0.1; done
        for delay in 1 2 4; do /usr/bin/open -g "$2" --args \(argument) && exit 0; sleep "$delay"; done
        """

    static func arguments(pid: Int32, app: URL) -> [String] { ["-c", script, "smack-relaunch", String(pid), app.path] }

    static func start(app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments(pid: ProcessInfo.processInfo.processIdentifier, app: app)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
