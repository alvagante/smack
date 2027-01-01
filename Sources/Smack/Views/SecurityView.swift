import SwiftUI

extension PostureStatus {
    var title: String {
        switch self {
        case .pass: "Passed"
        case .warn: "Warning"
        case .fail: "Failed"
        case .unknown: "Unknown"
        }
    }

    var color: Color {
        switch self {
        case .pass: .green
        case .warn: .orange
        case .fail: .red
        case .unknown: .secondary
        }
    }

    var systemImage: String {
        switch self {
        case .pass: "checkmark.shield.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.octagon.fill"
        case .unknown: "questionmark.circle"
        }
    }

    /// Lower sorts first: problems before unknowns before passes.
    var severityRank: Int {
        switch self {
        case .fail: 0
        case .warn: 1
        case .unknown: 2
        case .pass: 3
        }
    }
}

extension PostureArea {
    var title: String {
        switch self {
        case .system: "System Protection"
        case .network: "Network Services"
        case .privacy: "Privacy"
        }
    }

    var systemImage: String {
        switch self {
        case .system: "lock.shield"
        case .network: "network"
        case .privacy: "hand.raised"
        }
    }
}

extension PostureCheck {
    /// Human-readable name for the check identifier.
    var title: String {
        switch id {
        case "sip": "System Integrity Protection"
        case "authenticated-root": "Authenticated Root Volume"
        case "filevault": "FileVault"
        case "gatekeeper": "Gatekeeper"
        case "firewall": "Firewall"
        case "firewall-stealth": "Firewall Stealth Mode"
        case "auto-update": "Automatic Updates"
        case "xprotect": "XProtect"
        case "mdm": "MDM Enrollment"
        case "config-profiles": "Configuration Profiles"
        case "system-extensions": "System Extensions"
        case "remote-login": "Remote Login (SSH)"
        case "screen-sharing": "Screen Sharing"
        case "file-sharing": "File Sharing"
        case "auto-login": "Automatic Login"
        case "guest": "Guest Account"
        case "lockdown": "Lockdown Mode"
        case "tcc-user": "Privacy Permissions (User)"
        case "tcc-system": "Privacy Permissions (System)"
        default: id
        }
    }
}

struct SecurityView: View {
    @ObservedObject var store: MonitorStore

    var body: some View {
        VStack(spacing: 0) {
            DetailPageHeader(padding: MonitorStyle.spacing) {
                ResourceTitle(title: "Security", systemImage: "shield", color: AppRoute.security.tint, subtitle: "macOS security and privacy settings")
            } actions: {
                if let timestamp = store.posture?.timestamp {
                    Text(Formatting.dated(Calendar.current.isDateInToday(timestamp)
                         ? timestamp.formatted(date: .omitted, time: .shortened)
                         : timestamp.formatted(date: .abbreviated, time: .shortened), timestamp))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .help("Last checked \(timestamp.formatted())")
                }
            } overview: {
                ResourceStatsRow(headline: store.posture.map { String($0.checks.filter { $0.status == .pass }.count) } ?? "–",
                                 unit: store.posture.map { "of \($0.checks.count) passed" }, stats: stats, headlineWidth: 150)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let snapshot = store.posture {
                        ForEach([PostureArea.system, .network, .privacy], id: \.self) { area in
                            let checks = snapshot.checks.filter { $0.area == area && $0.status != .unknown }.sorted { $0.status.severityRank < $1.status.severityRank }
                            if !checks.isEmpty {
                                Label(area.title, systemImage: area.systemImage).font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                                    ForEach(checks) { PostureCheckCard(check: $0) }
                                }
                            }
                        }
                        let unknown = snapshot.checks.filter { $0.status == .unknown }
                        if !unknown.isEmpty {
                            Label("Could not be checked", systemImage: PostureStatus.unknown.systemImage).font(.headline)
                            UnknownChecksCard(groups: PostureAdviceGroup.groups(unknown))
                        }
                    } else {
                        ContentUnavailableView(
                            "Awaiting Checks",
                            systemImage: "shield",
                            description: Text("Awaiting scheduled collection. Configure posture checks in Security > Settings.")
                        )
                    }
                    Text("Offline observations, collected after 60 seconds and on the configured background schedule. Unknown means the setting could not be verified. Smack never changes security settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding([.horizontal, .bottom])
            }
        }
    }

    private var stats: [ResourceStat] {
        func count(_ status: PostureStatus) -> String {
            store.posture.map { String($0.checks.filter { $0.status == status }.count) } ?? "–"
        }
        return [
            ResourceStat(title: "Warnings", systemImage: PostureStatus.warn.systemImage, value: count(.warn), color: .orange),
            ResourceStat(title: "Failed", systemImage: PostureStatus.fail.systemImage, value: count(.fail), color: .red),
            ResourceStat(title: "Unknown", systemImage: PostureStatus.unknown.systemImage, value: count(.unknown),
                         help: "Settings that could not be verified, for example without Full Disk Access.", color: .gray),
        ]
    }
}

/// Checks that share the same advice, so it is given once.
struct PostureAdviceGroup: Equatable {
    var checks: [PostureCheck]
    var remediation: String? { checks.first?.remediation }
    var settingsURL: URL? { checks.first?.settingsURL }

    /// In order of first appearance.
    static func groups(_ checks: [PostureCheck]) -> [PostureAdviceGroup] {
        checks.reduce(into: []) { groups, check in
            if let index = groups.firstIndex(where: { $0.remediation == check.remediation && $0.settingsURL == check.settingsURL }) {
                groups[index].checks.append(check)
            } else {
                groups.append(PostureAdviceGroup(checks: [check]))
            }
        }
    }
}

private struct UnknownChecksCard: View {
    let groups: [PostureAdviceGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(groups.indices, id: \.self) { index in
                let group = groups[index]
                if index > 0 { Divider() }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(group.checks) { check in
                        GridRow {
                            Text(check.title).font(.callout.weight(.medium))
                            VStack(alignment: .leading, spacing: 2) {
                                Text([check.summary, check.reason].compactMap { $0 }.joined(separator: ": "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if !check.evidence.isEmpty, check.evidence != check.summary {
                                    DisclosureGroup("Evidence") {
                                        Text(check.evidence).font(.caption.monospaced()).textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }.font(.caption)
                                }
                            }
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    if let remediation = group.remediation { Text(remediation).foregroundStyle(.secondary) }
                    if let url = group.settingsURL { Link("Open security settings", destination: url) }
                }.font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct PostureCheckCard: View {
    let check: PostureCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: check.status.systemImage).foregroundStyle(check.status.color)
                Text(check.title).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                Text(check.status.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(check.status.color)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(check.status.color.opacity(0.15), in: Capsule())
            }
            Text(check.summary).font(.callout).lineLimit(3)
            if let reason = check.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
            if !check.evidence.isEmpty, check.evidence != check.summary {
                DisclosureGroup("Evidence") {
                    Text(check.evidence)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
            if check.status != .pass {
                if let remediation = check.remediation { Text(remediation).font(.caption).foregroundStyle(.secondary) }
                if let url = check.settingsURL { Link("Open security settings", destination: url).font(.caption) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).stroke(check.status.color.opacity(check.status == .pass ? 0.08 : 0.35), lineWidth: 1)
        }
    }
}
