import Foundation
import Testing
@testable import Smack

/// Each agent's startup context as its upstream documentation describes it (docs/development/agent-context-sources.md).
struct ProjectAgentContextSpecTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("smack-agent-spec-" + UUID().uuidString)
        var home: URL { root.appendingPathComponent("home") }
        var project: URL { root.appendingPathComponent("project") }

        func write(_ text: String, _ path: String, in base: URL) throws {
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func home(_ text: String, _ path: String) throws { try write(text, path, in: home) }
        func project(_ text: String, _ path: String) throws { try write(text, path, in: project) }
        func remove() { try? FileManager.default.removeItem(at: root) }

        /// A path relative to the fixture, so expectations read as `home/.codex/AGENTS.md`.
        func name(_ url: URL) -> String { url.path.replacingOccurrences(of: root.path + "/", with: "") }

        func inspect(_ id: String, project override: URL? = nil) throws -> ProjectAgentContext {
            let definition = try #require(AgentDefinition.catalog.first { $0.id == id })
            var reader = ProjectAgentContextReader()
            reader.home = home
            let agent = InstalledAgent(id: id, name: definition.name, roots: [], executable: nil, artifacts: [])
            return reader.inspect(agent: agent, definition: definition, projectRoot: (override ?? project).path)
        }
        func loaded(_ context: ProjectAgentContext) -> [String] { context.defaultContextFiles.map { name($0.url) } }
        func summaries(_ context: ProjectAgentContext) -> [String] { context.files.filter { $0.summary != nil }.map { name($0.url) } }
    }

    private let skill = "---\nname: s\ndescription: A skill\n---\n"

    @Test func codexLoadsOverrideInsteadOfAgentsFileAtHomeAndInTheProject() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Base", ".codex/AGENTS.md"); try fx.home("Override", ".codex/AGENTS.override.md")
        try fx.project("Project", "AGENTS.md"); try fx.project("Project override", "AGENTS.override.md")
        try fx.home(skill, ".agents/skills/a/SKILL.md"); try fx.project(skill, ".agents/skills/b/SKILL.md")
        try fx.project(skill, ".codex/skills/c/SKILL.md"); try fx.project("name = \"helper\"", ".codex/agents/helper.toml")
        let context = try fx.inspect("codex")

        #expect(fx.loaded(context) == ["home/.codex/AGENTS.override.md", "project/AGENTS.override.md"])
        #expect(fx.summaries(context) == ["home/.agents/skills/a/SKILL.md", "project/.agents/skills/b/SKILL.md", "project/.codex/skills/c/SKILL.md"])
        #expect(context.files.contains { $0.url.lastPathComponent == "helper.toml" && $0.summary == nil })
    }

    @Test func geminiUsesConfiguredContextFileNamesAndImports() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home(#"{"context":{"fileName":["AGENTS.md","GEMINI.md"]}}"#, ".gemini/settings.json")
        try fx.home("Global", ".gemini/GEMINI.md")
        try fx.project("Agents\n@docs/extra.md", "AGENTS.md"); try fx.project("Gemini", "GEMINI.md")
        try fx.project("Extra", "docs/extra.md"); try fx.project("Ignored", "CLAUDE.md")
        try fx.project(skill, ".agents/skills/x/SKILL.md"); try fx.home(skill, ".gemini/skills/y/SKILL.md")
        try fx.project("description = \"Commit\"", ".gemini/commands/commit.toml")
        let context = try fx.inspect("gemini")

        #expect(fx.loaded(context) == ["home/.gemini/GEMINI.md", "project/AGENTS.md", "project/docs/extra.md", "project/GEMINI.md"])
        #expect(context.selectionNote?.contains("AGENTS.md, GEMINI.md") == true)
        #expect(fx.summaries(context) == ["home/.gemini/skills/y/SKILL.md", "project/.agents/skills/x/SKILL.md"])
        #expect(context.files.contains { $0.url.lastPathComponent == "commit.toml" })
    }

    @Test func geminiDefaultsToGeminiMdOnly() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("Gemini", "GEMINI.md"); try fx.project("Agents", "AGENTS.md")
        let context = try fx.inspect("gemini")

        #expect(fx.loaded(context) == ["project/GEMINI.md"])
        #expect(context.selectionNote == nil)
    }

    @Test func cursorLoadsOnlyAlwaysApplyRulesAndAgentsFiles() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("Agents", "AGENTS.md")
        try fx.project("---\nalwaysApply: true\n---\nAlways", ".cursor/rules/always.mdc")
        try fx.project("---\nglobs: [\"**/*.ts\"]\nalwaysApply: false\n---\nScoped", ".cursor/rules/scoped.mdc")
        try fx.project("---\ndescription: Use for API work\n---\nIntelligent", ".cursor/rules/api.mdc")
        try fx.project("Plain", ".cursor/rules/plain.md")
        try fx.project(skill, ".cursor/skills/a/SKILL.md"); try fx.home(skill, ".claude/skills/b/SKILL.md")
        let context = try fx.inspect("cursor")

        #expect(fx.loaded(context) == ["project/AGENTS.md", "project/.cursor/rules/always.mdc"])
        #expect(context.files.first { $0.url.lastPathComponent == "scoped.mdc" }?.inclusionNote == "Attached only when files matching its globs are in context")
        #expect(context.files.first { $0.url.lastPathComponent == "api.mdc" }?.inclusionNote == "Applied only when the agent judges its description relevant")
        #expect(context.files.first { $0.url.lastPathComponent == "plain.md" }?.includedInDefaultContext == false)
        #expect(fx.summaries(context).count == 2)
    }

    @Test func copilotLoadsRepositoryWideFilesAndOnlyUniversalPathInstructions() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Personal", ".copilot/copilot-instructions.md")
        try fx.project("Repo", ".github/copilot-instructions.md"); try fx.project("Agents\n@notes.md", "AGENTS.md")
        try fx.project("Notes", "notes.md")
        try fx.project("---\napplyTo: \"**/*.ts\"\n---\nTypeScript", ".github/instructions/ts.instructions.md")
        try fx.project("---\napplyTo: \"**\"\n---\nEverything", ".github/instructions/all.instructions.md")
        try fx.project(skill, ".github/skills/a/SKILL.md")
        let context = try fx.inspect("copilot")

        #expect(fx.loaded(context) == ["home/.copilot/copilot-instructions.md", "project/.github/copilot-instructions.md",
                                       "project/AGENTS.md", "project/notes.md", "project/.github/instructions/all.instructions.md"])
        #expect(context.files.first { $0.url.lastPathComponent == "ts.instructions.md" }?.inclusionNote == "Applies only to files matching **/*.ts")
    }

    @Test func copilotAndCursorReadTheCompatibilityFoldersOfOtherAgents() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("Rule", ".claude/rules/style.md")
        try fx.project("name: helper", ".claude/agents/helper.md"); try fx.project("name: coder", ".codex/agents/coder.md")
        let copilot = try fx.inspect("copilot")
        #expect(fx.loaded(copilot).contains("project/.claude/rules/style.md"))
        #expect(copilot.files.contains { fx.name($0.url) == "project/.claude/agents/helper.md" })

        let cursor = try fx.inspect("cursor")
        #expect(cursor.files.contains { fx.name($0.url) == "project/.codex/agents/coder.md" })
        #expect(!cursor.files.contains { fx.name($0.url) == "project/.claude/rules/style.md" })
    }

    @Test func kiroSteeringFollowsItsInclusionMode() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("Product", ".kiro/steering/product.md")
        try fx.project("---\ninclusion: always\n---\nTech", ".kiro/steering/tech.md")
        try fx.project("---\ninclusion: fileMatch\nfileMatchPattern: \"**/*.tsx\"\n---\nComponents", ".kiro/steering/components.md")
        try fx.project("---\ninclusion: manual\n---\nManual", ".kiro/steering/manual.md")
        try fx.project("Agents in steering", ".kiro/steering/AGENTS.md"); try fx.project("Root agents", "AGENTS.md")
        try fx.home("Global", ".kiro/steering/global.md"); try fx.project("# specs are not context", ".kiro/specs/feature/design.md")
        let context = try fx.inspect("kiro")

        #expect(Set(fx.loaded(context)) == ["home/.kiro/steering/global.md", "project/.kiro/steering/AGENTS.md", "project/.kiro/steering/product.md",
                                           "project/.kiro/steering/tech.md", "project/AGENTS.md"])
        #expect(!context.files.contains { $0.url.path.contains("/specs/") })
    }

    @Test func openCodePrefersAgentsFileInEachFolderAndFallsBackToClaudeFiles() throws {
        let fx = Fixture(); defer { fx.remove() }
        let repo = fx.home.appendingPathComponent("work/repo")
        try fx.home("Global Claude", ".claude/CLAUDE.md")
        try fx.home("Work agents", "work/AGENTS.md")
        try fx.write("Repo agents", "AGENTS.md", in: repo); try fx.write("Repo claude", "CLAUDE.md", in: repo)
        try fx.write(skill, ".claude/skills/a/SKILL.md", in: fx.home.appendingPathComponent("work"))
        try fx.write("---\ndescription: Reviews code\n---\n", ".opencode/agents/reviewer.md", in: repo)
        let context = try fx.inspect("opencode", project: repo)

        #expect(fx.loaded(context) == ["home/.claude/CLAUDE.md", "home/work/AGENTS.md", "home/work/repo/AGENTS.md"])
        #expect(context.files.first { $0.url.lastPathComponent == "CLAUDE.md" && $0.scope == .project }?.includedInDefaultContext == false)
        #expect(fx.summaries(context).contains("home/work/.claude/skills/a/SKILL.md"))
        #expect(context.files.first { $0.url.lastPathComponent == "reviewer.md" }?.summary == .subagent)
    }

    @Test func openCodeGlobalAgentsFileWinsOverTheClaudeFallback() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Global agents", ".config/opencode/AGENTS.md"); try fx.home("Global Claude", ".claude/CLAUDE.md")
        let context = try fx.inspect("opencode")

        #expect(fx.loaded(context) == ["home/.config/opencode/AGENTS.md"])
    }

    @Test func zedLoadsOnlyTheFirstProjectRulesFile() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Personal", ".config/zed/AGENTS.md")
        try fx.project("Rules", ".rules"); try fx.project("Agents", "AGENTS.md"); try fx.project("Claude", "CLAUDE.md")
        let context = try fx.inspect("zed")

        #expect(fx.loaded(context) == ["home/.config/zed/AGENTS.md", "project/.rules"])
        #expect(context.files.first { $0.url.lastPathComponent == "CLAUDE.md" }?.includedInDefaultContext == false)
    }

    @Test func piReadsParentFoldersAndLetsTheOverrideReplaceAgentsAndClaudeFiles() throws {
        let fx = Fixture(); defer { fx.remove() }
        let project = fx.root.appendingPathComponent("parent/project")
        try fx.home("Global", ".pi/agent/AGENTS.md"); try fx.home("System", ".pi/agent/SYSTEM.md")
        try fx.write("Parent", "AGENTS.md", in: fx.root.appendingPathComponent("parent"))
        try fx.write("Base", "AGENTS.md", in: project); try fx.write("Override", "AGENTS.override.md", in: project)
        try fx.write("Claude", "CLAUDE.md", in: project)
        try fx.write(skill, ".pi/skills/a/SKILL.md", in: project); try fx.home(skill, ".agents/skills/b/SKILL.md")
        let context = try fx.inspect("pi", project: project)

        #expect(fx.loaded(context) == ["home/.pi/agent/AGENTS.md", "home/.pi/agent/SYSTEM.md", "parent/AGENTS.md", "parent/project/AGENTS.override.md"])
        #expect(fx.summaries(context).count == 2)
    }

    @Test func clineRulesFolderExcludesItsSkillsAndWorkflows() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("Rule", ".clinerules/01-style.md"); try fx.project("Workflow", ".clinerules/workflows/release.md")
        try fx.project(skill, ".clinerules/skills/a/SKILL.md"); try fx.project("Agents", "AGENTS.md")
        try fx.home("Global rule", "Documents/Cline/Rules/global.md"); try fx.home("Global agents", ".agents/AGENTS.md")
        let context = try fx.inspect("cline")

        #expect(Set(fx.loaded(context)) == ["home/Documents/Cline/Rules/global.md", "home/.agents/AGENTS.md",
                                           "project/.clinerules/01-style.md", "project/AGENTS.md"])
        #expect(fx.summaries(context) == ["project/.clinerules/skills/a/SKILL.md"])
        #expect(context.files.contains { $0.url.lastPathComponent == "release.md" && !$0.includedInDefaultContext })
    }

    @Test func windsurfAndDevinRulesFollowTheirTrigger() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Global rules", ".codeium/windsurf/memories/global_rules.md")
        try fx.project("---\ntrigger: always_on\n---\nOn", ".windsurf/rules/on.md")
        try fx.project("---\ntrigger: manual\n---\nManual", ".windsurf/rules/manual.md")
        try fx.project("---\ntrigger: glob\nglobs: \"*.ts\"\n---\nGlob", ".windsurf/rules/glob.md")
        try fx.project("Agents", "AGENTS.md"); try fx.project(skill, ".windsurf/skills/a/SKILL.md")
        let windsurf = try fx.inspect("windsurf")
        #expect(Set(fx.loaded(windsurf)) == ["home/.codeium/windsurf/memories/global_rules.md", "project/AGENTS.md", "project/.windsurf/rules/on.md"])
        #expect(windsurf.files.first { $0.url.lastPathComponent == "manual.md" }?.inclusionNote == "Activation mode: manual")

        try fx.project("Claude", "CLAUDE.md"); try fx.home("Devin global", ".config/devin/AGENTS.md")
        let devin = try fx.inspect("devin")
        #expect(fx.loaded(devin).contains("home/.config/devin/AGENTS.md"))
        #expect(fx.loaded(devin).contains("project/CLAUDE.md"))
    }

    @Test func continueRulesAreAlwaysOnUnlessScopedByGlobs() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.project("---\nname: A\nalwaysApply: true\n---\nA", ".continue/rules/a.md")
        try fx.project("---\nname: B\nglobs: \"**/*.py\"\n---\nB", ".continue/rules/b.md")
        try fx.project("---\nname: C\nalwaysApply: false\n---\nC", ".continue/rules/c.md")
        try fx.project("No frontmatter", ".continue/rules/d.md")
        try fx.project("Agents", "AGENTS.md"); try fx.project("Claude", "CLAUDE.md")
        let context = try fx.inspect("continue")

        #expect(fx.loaded(context) == ["project/.continue/rules/a.md", "project/.continue/rules/d.md", "project/AGENTS.md"])
    }

    @Test func antigravityLoadsRulesAndGeminiFilesFromBothFolderSpellings() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Global", ".gemini/GEMINI.md")
        try fx.project("Agents", "AGENTS.md"); try fx.project("Rule", ".agents/rules/style.md")
        try fx.project("---\ntrigger: model_decision\n---\nDecide", ".agent/rules/decide.md")
        try fx.home(skill, ".gemini/antigravity-cli/skills/a/SKILL.md"); try fx.project(skill, ".agent/skills/b/SKILL.md")
        let context = try fx.inspect("antigravity")

        #expect(Set(fx.loaded(context)) == ["home/.gemini/GEMINI.md", "project/AGENTS.md", "project/.agents/rules/style.md"])
        #expect(fx.summaries(context).count == 2)
    }

    @Test func gooseGrokKimiAndOpenClawReadTheirDocumentedFiles() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home("Global hints", ".config/goose/.goosehints"); try fx.project("Hints", ".goosehints"); try fx.project("Agents", "AGENTS.md")
        try fx.project(skill, ".agents/skills/a/SKILL.md")
        let goose = try fx.inspect("goose")
        #expect(fx.loaded(goose) == ["home/.config/goose/.goosehints", "project/.goosehints", "project/AGENTS.md"])
        #expect(fx.summaries(goose) == ["project/.agents/skills/a/SKILL.md"])

        try fx.project("Rule", ".grok/rules/r.md"); try fx.home(skill, ".grok/skills/g/SKILL.md")
        let grok = try fx.inspect("grok")
        #expect(fx.loaded(grok) == ["project/AGENTS.md", "project/.grok/rules/r.md"])
        #expect(fx.summaries(grok) == ["home/.grok/skills/g/SKILL.md"])

        try fx.home(skill, ".kimi-code/skills/k/SKILL.md")
        #expect(fx.summaries(try fx.inspect("kimi")).contains("home/.kimi-code/skills/k/SKILL.md"))

        try fx.home("Soul", ".openclaw/workspace/SOUL.md"); try fx.home("Rules", ".openclaw/workspace/AGENTS.md")
        let claw = try fx.inspect("openclaw")
        #expect(fx.loaded(claw) == ["home/.openclaw/workspace/AGENTS.md", "home/.openclaw/workspace/SOUL.md"])
        #expect(claw.files(for: .project).isEmpty)
    }

    @Test func aSkillReachedThroughTwoSymlinkedFoldersIsListedOnce() throws {
        let fx = Fixture(); defer { fx.remove() }
        try fx.home(skill, ".agents/skills/shared/SKILL.md")
        try FileManager.default.createDirectory(at: fx.home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: fx.home.appendingPathComponent(".claude/skills").path,
                                                   withDestinationPath: fx.home.appendingPathComponent(".agents/skills").path)
        let context = try fx.inspect("opencode")
        var reader = ProjectAgentContextReader()
        reader.home = fx.home

        #expect(context.summaryCount == 2)
        #expect(reader.defaultContext(for: context).text == "- s: A skill")
    }

    @Test func agentsWithoutADocumentedSpecKeepTheCatalogDiscovery() throws {
        #expect(ProjectAgentContextSpec.spec(for: "claude") == nil)
        #expect(ProjectAgentContextSpec.spec(for: "custom:/tmp/agent") == nil)
        for id in ["codex", "gemini", "cursor", "copilot", "cline", "continue", "windsurf", "devin", "antigravity", "pi", "kimi",
                   "kiro", "goose", "opencode", "zed", "grok", "openclaw"] {
            #expect(ProjectAgentContextSpec.spec(for: id) != nil, "\(id)")
        }
    }

    /// The AI Agents Config page and the Agents context must list the same user level instruction, skill and agent paths.
    @Test func everyUserSourceOfTheSpecIsListedByTheAgentCatalog() {
        let compared: Set<AgentCategory> = [.instructions, .skills, .extensions]
        for definition in AgentDefinition.catalog {
            guard let spec = ProjectAgentContextSpec.spec(for: definition.id) else { continue }
            let listed = definition.locations.flatMap { location -> [(AgentCategory, String)] in
                let path = location.path.hasSuffix("/") ? String(location.path.dropLast()) : location.path
                return location.homeRelative ? [(location.category, path)] : definition.roots.map { (location.category, $0 + "/" + path) }
            }
            for source in spec.sources where source.scope == .user && compared.contains(source.category) {
                let covered = listed.contains { $0.0 == source.category && (source.path == $0.1 || source.path.hasPrefix($0.1 + "/")) }
                #expect(covered, "\(definition.id): \(source.path) is in the Agents context but not in the catalog")
            }
        }
    }
}
