import AppKit
import Foundation
import SmackIPC

struct VisibleApplicationMetadata: Sendable {
    var name: String
    var bundleIdentifier: String?
    var executablePath: String?
}

actor ProcessCollector: ProcessMetricsCollecting {
    private let builder = ProcessSnapshotBuilder()
    private var pathCache = ProcessPathCache()

    init() {}

    func collectProcessSnapshot(includePrivileged: Bool) async -> ProcessSnapshot? {
        guard !Task.isCancelled else { return nil }
        let metadata: [Int32: VisibleApplicationMetadata]
        if let cached = builder.freshApplicationMetadata() {
            metadata = cached
        } else {
            // Awaited on the main actor rather than read with `DispatchQueue.main.sync` from a collector thread,
            // which could deadlock against a main thread waiting on collection.
            metadata = await MainActor.run { Self.readVisibleApplicationMetadata() }
            guard !Task.isCancelled else { return nil }
            builder.updateApplicationMetadata(metadata)
        }
        // App Sandbox denies proc_pid_rusage for other processes; skip the failing calls
        // instead of generating a denied syscall for every process on every sample.
        let records = ProcessSampling.records(restrictUsageToCurrentProcess: Capabilities.isSandboxed, pathCache: &pathCache)
        return builder.build(records: records, timestamp: Date(), metadata: metadata)
    }

    nonisolated static func groupApplications(
        _ processes: [ProcessMetrics],
        metadata: [Int32: VisibleApplicationMetadata]
    ) -> (applications: [ApplicationMetrics], background: [ProcessMetrics]) {
        var groups: [String: [ProcessMetrics]] = [:]
        var names: [String: String] = [:]
        var background: [ProcessMetrics] = []

        // A visible app's bundle is its innermost `.app`, so an app nested in another app's bundle keeps its helpers.
        var inheritedByRoot: [String: VisibleApplicationMetadata] = [:]
        for application in metadata.values {
            guard let path = application.executablePath,
                  let range = path.range(of: ".app/Contents/", options: .backwards) else { continue }
            inheritedByRoot[String(path[..<range.lowerBound]) + ".app"] = application
        }
        let applicationMetadata = Dictionary(metadata.values.compactMap { application in
            (application.bundleIdentifier ?? application.executablePath).map { ($0, application) }
        }, uniquingKeysWith: { _, last in last })

        for process in processes {
            let inherited = process.executablePath.flatMap { innermostApplication(containing: $0, byRoot: inheritedByRoot) }
            guard let application = metadata[process.identity.pid] ?? inherited else {
                background.append(process)
                continue
            }
            let key = application.bundleIdentifier ?? application.executablePath ?? "application-pid-\(process.identity.pid)"
            groups[key, default: []].append(process)
            names[key] = application.name
        }

        let applications = groups.map { key, processes in
            let orderedProcesses = processes.sorted { $0.identity.id < $1.identity.id }
            let application = applicationMetadata[key]
            return ApplicationMetrics(
                id: key,
                name: names[key] ?? orderedProcesses[0].name,
                bundleIdentifier: application?.bundleIdentifier ?? orderedProcesses.compactMap(\.bundleIdentifier).first,
                executablePath: application?.executablePath ?? orderedProcesses.compactMap(\.executablePath).first,
                processes: orderedProcesses
            )
        }
        return (applications, background)
    }

    /// Walks the `.app` bundles enclosing `path` from the innermost out: one dictionary lookup per nesting level
    /// instead of a prefix comparison against every visible app.
    private nonisolated static func innermostApplication(
        containing path: String,
        byRoot: [String: VisibleApplicationMetadata]
    ) -> VisibleApplicationMetadata? {
        guard !byRoot.isEmpty else { return nil }
        var searchEnd = path.endIndex
        while let range = path.range(of: ".app/Contents/", options: .backwards, range: path.startIndex..<searchEnd) {
            if let match = byRoot[String(path[..<range.lowerBound]) + ".app"] { return match }
            searchEnd = range.lowerBound
        }
        return nil
    }

    @MainActor
    static func readVisibleApplicationMetadata() -> [Int32: VisibleApplicationMetadata] {
        var result: [Int32: VisibleApplicationMetadata] = [:]
        for application in NSWorkspace.shared.runningApplications {
            let pid = application.processIdentifier
            guard pid > 0, !application.isTerminated else { continue }
            result[pid] = VisibleApplicationMetadata(
                name: application.localizedName ?? application.bundleURL?.lastPathComponent ?? "Application \(pid)",
                bundleIdentifier: application.bundleIdentifier,
                executablePath: application.executableURL?.path
            )
        }
        return result
    }
}
