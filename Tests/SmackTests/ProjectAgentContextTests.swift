import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Smack

struct ProjectAgentContextTests {
    @Test func agentGroupsStartCollapsedAndScopeGroupsStartExpanded() {
        var toggled: Set<String> = []
        #expect(!ProjectAgentDisclosure.agent.isExpanded("claude", toggled: toggled))
        #expect(ProjectAgentDisclosure.scope.isExpanded("claude:User", toggled: toggled))

        ProjectAgentDisclosure.agent.set("claude", expanded: true, toggled: &toggled)
        #expect(ProjectAgentDisclosure.agent.isExpanded("claude", toggled: toggled))
        ProjectAgentDisclosure.agent.set("claude", expanded: false, toggled: &toggled)
        #expect(!ProjectAgentDisclosure.agent.isExpanded("claude", toggled: toggled))
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("smack-project-context-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func discoversUserAndProjectFilesAndMergesInstructionsInScopeOrder() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("home")
        let project = fixture.appendingPathComponent("project")
        let userInstructions = home.appendingPathComponent(".claude/CLAUDE.md")
        let userSkill = home.appendingPathComponent(".claude/skills/review/SKILL.md")
        let projectInstructions = project.appendingPathComponent("CLAUDE.md")
        let projectRule = project.appendingPathComponent(".claude/rules/local.md")
        let projectSkill = project.appendingPathComponent(".claude/skills/test/SKILL.md")
        let skillReference = userSkill.deletingLastPathComponent().appendingPathComponent("reference.md")
        let skillScript = userSkill.deletingLastPathComponent().appendingPathComponent("scripts/review.py")
        let metadata = userSkill.deletingLastPathComponent().appendingPathComponent(".DS_Store")
        try write("User instructions", to: userInstructions)
        try write("---\nname: review\ndescription: Use when reviewing code\n---\nFull review instructions", to: userSkill)
        try write("Project instructions", to: projectInstructions)
        try write("Project rule", to: projectRule)
        try write("---\nname: test\ndescription: Use when writing tests\n---\nFull test instructions", to: projectSkill)
        try write("Reference loaded by the skill on demand", to: skillReference)
        try write("print('not context')", to: skillScript)
        try write("not context", to: metadata)

        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: definition.id, name: definition.name, roots: [home.appendingPathComponent(".claude")],
            executable: "/usr/local/bin/claude", artifacts: [
                AgentArtifact(url: userInstructions, category: .instructions, isDirectory: false),
                AgentArtifact(url: userInstructions, category: .configuration, isDirectory: false),
                AgentArtifact(url: userSkill.deletingLastPathComponent().deletingLastPathComponent(), category: .skills, isDirectory: true),
                AgentArtifact(url: home.appendingPathComponent(".claude/settings.json"), category: .configuration, isDirectory: false),
            ])
        let context = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(context.files.map(\.url) == [userInstructions, projectInstructions, projectRule, userSkill, skillReference, projectSkill])
        #expect(context.files.filter(\.includedInDefaultContext).map(\.url) == [userInstructions, projectInstructions, projectRule])
        #expect(context.files(for: .user).map(\.url) == [userInstructions, userSkill, skillReference])
        #expect(context.files(for: .project).map(\.url) == [projectInstructions, projectRule, projectSkill])
        #expect(context.skillSummaryFiles.map(\.url) == [userSkill, projectSkill])
        #expect(context.files.allSatisfy { $0.url.path != home.appendingPathComponent(".claude/settings.json").path })
        #expect(!context.files.map(\.url).contains(skillScript))
        #expect(!context.files.map(\.url).contains(metadata))
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text.contains("User instructions\n"))
        #expect(merged.text.contains("Project instructions\n"))
        #expect(merged.text.contains("Project rule"))
        #expect(merged.text.contains("- review: Use when reviewing code"))
        #expect(merged.text.contains("- test: Use when writing tests"))
        #expect(!merged.text.contains("Contents of"))
        #expect(!merged.text.contains(userInstructions.path))
        #expect(merged.segments.map(\.url).prefix(3) == [userInstructions, projectInstructions, projectRule])
        #expect(merged.segments.first { $0.url == userInstructions }?.text == "User instructions")
        #expect(merged.text == "User instructions\n\nProject instructions\n\nProject rule\n\n- review: Use when reviewing code\n- test: Use when writing tests")
        #expect(!merged.text.contains("Full review instructions"))
        #expect(!merged.text.contains("Full test instructions"))
        #expect(merged.text.range(of: "User instructions")!.lowerBound < merged.text.range(of: "Project instructions")!.lowerBound)
        #expect(merged.unreadableFiles.isEmpty)
        #expect(merged.byteCount == UInt64(merged.text.utf8.count))
    }

    @Test func findsStandardRootInstructionsEvenWhenAgentHasNoUserDirectory() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let instructions = project.appendingPathComponent("AGENTS.md")
        let override = project.appendingPathComponent("AGENTS.override.md")
        try write("Base", to: instructions)
        try write("Override", to: override)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "codex" })
        let agent = InstalledAgent(id: definition.id, name: definition.name, roots: [], executable: "/usr/local/bin/codex", artifacts: [])
        var reader = ProjectAgentContextReader()
        reader.home = fixture.appendingPathComponent("home")
        let context = reader.inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(context.files.map(\.url) == [override, instructions])
        #expect(context.defaultContextFiles.map(\.url) == [override])
        #expect(context.files.first { $0.url == instructions }?.inclusionNote == "Replaced by AGENTS.override.md: only the first file found is loaded")
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text == "Override")
    }

    @Test func skillSummaryParsesQuotesAndFoldedDescriptionsWithoutBody() throws {
        let summary = try #require(ProjectAgentSkillSummary.parse("""
            ---
            name: "release-checks"
            description: >-
              Use when preparing a release.
              Checks version numbers and changelogs.
            license: MIT
            ---
            Full instructions must not be included.
            """))
        #expect(summary.name == "release-checks")
        #expect(summary.description == "Use when preparing a release. Checks version numbers and changelogs.")
        let escaped = try #require(ProjectAgentSkillSummary.parse("---\nname: r\ndescription: \"Asks to \\\"review X\\\"\"\n---\n"))
        #expect(escaped.description == "Asks to \"review X\"")
    }

    @Test func claudeLoadsAgentsFilesWhenNoProjectClaudeFileExists() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let agents = project.appendingPathComponent("AGENTS.md")
        let nestedAgents = project.appendingPathComponent(".claude/AGENTS.md")
        try write("Shared root instructions", to: agents)
        try write("Shared nested instructions", to: nestedAgents)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: "/usr/local/bin/claude", artifacts: [])
        let context = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(context.files(for: .project).map(\.url) == [agents, nestedAgents])
        #expect(context.defaultContextFiles.map(\.url) == [agents, nestedAgents])
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text.contains("Shared root instructions"))
        #expect(merged.text.contains("Shared nested instructions"))
    }

    @Test func claudeFilesSuppressAgentsFallbackIncludingFromAncestors() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let ancestorClaude = fixture.appendingPathComponent("CLAUDE.md")
        let agents = project.appendingPathComponent("AGENTS.md")
        try write("Ancestor Claude instructions", to: ancestorClaude)
        try write("Shared instructions", to: agents)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: "/usr/local/bin/claude", artifacts: [])
        let context = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(context.defaultContextFiles.map(\.url) == [ancestorClaude])
        #expect(context.files.first { $0.url == agents }?.includedInDefaultContext == false)
        #expect(context.files.first { $0.url == agents }?.inclusionNote == "Not loaded by default because a project CLAUDE.md is present")
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text.contains("Ancestor Claude instructions"))
        #expect(!merged.text.contains("Shared instructions"))
    }

    @Test func claudeConfiguredModesControlAgentsAndClaudeFiles() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("home")
        let project = fixture.appendingPathComponent("project")
        let claude = project.appendingPathComponent("CLAUDE.md")
        let agents = project.appendingPathComponent("AGENTS.md")
        let settings = home.appendingPathComponent(".claude/settings.json")
        try write("Claude instructions", to: claude)
        try write("Shared instructions", to: agents)
        try write(#"{"pluginConfigs":{"cc-plugin-agents-md@builtin":{"options":{"instructionFiles":"claude-md-and-agents-md"}}}}"#, to: settings)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [home.appendingPathComponent(".claude")],
            executable: "/usr/local/bin/claude", artifacts: [AgentArtifact(url: settings, category: .configuration, isDirectory: false)])
        let context = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(context.defaultContextFiles.map(\.url) == [claude, agents])
        #expect(context.selectionNote == "Project instructions: claude-md-and-agents-md")
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text.contains("Claude instructions"))
        #expect(merged.text.contains("Shared instructions"))

        for (mode, expected) in [("claude-md", [claude]), ("managed-only", [])] {
            try write(#"{"pluginConfigs":{"agents-md@builtin":{"options":{"instructionFiles":""# + mode + #""}}}}"#, to: settings)
            let selected = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)
            #expect(selected.defaultContextFiles.map(\.url) == expected, "\(mode)")
            #expect(selected.files.first { $0.url == agents }?.includedInDefaultContext == false, "\(mode)")
        }
    }

    @Test func defaultContextReportsFilesThatCannotBeRead() throws {
        let missing = URL(fileURLWithPath: "/missing/AGENTS.md")
        let context = ProjectAgentContext(agentID: "codex", name: "Codex", files: [
            ProjectAgentFile(url: missing, category: .instructions, scope: .project, includedInDefaultContext: true),
        ], truncated: false)
        let merged = ProjectAgentContextReader().defaultContext(for: context)
        #expect(merged.text.isEmpty)
        #expect(merged.unreadableFiles == [missing])
    }

    @Test func claudeExpandsAtImportsOutsideCodeAndStopsOnCycles() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("home")
        let project = fixture.appendingPathComponent("project")
        let claude = project.appendingPathComponent("CLAUDE.md")
        let context = project.appendingPathComponent("CONTEXT.md")
        let nested = project.appendingPathComponent("docs/nested.md")
        let shared = home.appendingPathComponent("shared.md")
        let ignored = project.appendingPathComponent("ignored.md")
        try write("@CONTEXT.md\nSee @~/shared.md. Ping a@b.com or @types/node.\n```\n@ignored.md\n```\nInline `@ignored.md`\n", to: claude)
        try write("Glossary\n@docs/nested.md\n@CLAUDE.md\n", to: context)
        try write("Nested", to: nested)
        try write("Shared", to: shared)
        try write("Never imported", to: ignored)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: nil, artifacts: [])
        var reader = ProjectAgentContextReader()
        reader.home = home
        let result = reader.inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(result.files.map(\.url) == [claude, context, nested, shared])
        #expect(result.defaultContextFiles.map(\.url) == [claude, context, nested, shared])
        #expect(result.files.first { $0.url == context }?.inclusionNote == "Imported by CLAUDE.md")
        #expect(result.files.first { $0.url == nested }?.inclusionNote == "Imported by CONTEXT.md")
        let merged = reader.defaultContext(for: result)
        #expect(merged.segments.first { $0.url == context }?.text == "Glossary\n@docs/nested.md\n@CLAUDE.md")
        #expect(merged.segments.first { $0.url == context }?.note == "Imported by CLAUDE.md")
        #expect(!merged.text.contains("Never imported"))
    }

    @Test func importsFromAFileThatIsNotLoadedAreListedButNotLoaded() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let claude = project.appendingPathComponent("CLAUDE.md")
        let agents = project.appendingPathComponent("AGENTS.md")
        let extra = project.appendingPathComponent("extra.md")
        try write("Claude", to: claude)
        try write("@extra.md", to: agents)
        try write("Extra", to: extra)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: nil, artifacts: [])
        let result = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(result.defaultContextFiles.map(\.url) == [claude])
        #expect(result.files.first { $0.url == extra }?.includedInDefaultContext == false)
    }

    @Test func projectFilesSurviveAFullUserLibraryAndHiddenFoldersAreSkipped() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("home")
        let project = fixture.appendingPathComponent("project")
        let rules = home.appendingPathComponent(".claude/rules")
        for index in 0..<210 { try write("Rule \(index)", to: rules.appendingPathComponent("rule-\(index).md")) }
        let staged = home.appendingPathComponent(".claude/skills/synced/.staging/1/.replaced/SKILL.md")
        try write("---\nname: stale\ndescription: Replaced copy\n---\n", to: staged)
        let projectClaude = project.appendingPathComponent("CLAUDE.md")
        let projectSkill = project.appendingPathComponent(".claude/skills/local/SKILL.md")
        try write("Project", to: projectClaude)
        try write("---\nname: local\ndescription: Project skill\n---\n", to: projectSkill)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [home.appendingPathComponent(".claude")],
            executable: nil, artifacts: [
                AgentArtifact(url: rules, category: .instructions, isDirectory: true),
                AgentArtifact(url: home.appendingPathComponent(".claude/skills"), category: .skills, isDirectory: true),
            ])
        let result = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(result.truncated)
        #expect(result.files(for: .user).count == 200)
        #expect(result.files.contains { $0.url == projectClaude })
        #expect(result.files.contains { $0.url == projectSkill })
        #expect(!result.files.contains { $0.url.path.contains("/.staging/") })
    }

    @Test func commandsAgentsAndMemoryJoinTheDefaultContext() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("home")
        let project = fixture.appendingPathComponent("project")
        let command = project.appendingPathComponent(".claude/commands/release-video.md")
        let subagent = home.appendingPathComponent(".claude/agents/reviewer.md")
        try write("---\ndescription: Prepare the release video\n---\nBody", to: command)
        try write("---\nname: reviewer\ndescription: >-\n  Reviews code\n  carefully\n---\nBody", to: subagent)
        let key = String(project.standardizedFileURL.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let memory = home.appendingPathComponent(".claude/projects/\(key)/memory/MEMORY.md")
        let memoryLines = (1...250).map { "- entry \($0)" }.joined(separator: "\n")
        try write(memoryLines, to: memory)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [home.appendingPathComponent(".claude")],
            executable: nil, artifacts: [
                AgentArtifact(url: home.appendingPathComponent(".claude/agents"), category: .extensions, isDirectory: true),
                AgentArtifact(url: home.appendingPathComponent(".claude/projects"), category: .sessions, isDirectory: true),
            ])
        let reader = ProjectAgentContextReader()
        let result = reader.inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(result.files.first { $0.url == command }?.summary == .command)
        #expect(result.files.first { $0.url == subagent }?.summary == .subagent)
        #expect(result.files.first { $0.url.lastPathComponent == "MEMORY.md" }?.category == .memory)
        let merged = reader.defaultContext(for: result)
        #expect(merged.text.contains("- release-video: Prepare the release video"))
        #expect(merged.text.contains("- reviewer: Reviews code carefully"))
        #expect(merged.text.contains("- entry 200"))
        #expect(!merged.text.contains("- entry 201"))
        #expect(!merged.text.contains("Body"))
    }

    @Test func rulesScopedByPathsFrontmatterAreNotLoadedAtStartup() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let always = project.appendingPathComponent(".claude/rules/always.md")
        let scoped = project.appendingPathComponent(".claude/rules/swift.md")
        try write("Always", to: always)
        try write("---\npaths:\n  - \"**/*.swift\"\n---\nSwift only", to: scoped)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: nil, artifacts: [])
        let result = ProjectAgentContextReader().inspect(agent: agent, definition: definition, projectRoot: project.path)

        #expect(result.defaultContextFiles.map(\.url) == [always])
        #expect(result.files.first { $0.url == scoped }?.includedInDefaultContext == false)
    }

    @Test func inspectionReadsOnlyInstructionFilesAndOnlyForAgentsThatImport() throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var paths: [String] = []
            func add(_ path: String) { lock.lock(); paths.append(path); lock.unlock() }
            var all: [String] { lock.lock(); defer { lock.unlock() }; return paths }
        }
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        try write("Claude", to: project.appendingPathComponent("CLAUDE.md"))
        try write("Agents", to: project.appendingPathComponent("AGENTS.md"))
        try write("---\nname: s\ndescription: d\n---\n", to: project.appendingPathComponent(".claude/skills/s/SKILL.md"))
        let counter = Counter()
        var reader = ProjectAgentContextReader()
        reader.home = fixture.appendingPathComponent("home")
        reader.read = { counter.add($0.lastPathComponent); return try? String(contentsOf: $0, encoding: .utf8) }

        let codex = try #require(AgentDefinition.catalog.first { $0.id == "codex" })
        _ = reader.inspect(agent: InstalledAgent(id: "codex", name: "Codex", roots: [], executable: nil, artifacts: []),
                           definition: codex, projectRoot: project.path)
        #expect(counter.all.isEmpty)

        let claude = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        _ = reader.inspect(agent: InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: nil, artifacts: []),
                           definition: claude, projectRoot: project.path)
        #expect(!counter.all.contains("SKILL.md"))
        #expect(Set(counter.all) == ["CLAUDE.md", "AGENTS.md"])
    }

    @Test func followsSymlinkedSkillAndAgentFolders() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let project = fixture.appendingPathComponent("project")
        let shared = project.appendingPathComponent(".agents/skills/design")
        try write("---\nname: design\ndescription: Shared design skill\n---\n", to: shared.appendingPathComponent("SKILL.md"))
        let skills = project.appendingPathComponent(".claude/skills")
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: skills.appendingPathComponent("design").path,
                                                   withDestinationPath: "../../.agents/skills/design")
        let home = fixture.appendingPathComponent("home")
        let realAgents = fixture.appendingPathComponent("elsewhere/agents")
        try write("---\nname: helper\ndescription: Linked agent\n---\n", to: realAgents.appendingPathComponent("helper.md"))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home.appendingPathComponent(".claude/agents").path,
                                                   withDestinationPath: realAgents.path)
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [], executable: nil, artifacts: [
            AgentArtifact(url: home.appendingPathComponent(".claude/agents"), category: .extensions, isDirectory: true),
        ])
        let reader = ProjectAgentContextReader()
        let result = reader.inspect(agent: agent, definition: definition, projectRoot: project.path)

        let merged = reader.defaultContext(for: result)
        #expect(merged.text.contains("- design: Shared design skill"))
        #expect(merged.text.contains("- helper: Linked agent"))
    }

    @Test func omittedContextNamesWhatCannotBeShown() {
        let claude = ProjectAgentOmittedContext.items(forAgent: "claude").map(\.title)
        #expect(claude.contains("System prompt and tool definitions"))
        #expect(claude.contains("Environment and git snapshot"))
        #expect(claude.contains("MCP servers"))
        #expect(claude.contains("Plugin skills, commands and agents"))
        #expect(!ProjectAgentOmittedContext.items(forAgent: "codex").map(\.title).contains("Plugin skills, commands and agents"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMACK_UI_PREVIEWS"] != nil))
    @MainActor func defaultContextPreviewRendersBothColumns() throws {
        let root = "/Users/al/Documents/GITHUB/smack"
        let home = FileManager.default.homeDirectoryForCurrentUser
        let definition = try #require(AgentDefinition.catalog.first { $0.id == "claude" })
        func artifact(_ path: String, _ category: AgentCategory, _ directory: Bool) -> AgentArtifact {
            AgentArtifact(url: home.appendingPathComponent(path), category: category, isDirectory: directory)
        }
        let agent = InstalledAgent(id: "claude", name: "Claude Code", roots: [home.appendingPathComponent(".claude")], executable: nil, artifacts: [
            artifact(".claude/CLAUDE.md", .instructions, false), artifact(".claude/rules", .instructions, true),
            artifact(".claude/skills", .skills, true), artifact(".claude/agents", .extensions, true),
            artifact(".claude/projects", .sessions, true)])
        let reader = ProjectAgentContextReader()
        let context = reader.inspect(agent: agent, definition: definition, projectRoot: root)
        let merged = reader.defaultContext(for: context)
        let listings = ProjectAgentMergedContext(segments: merged.segments.filter { $0.summary != nil }.prefix(14).map { $0 },
                                                 unreadableFiles: [])
        for (scheme, shown, label) in [(ColorScheme.light, merged, "light"), (.dark, merged, "dark"), (.light, listings, "listings")] {
            let host = NSHostingView(rootView: ProjectAgentDefaultContextView(context: context, root: root, merged: shown)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme))
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: 960, height: label == "listings" ? 1000 : 1500)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("smack-default-context-\(label).png"))
        }
    }
}
