import Foundation

struct InstalledApp: Identifiable, Sendable, Equatable {
    let path: String
    let name: String
    let bundleIdentifier: String?
    let version: String?
    let fromAppStore: Bool
    /// False for bundles macOS or Smack must keep: sealed system apps and Smack itself.
    let removable: Bool
    var sizeBytes: UInt64?
    var sizeIncomplete = false
    var fingerprint = ""
    var id: String { path }
}

struct InstalledAppsSnapshot: Sendable {
    var timestamp = Date()
    var apps: [InstalledApp] = []
    /// Every bundle has been measured; partial snapshots are re-measured on the next open.
    var measured = false
    var volumeTotalBytes: UInt64?
    var volumeAvailableBytes: UInt64?

    var totalBytes: UInt64 { apps.reduce(0) { $0 &+ ($1.sizeBytes ?? 0) } }
    var volumeUsedFraction: Double? {
        guard let total = volumeTotalBytes, let available = volumeAvailableBytes, total > 0, available <= total else { return nil }
        return Double(total - available) / Double(total)
    }
}

struct InstalledAppsCollector: Sendable {
    var roots: [URL] = [URL(fileURLWithPath: "/Applications"),
                        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    var protectedPaths: Set<String> = [Bundle.main.bundleURL.resolvingSymlinksInPath().path]
    var useSpotlight = true

    /// Bundles directly in each root plus one level of plain folders (Utilities, vendor suites). Bundles are never entered.
    func discover() -> InstalledAppsSnapshot {
        let fm = FileManager.default
        var seen: Set<String> = []
        var apps: [InstalledApp] = []
        func visit(_ directory: URL, depth: Int) {
            guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                            options: [.skipsHiddenFiles]) else { return }
            // Prefer real bundles to aliases so deduplication keeps the uninstallable path.
            let ordered = entries.sorted {
                let left = (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let right = (try? $1.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                return !left && right
            }
            for entry in ordered {
                guard !Task.isCancelled else { return }
                let resolved = entry.resolvingSymlinksInPath()
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                if entry.pathExtension == "app" {
                    guard seen.insert(resolved.path).inserted else { continue }
                    apps.append(app(at: entry, resolved: resolved))
                } else if depth == 0, entry.pathExtension.isEmpty, resolved.pathExtension.isEmpty {
                    visit(entry, depth: 1)
                }
            }
        }
        for root in roots { visit(root, depth: 0) }
        var snapshot = InstalledAppsSnapshot(apps: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        if let root = roots.first, let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            snapshot.volumeTotalBytes = values.volumeTotalCapacity.map { UInt64(max(0, $0)) }
            snapshot.volumeAvailableBytes = values.volumeAvailableCapacity.map { UInt64(max(0, $0)) }
        }
        return snapshot
    }

    private func app(at url: URL, resolved: URL) -> InstalledApp {
        let info = NSDictionary(contentsOf: resolved.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        let sealed = resolved.path.hasPrefix("/System/") ||
            (try? resolved.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        let alias = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        let removable = !alias && !sealed && !protectedPaths.contains(resolved.path) &&
            FileManager.default.isDeletableFile(atPath: url.path)
        return InstalledApp(
            path: url.path,
            name: url.deletingPathExtension().lastPathComponent,
            bundleIdentifier: info["CFBundleIdentifier"] as? String,
            version: info["CFBundleShortVersionString"] as? String,
            fromAppStore: FileManager.default.fileExists(atPath: resolved.appendingPathComponent("Contents/_MASReceipt").path),
            removable: removable,
            fingerprint: Self.fingerprint(resolved)
        )
    }

    static func fingerprint(_ url: URL) -> String {
        let paths = [url, url.appendingPathComponent("Contents"), url.appendingPathComponent("Contents/Info.plist")]
        return paths.map {
            let a = try? FileManager.default.attributesOfItem(atPath: $0.path)
            return "\(a?[.systemFileNumber] ?? ""):\(a?[.modificationDate] ?? ""):\(a?[.size] ?? "")"
        }.joined(separator: ":")
    }

    /// Spotlight already tracks bundle sizes; walking Xcode file by file takes many seconds.
    func measure(_ url: URL) -> UInt64? {
        if useSpotlight, let size = DirectorySize.spotlight(url) { return size }
        return Self.allocatedSize(of: url.resolvingSymlinksInPath())
    }

    static func allocatedSize(of url: URL, entryLimit: Int = 100_000, timeLimit: TimeInterval = 2) -> UInt64? {
        DirectorySize.allocated(of: url, entryLimit: entryLimit, timeLimit: timeLimit)
    }
}
