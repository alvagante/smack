import Foundation

/// Where one agent documents its startup context: instruction files, skills and the folders of commands or agents it
/// can use. Every entry comes from the agent's upstream documentation (see docs/development/agent-context-sources.md);
/// an agent without an entry here is discovered from the generic catalog instead.
struct ProjectAgentContextSpec: Sendable {
    /// When an instruction file inside a rules folder is part of the startup context, decided by its frontmatter.
    enum Activation: Sendable {
        case always
        /// Cursor: only `alwaysApply: true`.
        case cursor
        /// Continue: `alwaysApply: true`, or no `alwaysApply` and no `globs`.
        case continueRule
        /// Windsurf, Devin and Antigravity: `trigger: always_on`, or no trigger.
        case trigger
        /// Kiro steering: `inclusion: always`, or no inclusion; AGENTS.md is always included.
        case kiro
        /// Copilot path instructions: only an `applyTo` that matches everything.
        case applyTo
    }

    enum Ancestors: Sendable {
        case none
        /// From the project folder up to and including the home folder (OpenCode).
        case toHome
        /// From the project folder up to the file system root (Pi).
        case toRoot
    }

    struct Source: Sendable {
        let scope: ProjectAgentFileScope
        /// Relative to the home folder (user) or to the project folder (project); a file or a folder.
        let path: String
        let category: AgentCategory
        var activation: Activation = .always
        /// What the file adds to the context besides its own text: a listing entry.
        var summary: ProjectAgentSummaryKind? = nil
        /// Files of one group in one folder replace each other: only the first one that exists is loaded.
        var group: String? = nil
        /// Also looked up in every folder between the project and `ancestors`.
        var perDirectory = false
        /// Sub folders that belong to another feature and are never scanned.
        var skip: Set<String> = []
    }

    var sources: [Source]
    var ancestors: Ancestors = .none
    var note: String? = nil

    private static func user(_ path: String, _ category: AgentCategory = .instructions, activation: Activation = .always,
                             summary: ProjectAgentSummaryKind? = nil, group: String? = nil) -> Source {
        Source(scope: .user, path: path, category: category, activation: activation, summary: summary, group: group)
    }

    private static func project(_ path: String, _ category: AgentCategory = .instructions, activation: Activation = .always,
                                summary: ProjectAgentSummaryKind? = nil, group: String? = nil,
                                perDirectory: Bool = false, skip: Set<String> = []) -> Source {
        Source(scope: .project, path: path, category: category, activation: activation, summary: summary, group: group,
               perDirectory: perDirectory, skip: skip)
    }

    private static func skills(user userPaths: [String], project projectPaths: [String], perDirectory: Bool = false) -> [Source] {
        userPaths.map { user($0, .skills, summary: .skill) }
            + projectPaths.map { project($0, .skills, summary: .skill, perDirectory: perDirectory) }
    }

    /// `contextFileNames` is Gemini's `context.fileName` setting.
    static func spec(for id: String, contextFileNames: [String] = ["GEMINI.md"]) -> ProjectAgentContextSpec? {
        switch id {
        case "codex":
            return ProjectAgentContextSpec(sources: [
                user(".codex/AGENTS.override.md", group: "home"), user(".codex/AGENTS.md", group: "home"),
                project("AGENTS.override.md", group: "folder"), project("AGENTS.md", group: "folder"),
                user(".codex/agents", .extensions), project(".codex/agents", .extensions),
            ] + skills(user: [".agents/skills", ".codex/skills"], project: [".agents/skills", ".codex/skills"]),
            note: "In each folder AGENTS.override.md replaces AGENTS.md, also in ~/.codex.")
        case "gemini":
            let custom = contextFileNames != ["GEMINI.md"]
            return ProjectAgentContextSpec(sources:
                contextFileNames.map { user(".gemini/" + $0) } + contextFileNames.map { project($0) } + [
                    user(".gemini/commands", .extensions), project(".gemini/commands", .extensions),
                ] + skills(user: [".gemini/skills", ".agents/skills"], project: [".gemini/skills", ".agents/skills"]),
            note: custom ? "File names come from context.fileName in settings.json: \(contextFileNames.joined(separator: ", "))." : nil)
        case "cursor":
            return ProjectAgentContextSpec(sources: [
                project("AGENTS.md"), project("CLAUDE.md"), project(".cursor/rules", activation: .cursor),
                user(".cursor/commands", .extensions), project(".cursor/commands", .extensions),
                user(".cursor/agents", .extensions), project(".cursor/agents", .extensions),
                project(".codex/agents", .extensions),
            ] + skills(user: [".cursor/skills", ".claude/skills", ".codex/skills"],
                       project: [".cursor/skills", ".agents/skills", ".claude/skills", ".codex/skills"]),
            note: "Only rules with alwaysApply: true are part of the startup context.")
        case "copilot":
            return ProjectAgentContextSpec(sources: [
                user(".copilot/copilot-instructions.md"),
                project(".github/copilot-instructions.md"), project("AGENTS.md"), project("CLAUDE.md"),
                project(".claude/CLAUDE.md"), project("GEMINI.md"),
                project(".github/instructions", activation: .applyTo),
                project(".claude/rules"),
                user(".copilot/instructions", activation: .applyTo),
                user(".copilot/agents", .extensions), project(".github/agents", .extensions),
                project(".claude/agents", .extensions),
            ] + skills(user: [".copilot/skills", ".claude/skills", ".agents/skills"],
                       project: [".github/skills", ".claude/skills", ".agents/skills"]),
            note: "Path instructions apply only to files matching their applyTo pattern.")
        case "cline":
            return ProjectAgentContextSpec(sources: [
                user(".cline/rules"), user("Documents/Cline/Rules"), user(".agents/AGENTS.md"),
                project(".clinerules", skip: ["skills", "workflows", "hooks"]), project(".cline/rules"), project("AGENTS.md"),
                user("Documents/Cline/Workflows", .extensions), user(".cline/workflows", .extensions),
                project(".clinerules/workflows", .extensions), project(".cline/workflows", .extensions),
            ] + skills(user: [".cline/skills", ".agents/skills"],
                       project: [".clinerules/skills", ".cline/skills", ".claude/skills", ".agents/skills"]))
        case "continue":
            return ProjectAgentContextSpec(sources: [
                user(".continue/rules", activation: .continueRule), project(".continue/rules", activation: .continueRule),
                project("AGENTS.md", group: "agents"), project("AGENT.md", group: "agents"), project("CLAUDE.md", group: "agents"),
                user(".continue/prompts", .extensions), project(".continue/prompts", .extensions),
            ], note: "Reading AGENTS.md, AGENT.md or CLAUDE.md is not in Continue's own documentation; the first one found is used.")
        case "windsurf":
            return ProjectAgentContextSpec(sources: [
                user(".codeium/windsurf/memories/global_rules.md"),
                project("AGENTS.md"), project(".windsurf/rules", activation: .trigger), project(".devin/rules", activation: .trigger),
                project(".windsurf/workflows", .extensions),
            ] + skills(user: [".codeium/windsurf/skills", ".agents/skills"], project: [".windsurf/skills", ".agents/skills"]))
        case "devin":
            return ProjectAgentContextSpec(sources: [
                user(".config/devin/AGENTS.md"), user(".claude/CLAUDE.md"), user(".devin/rules", activation: .trigger),
                project("AGENTS.md"), project("AGENT.md"), project("CLAUDE.md"), project("AGENTS.local.md"),
                project(".devin/rules", activation: .trigger), project(".cursor/rules", activation: .cursor),
                project(".windsurf/rules", activation: .trigger),
            ] + skills(user: [".devin/skills"], project: [".devin/skills"]))
        case "antigravity":
            return ProjectAgentContextSpec(sources: [
                user(".gemini/AGENTS.md"), user(".gemini/GEMINI.md"), user(".gemini/config/rules", activation: .trigger),
                project("AGENTS.md"), project("GEMINI.md"),
                project(".agents/rules", activation: .trigger), project(".agent/rules", activation: .trigger),
                project(".agents/workflows", .extensions), project(".agent/workflows", .extensions),
            ] + skills(user: [".gemini/antigravity-cli/skills", ".gemini/skills", ".gemini/antigravity/skills"],
                       project: [".agents/skills", ".agent/skills"]))
        case "pi":
            return ProjectAgentContextSpec(sources: [
                user(".pi/agent/AGENTS.override.md", group: "agent"), user(".pi/agent/AGENTS.md", group: "agent"),
                user(".pi/agent/CLAUDE.md", group: "agent"),
                user(".pi/agent/SYSTEM.md"), user(".pi/agent/APPEND_SYSTEM.md"),
                project("AGENTS.override.md", group: "folder", perDirectory: true),
                project("AGENTS.md", group: "folder", perDirectory: true),
                project("CLAUDE.md", group: "folder", perDirectory: true),
                project(".pi/SYSTEM.md"), project(".pi/APPEND_SYSTEM.md"),
                user(".pi/agent/prompts", .extensions), project(".pi/prompts", .extensions),
            ] + skills(user: [".pi/agent/skills", ".agents/skills"], project: [".pi/skills", ".agents/skills"]),
            ancestors: .toRoot,
            note: "In each folder AGENTS.override.md replaces AGENTS.md or CLAUDE.md; parent folders are read too.")
        case "kimi":
            return ProjectAgentContextSpec(sources: [project("AGENTS.md")]
                + skills(user: [".kimi-code/skills", ".agents/skills"], project: [".kimi-code/skills", ".agents/skills"]),
            note: "Kimi's documentation covers skills; AGENTS.md loading is not documented by the vendor.")
        case "kiro":
            return ProjectAgentContextSpec(sources: [
                user(".kiro/steering", activation: .kiro), project(".kiro/steering", activation: .kiro), project("AGENTS.md"),
                user(".kiro/agents", .extensions), project(".kiro/agents", .extensions),
            ] + skills(user: [".kiro/skills"], project: [".kiro/skills"]),
            note: "Steering files are loaded unless their inclusion is fileMatch or manual.")
        case "goose":
            return ProjectAgentContextSpec(sources: [
                user(".config/goose/.goosehints"), project(".goosehints"), project("AGENTS.md"),
                user(".agents/agents", .extensions),
            ] + skills(user: [".agents/skills", ".claude/skills"], project: [".agents/skills", ".goose/skills", ".claude/skills"]),
            note: "The CONTEXT_FILE_NAMES environment variable can change which file names Goose reads.")
        case "opencode":
            return ProjectAgentContextSpec(sources: [
                user(".config/opencode/AGENTS.md", group: "global"), user(".claude/CLAUDE.md", group: "global"),
                project("AGENTS.md", group: "folder", perDirectory: true),
                project("CLAUDE.md", group: "folder", perDirectory: true),
                user(".config/opencode/agents", .extensions, summary: .subagent), project(".opencode/agents", .extensions, summary: .subagent),
                user(".config/opencode/agent", .extensions, summary: .subagent), project(".opencode/agent", .extensions, summary: .subagent),
                user(".config/opencode/commands", .extensions), project(".opencode/commands", .extensions),
                user(".config/opencode/command", .extensions), project(".opencode/command", .extensions),
            ] + skills(user: [".config/opencode/skills", ".config/opencode/skill", ".claude/skills", ".agents/skills"],
                       project: [".opencode/skills", ".opencode/skill", ".claude/skills", ".agents/skills"], perDirectory: true),
            ancestors: .toHome,
            note: "In each folder AGENTS.md replaces CLAUDE.md; entries of the instructions setting in opencode.json are not read.")
        case "zed":
            return ProjectAgentContextSpec(sources: [user(".config/zed/AGENTS.md")] + [
                ".rules", ".cursorrules", ".windsurfrules", ".clinerules", ".github/copilot-instructions.md",
                "AGENT.md", "AGENTS.md", "CLAUDE.md", "GEMINI.md",
            ].map { project($0, group: "project") }, note: "Zed loads only the first project file it finds.")
        case "grok":
            return ProjectAgentContextSpec(sources: [
                project("AGENTS.md"), project("AGENT.md"), project("CLAUDE.md"), project(".grok/rules"),
                user(".agents/commands", .extensions),
            ] + skills(user: [".grok/skills", ".agents/skills"], project: [".grok/skills"]))
        case "openclaw":
            return ProjectAgentContextSpec(sources: ["AGENTS.md", "SOUL.md", "TOOLS.md", "IDENTITY.md", "USER.md", "MEMORY.md"]
                .map { user(".openclaw/workspace/" + $0) }
                + skills(user: [".openclaw/workspace/skills", ".openclaw/skills"], project: []),
            note: "OpenClaw reads its own workspace folder, not the repository.")
        default:
            return nil
        }
    }
}
