import Foundation

enum BrewKind: String, CaseIterable, Sendable {
    case formula, cask
    var flag: String { "--\(rawValue)" }
    var label: String { self == .formula ? "Tool" : "App" }
}

struct BrewPackage: Identifiable, Sendable {
    let name: String
    let fullName: String
    let kind: BrewKind
    let description: String
    let installedVersion: String
    let availableVersion: String?
    let pinned: Bool
    var id: String { "\(kind.rawValue):\(fullName)" }
    var isOutdated: Bool { availableVersion != nil }
    func arguments(_ verb: String) -> [String] { [verb, kind.flag, fullName] }
}

enum BrewPackageAction: String, CaseIterable {
    case upgrade, reinstall, uninstall, pin, unpin

    var title: String { self == .upgrade ? "Update" : rawValue.capitalized }

    func isAvailable(for package: BrewPackage) -> Bool {
        switch self {
        case .upgrade: package.isOutdated && !package.pinned
        case .pin: package.kind == .formula && !package.pinned
        case .unpin: package.kind == .formula && package.pinned
        case .reinstall, .uninstall: true
        }
    }

    func operation(for package: BrewPackage) -> BrewOperation {
        var operation = BrewOperation(title: "\(title) \(package.name)?", arguments: package.arguments(rawValue))
        operation.confirmationLabel = title
        operation.destructive = self == .uninstall
        switch self {
        case .uninstall:
            operation.explanation = "Homebrew will remove this package and run its uninstall steps. Files are not moved to the Trash. Homebrew may refuse removal if installed packages depend on it."
        case .reinstall:
            operation.explanation = "Homebrew will uninstall and reinstall this package. It may download software, update dependents and clean up old versions."
        case .pin:
            operation.explanation = "Hold this tool at its current version during Homebrew upgrades."
        case .unpin:
            operation.explanation = "Allow Homebrew to upgrade this tool again."
        case .upgrade: break
        }
        return operation
    }
}

enum BrewPackageRead: String, CaseIterable, Identifiable, Sendable {
    case info = "Info", files = "Installed files"
    var id: String { rawValue }

    func arguments(for package: BrewPackage) -> [String] {
        switch self {
        case .info: package.arguments("info")
        case .files: ["list", "--verbose", package.kind.flag, package.fullName]
        }
    }
}

struct BrewService: Decodable, Identifiable, Sendable {
    let name: String
    let status: String
    let user: String?
    var id: String { name }
}

struct BrewSnapshot: Sendable {
    var packages: [BrewPackage]?
    var updatesKnown = false
    var services: [BrewService]?
    var cleanup: String?
    var managedBytes: UInt64?
    var warnings: [String] = []
    var timestamp = Date()
    var updateCount: Int? { updatesKnown ? packages?.filter(\.isOutdated).count : nil }
}

struct BrewCollector: Sendable {
    typealias Runner = @Sendable (String, [String]) async -> CommandRunner.Result
    var run: Runner = { executable, arguments in
        // GUI apps inherit a minimal PATH. Disable background network refresh and analytics.
        let readOnly = ["info", "list", "outdated", "search", "--prefix"].contains(arguments.first ?? "") ||
            arguments.contains("--dry-run") || arguments.prefix(2) == ["services", "list"] || executable == "/usr/bin/du"
        return await CommandRunner.run("/usr/bin/env", [
            "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1",
            "HOMEBREW_NO_ENV_HINTS=1", "HOMEBREW_NO_ASK=1", "HOMEBREW_NO_COLOR=1",
            "PATH=\(URL(fileURLWithPath: executable).deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            executable
        ] + arguments, timeout: readOnly ? 90 : nil, outputLimit: 16_000_000, cancellable: readOnly)
    }

    static func executable() -> String? {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/brew" }
        return (["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] + path)
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func checked(_ result: CommandRunner.Result) throws -> String {
        guard result.status == 0, !result.timedOut, !result.truncated, !result.cancelled else {
            let message = result.timedOut ? "Homebrew timed out." :
                result.truncated ? "Homebrew output exceeded the collection limit." :
                result.cancelled ? "Homebrew command cancelled." : result.error + result.output
            throw BrewError(message: message.isEmpty ? "Homebrew exited with status \(result.status)." : message)
        }
        return result.output
    }

    private struct Info: Decodable {
        struct Formula: Decodable {
            struct Version: Decodable { let version: String }
            let name: String
            let full_name: String
            let desc: String?
            let installed: [Version]
            let pinned: Bool?
        }
        struct Cask: Decodable {
            let token: String
            let full_token: String?
            let tap: String?
            let desc: String?
            let installed: String?
        }
        let formulae: [Formula]
        let casks: [Cask]
    }

    private struct Outdated: Decodable {
        struct Entry: Decodable {
            let name: String
            let current_version: String
            let pinned: Bool?
        }
        let formulae: [Entry]
        let casks: [Entry]
    }

    static func packages(info: String, outdated: String?) throws -> [BrewPackage] {
        let info = try JSONDecoder().decode(Info.self, from: Data(info.utf8))
        let updates = try outdated.map { try JSONDecoder().decode(Outdated.self, from: Data($0.utf8)) }
        let formulae = info.formulae.map { formula in
            let update = updates?.formulae.first { $0.name == formula.full_name }
            return BrewPackage(name: formula.name, fullName: formula.full_name, kind: .formula,
                               description: formula.desc ?? "", installedVersion: formula.installed.map(\.version).joined(separator: ", "),
                               availableVersion: update?.current_version, pinned: formula.pinned ?? false)
        }
        let casks = info.casks.map { cask in
            let update = updates?.casks.first { $0.name == cask.token || $0.name == cask.full_token }
            let qualified = cask.full_token ?? cask.tap.map { "\($0)/\(cask.token)" } ?? cask.token
            return BrewPackage(name: cask.token, fullName: qualified, kind: .cask,
                               description: cask.desc ?? "", installedVersion: cask.installed ?? "Unknown",
                               availableVersion: update?.current_version, pinned: update?.pinned ?? false)
        }
        return (formulae + casks).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func collect(executable: String, details: Bool, section: BrewSection = .installed) async -> BrewSnapshot {
        var snapshot = BrewSnapshot()
        var outdated: String?
        do { outdated = try Self.checked(await run(executable, ["outdated", "--json=v2"])) }
        catch { snapshot.warnings.append("Updates unavailable: \(error.localizedDescription)") }
        do {
            let info = try Self.checked(await run(executable, ["info", "--json=v2", "--installed"]))
            do {
                snapshot.packages = try Self.packages(info: info, outdated: outdated)
                snapshot.updatesKnown = outdated != nil
            } catch {
                snapshot.packages = try Self.packages(info: info, outdated: nil)
                snapshot.warnings.append("Updates unavailable: \(error.localizedDescription)")
            }
        } catch { snapshot.warnings.append("Installed packages unavailable: \(error.localizedDescription)") }
        guard details, !Task.isCancelled else { return snapshot }
        if section == .services {
            do {
                let output = try Self.checked(await run(executable, ["services", "list", "--json"]))
                snapshot.services = try JSONDecoder().decode([BrewService].self, from: Data(output.utf8))
            } catch { snapshot.warnings.append("Services unavailable: \(error.localizedDescription)") }
        }
        if section == .cleanup {
            do { snapshot.cleanup = try Self.checked(await run(executable, ["cleanup", "--dry-run"])) }
            catch { snapshot.warnings.append("Cleanup estimate unavailable: \(error.localizedDescription)") }
            do {
                let prefix = try Self.checked(await run(executable, ["--prefix"])).trimmingCharacters(in: .whitespacesAndNewlines)
                guard prefix.hasPrefix("/") else { throw BrewError(message: "Invalid Homebrew prefix.") }
                let sizes = try Self.checked(await run("/usr/bin/du", ["-sk", "\(prefix)/Cellar"]))
                if let kilobytes = sizes.split(whereSeparator: \.isWhitespace).first.flatMap({ UInt64($0) }),
                   kilobytes <= UInt64.max / 1024 {
                    snapshot.managedBytes = kilobytes * 1024
                }
            } catch { snapshot.warnings.append("Tool storage unavailable: \(error.localizedDescription)") }
        }
        return snapshot
    }

    func inspect(executable: String, package: BrewPackage, read: BrewPackageRead) async throws -> String {
        try Self.checked(await run(executable, read.arguments(for: package)))
    }

    func search(executable: String, query: String, kind: BrewKind) async throws -> [BrewPackage] {
        let output = try Self.checked(await run(executable, ["search", kind.flag, "--", query]))
        // Non-interactive search returns one package name per line.
        return output.split(whereSeparator: \.isNewline).map(String.init).filter {
            !$0.isEmpty && !$0.contains(where: \.isWhitespace) && !$0.hasPrefix("==>")
        }.map { BrewPackage(name: $0, fullName: $0, kind: kind, description: "", installedVersion: "",
                            availableVersion: nil, pinned: false) }
    }
}

struct BrewError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct BrewOperation: Identifiable {
    var id: String { arguments.joined(separator: " ") }
    let title: String
    let arguments: [String]
    var confirmationLabel = "Run"
    var destructive = false
    var explanation: String?
}

enum BrewSection: String, CaseIterable, Sendable {
    case installed = "Installed", updates = "Updates", unused = "Not used lately"
    case services = "Services", cleanup = "Clean up", discover = "Find packages"
}
