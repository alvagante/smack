import Darwin
import Foundation
import Security
import SmackIPC

enum ProcessInspectionTab: String, CaseIterable, Identifiable {
    case launchContext = "Launch Context"
    case logs = "Logs"
    case startup = "Startup"
    case security = "Security"
    case fileActivity = "File Activity"
    var id: Self { self }
    /// Shows what the process is doing rather than where it comes from.
    var isDiagnostic: Bool { self == .logs || self == .fileActivity }
}

struct InspectionField: Identifiable, Sendable {
    var id: String { label }
    var label: String
    var value: String
}

struct LaunchContext: Sendable {
    var arguments: [String]
    var environment: [InspectionField]
}

/// Inspections are separate from the sampling loop and never persist environment values.
enum ProcessInspection {
    static func isCurrent(_ identity: ProcessIdentity) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(identity.pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000) == identity.startTime
    }

    static func isCurrentUserProcess(_ identity: ProcessIdentity) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(identity.pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == geteuid() else { return false }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000) == identity.startTime
    }

    static func launchContext(pid: Int32) -> LaunchContext? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var count = 1_048_576
        var buffer = [UInt8](repeating: 0, count: count)
        let status = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &count, nil, 0) }
        guard status == 0 else { return nil }
        return parseArguments(Data(buffer.prefix(count)))
    }

    static func parseArguments(_ data: Data) -> LaunchContext? {
        let bytes = Array(data)
        guard bytes.count >= 4 else { return nil }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, argc < 65_536 else { return nil }
        var offset = 4
        func string() -> String? {
            guard offset < bytes.count, let end = bytes[offset...].firstIndex(of: 0) else { return nil }
            defer { offset = end + 1 }
            return String(decoding: bytes[offset..<end], as: UTF8.self)
        }
        guard string() != nil else { return nil } // Executable path precedes argv.
        while offset < bytes.count, bytes[offset] == 0 { offset += 1 }
        var arguments: [String] = []
        for _ in 0..<argc {
            guard let value = string() else { return nil }
            arguments.append(value)
        }
        var environment: [InspectionField] = []
        while let value = string(), !value.isEmpty {
            guard let equals = value.firstIndex(of: "=") else { continue }
            let name = String(value[..<equals])
            let raw = String(value[value.index(after: equals)...])
            // Values are hidden by default, including credentials under unexpected names.
            environment.append(InspectionField(label: name, value: raw.isEmpty ? "(empty)" : "••••"))
        }
        return LaunchContext(arguments: redactArguments(arguments), environment: environment.sorted { $0.label < $1.label })
    }

    static func redactArguments(_ arguments: [String]) -> [String] {
        let sensitive = ["password", "passwd", "token", "secret", "credential", "api-key", "api_key", "apikey", "authorization", "cookie"]
        var hideNext = false
        func isSensitive(_ name: some StringProtocol) -> Bool { sensitive.contains(where: name.lowercased().contains) }
        // `scheme://user:password@host`: the password runs up to the last `@` of the authority.
        let urlPassword = #/([A-Za-z][A-Za-z0-9+.\-]*://[^/\s:@]*):[^/\s?#]*@/#
        // An HTTP header, alone or glued to its option: `Authorization: Bearer x`, `--header=Cookie: x`.
        let header = #/(?s)((?:[^=\s:]*=)?([A-Za-z0-9_\-]+)):(?!//)\s*\S.*/#
        return arguments.map { original in
            if hideNext { hideNext = false; return "••••" }
            // Both patterns need a colon; most arguments have none, and this runs for every agent candidate.
            let hasColon = original.utf8.contains(UInt8(ascii: ":"))
            let argument = hasColon ? original.replacing(urlPassword) { "\($0.output.1):••••@" } : original
            let key = argument.components(separatedBy: "=")[0]
            let isAssignment = argument.contains("=") && !key.contains(":")
            if hasColon, !(isAssignment && isSensitive(key)), let match = argument.wholeMatch(of: header), isSensitive(match.output.2) {
                return "\(match.output.1): ••••"
            }
            if isSensitive(key) {
                if let equals = argument.firstIndex(of: "=") { return String(argument[...equals]) + "••••" }
                hideNext = true
            }
            return argument
        }
    }

    static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func security(pid: Int32, path: String?) -> [InspectionField] {
        var fields: [InspectionField] = []
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
            fields += [
                InspectionField(label: "Effective UID / GID", value: "\(info.pbi_uid) / \(info.pbi_gid)"),
                InspectionField(label: "Real UID / GID", value: "\(info.pbi_ruid) / \(info.pbi_rgid)")
            ]
        }
        guard let path else { return fields }
        let signature = ProcessProvenanceResolver.signature(path: path)
        fields += [
            InspectionField(label: "Executable signature", value: signature.trustDescription),
            InspectionField(label: "Signing identifier", value: signature.identifier ?? "Unavailable"),
            InspectionField(label: "Team", value: signature.teamIdentifier ?? "Unavailable"),
            InspectionField(label: "Certificate", value: signature.certificateName ?? "Unavailable"),
            InspectionField(label: "Hardened runtime", value: signature.trust == .unavailable ? "Unavailable" : signature.hardenedRuntime ? "Yes" : "No")
        ]
        var code: SecStaticCode?
        var information: CFDictionary?
        if SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
           let code,
           SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
           let dict = information as? [String: Any] {
            let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
            fields.append(InspectionField(label: "Sandbox entitlement", value: (entitlements["com.apple.security.app-sandbox"] as? Bool) == true ? "Yes" : "No"))
            for key in entitlements.keys.sorted() {
                fields.append(InspectionField(label: key, value: String(describing: entitlements[key]!)))
            }
        }
        return fields
    }

    static func logArguments(identity: ProcessIdentity, since: Date, severity: String) -> [String] {
        let start = max(since, identity.startTime)
        var predicate = "processID == \(identity.pid)"
        if severity == "Errors" { predicate += " AND (messageType == error OR messageType == fault)" }
        return ["show", "--style", "ndjson", "--start", "@\(Int64(ceil(start.timeIntervalSince1970)))", "--predicate", predicate, "--info", "--debug"]
    }

    static func logLines(_ output: String, filter: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            guard let data = String(line).data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = object["eventMessage"] as? String else { return nil }
            let text = "\(object["timestamp"] ?? "") [\(object["messageType"] ?? "Default")] \(message)"
            return filter.isEmpty || text.localizedCaseInsensitiveContains(filter) ? text : nil
        }
    }

    static func matches(_ item: StartupItem, process: ProcessMetrics) -> Bool {
        if item.pid == process.identity.pid { return true }
        guard let path = process.executablePath else { return false }
        if item.program == path { return true }
        if let itemPath = item.path, itemPath.hasSuffix(".app") {
            return path.hasPrefix(itemPath + "/")
        }
        return false
    }
}


/// A File Activity trace longer than the helper's fixed five seconds, built from consecutive segments. The helper
/// protocol stays unchanged; each segment repeats its own PID and start-time check, and there are short gaps between
/// segments, so the result is labeled as segmented rather than continuous.
enum FileActivityTrace {
    static let outputLimit = 4 * 1_048_576
    /// The helper releases its single-capture gate just after replying, so an immediate follow-up can be refused.
    static let retries = 5
    static let retryDelay: TimeInterval = 0.2

    typealias Segment = @Sendable () async -> FileActivityPayload?
    typealias Wait = @Sendable (TimeInterval) async throws -> Void

    /// Returns nil when the first segment gets no answer (helper missing or outdated).
    static func capture(segments: Int, isCurrent: @escaping @Sendable () -> Bool, segment: Segment,
                        wait: Wait = { try await Task.sleep(for: .seconds($0)) },
                        progress: @MainActor (Int) -> Void = { _ in }) async -> FileActivityPayload? {
        var output = ""
        for index in 1...max(1, segments) {
            guard !Task.isCancelled else { break }
            guard isCurrent() else {
                return FileActivityPayload(output: output, error: "The process exited or its PID was reused; the trace stops after \(index - 1) segments.")
            }
            await progress(index)
            var result = await segment()
            var attempts = 0
            while result == nil, index > 1, attempts < retries, !Task.isCancelled {
                attempts += 1
                do { try await wait(retryDelay) } catch { break }
                result = await segment()
            }
            guard let result else {
                if index == 1 { return nil }
                return FileActivityPayload(output: output, error: "The helper stopped answering after \(index - 1) segments.")
            }
            if segments > 1 { output += "--- Segment \(index) of \(segments) ---\n" }
            output += result.output
            if !output.hasSuffix("\n") && !output.isEmpty { output += "\n" }
            if output.utf8.count > outputLimit {
                return FileActivityPayload(output: String(decoding: output.utf8.prefix(outputLimit), as: UTF8.self),
                                           error: "Output limited to 4 MB; the trace stopped after \(index) segments.")
            }
            if let error = result.error { return FileActivityPayload(output: output, error: error) }
        }
        return FileActivityPayload(output: output)
    }
}
