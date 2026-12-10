# Agent context sources

What each AI Agent loads at startup, as its upstream documentation or source says, and how Smack's Agents context
reads it (`ProjectAgentContextSpec`). Checked 2026-12-02. "Full text" files are in the default context; "summary"
means only name and description are (skills; Claude and OpenCode also list agents). Anything on demand is listed but not merged.

| Agent | Instruction files (full text) | Skills | Rules and activation | Source |
| --- | --- | --- | --- | --- |
| Claude Code | `~/.claude/CLAUDE.md`, `rules/`, project `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`, ancestors, `AGENTS.md` fallback, `@` imports, `MEMORY.md` | `.claude/skills`, commands, agents | `paths:` frontmatter rules load on demand | Claude Code documentation |
| Codex | `~/.codex/AGENTS.override.md` else `AGENTS.md`; project root `AGENTS.override.md` else `AGENTS.md` | `~/.agents/skills`, `~/.codex/skills` (deprecated), `.agents/skills`, `.codex/skills` | none | [openai/codex source](https://github.com/openai/codex/blob/main/codex-rs/core/src/agents_md.rs), [agents-md guide](https://developers.openai.com/codex/guides/agents-md) |
| Gemini CLI | `~/.gemini/GEMINI.md`, project `GEMINI.md`; names from `context.fileName`; `@file.md` imports | `~/.gemini/skills`, `~/.agents/skills`, `.gemini/skills`, `.agents/skills` | sub folder files load just in time | [GEMINI.md](https://geminicli.com/docs/cli/gemini-md/), [skills](https://geminicli.com/docs/cli/using-agent-skills/) |
| Cursor | `AGENTS.md`, `CLAUDE.md`, `.cursor/rules` | `.cursor/skills`, `.agents/skills`, `.claude/skills`, `.codex/skills` (project and user, except `.agents`) | only `alwaysApply: true`; agents in `.cursor/agents` and `.codex/agents` | [compatibility matrix](https://codylindley.github.io/ai-harness-engineering-compatibility-matrix/), [rules](https://cursor.com/docs/rules), [skills](https://cursor.com/docs/skills) |
| GitHub Copilot CLI | `~/.copilot/copilot-instructions.md`, `.github/copilot-instructions.md`, `AGENTS.md`, `CLAUDE.md`, `.claude/CLAUDE.md`, `GEMINI.md`, `@` imports | `.github/skills`, `.claude/skills`, `.agents/skills`, `~/.copilot/skills` | `.github/instructions` only when `applyTo` matches everything; `.claude/rules` (and agents in `.github/agents`, `.claude/agents`) | [compatibility matrix](https://codylindley.github.io/ai-harness-engineering-compatibility-matrix/), [custom instructions](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-custom-instructions), [skills](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-skills) |
| Cline | `.clinerules/` (not its `skills`, `workflows`, `hooks`), `.cline/rules`, `AGENTS.md`, `~/Documents/Cline/Rules`, `~/.cline/rules`, `~/.agents/AGENTS.md` | `.clinerules/skills`, `.cline/skills`, `.claude/skills`, `.agents/skills`, `~/.cline/skills`, `~/.agents/skills` | none | [Cline rules](https://docs.cline.bot/customization/cline-rules), Cline source (`skill-directories.ts`) |
| Continue | `.continue/rules`, `~/.continue/rules`, `AGENTS.md`/`AGENT.md`/`CLAUDE.md` (first found, undocumented) | none | `alwaysApply`, `globs` | [rules](https://docs.continue.dev/customize/rules) |
| Windsurf | `~/.codeium/windsurf/memories/global_rules.md`, `AGENTS.md`, `.windsurf/rules`, `.devin/rules` | `.windsurf/skills`, `.agents/skills`, `~/.codeium/windsurf/skills`, `~/.agents/skills` | `trigger:` (`always_on` loads) | [Cascade docs](https://docs.windsurf.com/windsurf/cascade/memories.md) |
| Devin CLI | `~/.config/devin/AGENTS.md`, `~/.claude/CLAUDE.md`, `AGENTS.md`, `AGENT.md`, `CLAUDE.md`, `AGENTS.local.md`, `.devin/rules`, `.cursor/rules`, `.windsurf/rules` | `.devin/skills` | `trigger:` or `alwaysApply` | [rules](https://docs.devin.ai/cli/extensibility/rules) |
| Antigravity | `~/.gemini/AGENTS.md`, `~/.gemini/GEMINI.md`, `~/.gemini/config/rules`, `AGENTS.md`, `GEMINI.md`, `.agents/rules`, `.agent/rules` | `~/.gemini/antigravity-cli/skills`, `~/.gemini/skills`, `~/.gemini/antigravity/skills` (community), `.agents/skills`, `.agent/skills` | `trigger:` | [rules](https://antigravity.google/docs/rules.md), [customization discovery](https://antigravity.google/docs/customization-discovery/) |
| Pi | `~/.pi/agent/AGENTS.md` (or `CLAUDE.md`, replaced by `AGENTS.override.md`), parent folders, project, `SYSTEM.md`, `APPEND_SYSTEM.md` | `~/.pi/agent/skills`, `~/.agents/skills`, `.pi/skills`, `.agents/skills` | none | [Pi configuration](https://pi.dev/docs/latest/configuration) |
| Kimi Code | `AGENTS.md` (not vendor documented) | `~/.kimi-code/skills`, `~/.agents/skills`, `.kimi-code/skills`, `.agents/skills` | none | [Kimi skills](https://www.kimi.com/code/docs/en/kimi-code-cli/customization/skills.html) |
| Kiro | `~/.kiro/steering`, `.kiro/steering`, `AGENTS.md` | `~/.kiro/skills`, `.kiro/skills` | `inclusion: always` (default) loads; `fileMatch` and `manual` do not; specs are not context | [steering](https://kiro.dev/docs/steering/), [skills](https://kiro.dev/docs/skills/) |
| Goose | `~/.config/goose/.goosehints`, `.goosehints`, `AGENTS.md` | `~/.agents/skills`, `~/.claude/skills`, `.agents/skills`, `.goose/skills`, `.claude/skills` | none | [goosehints](https://goose-docs.ai/docs/guides/context-engineering/using-goosehints/), [skills](https://goose-docs.ai/docs/guides/context-engineering/using-skills/) |
| OpenCode | `~/.config/opencode/AGENTS.md` else `~/.claude/CLAUDE.md`; per folder from the project up to home `AGENTS.md` else `CLAUDE.md` | `.opencode/skills`, `.claude/skills`, `.agents/skills` (every folder up), `~/.config/opencode/skills`, `~/.claude/skills`, `~/.agents/skills` | none | [instructions](https://opencode.ai/docs/instructions.md), [skills](https://opencode.ai/docs/skills.md) |
| Zed | `~/.config/zed/AGENTS.md`; first of `.rules`, `.cursorrules`, `.windsurfrules`, `.clinerules`, `.github/copilot-instructions.md`, `AGENT.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md` | none | none | [Zed rules](https://zed.dev/docs/ai/rules) |
| Grok | `AGENTS.md`, `AGENT.md`, `CLAUDE.md`, `.grok/rules` | `~/.grok/skills`, `~/.agents/skills`, `.grok/skills` | none | [xAI project rules](https://docs.x.ai/build/features/project-rules) |
| OpenClaw | `~/.openclaw/workspace/{AGENTS,SOUL,TOOLS,IDENTITY,USER,MEMORY}.md` (its own workspace, not the repository) | `~/.openclaw/workspace/skills`, `~/.openclaw/skills` | none | [agent workspace](https://docs.openclaw.ai/concepts/agent-workspace) |

## Not verified, left on the generic catalog

OpenClaude (a Claude Code fork: only `CLAUDE.md` is read), DeepSeek Harness (`AGENTS.md`), Muse and NemoClaw (no upstream documentation found).

## Catalog alignment

The AI Agents Config page (`AgentCatalog`) lists every user level instruction, skill and agent path of this table;
`everyUserSourceOfTheSpecIsListedByTheAgentCatalog` fails when one is missing. Catalog entries not in the spec are
unverified upstream and kept only for browsing: Codex `instructions.md`, Kimi `~/.kimi-code/AGENTS.md`, Continue `rules.md`,
Devin `agents`, Cursor `skills-cursor`, Codex `rules`, Windsurf `workflows`.

## Known gaps

- Environment overrides (`CODEX_HOME`, `PI_CODING_AGENT_DIR`, `CONTEXT_FILE_NAMES`, `COPILOT_CUSTOM_INSTRUCTIONS_DIRS`) and entries in each agent's own settings (OpenCode `instructions`, Codex `project_doc_fallback_filenames`) are not read.
- Nested instruction files that agents load later are not part of the startup context and are named as omitted.
- Windsurf and Antigravity rules without a `trigger` are assumed always on; Cursor rules without `alwaysApply: true` are assumed on demand.
