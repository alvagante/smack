# Smack

### **What a Pro user wants to know about a Mac.**

Smack lives in the notch and menu bar. Move the pointer up to see what your Mac is doing, who is doing it, and act on it. No third-party dependencies, no data leaving the machine.

[![Watch the Smack 1.1.0 video](https://img.youtube.com/vi/LAxwJI7sho4/hqdefault.jpg)](https://youtu.be/LAxwJI7sho4)

[Watch the Smack 1.1.0 video](https://youtu.be/LAxwJI7sho4) · [Smack 1.0.0 brochure](https://lab42.it/assets/images/smack/Smack-1.0.0-Brochure.pdf)

## Features

- **Agent session metrics:** visualize transcript activity, input and output token mix, and each event's share of session duration.
- **Application logs:** inspect recent nonempty log files held open by an application's processes, with process filtering and live tailing.
- **Onboarding:** a first-launch window to pick the menu-bar Panel or a Standard Window, opening behavior, sound (muted by default), color scheme, glass appearance, Project folders and a Performance preset. Reopen it from General Settings.
- **Work:** Projects, Dev servers, Docker and AI agents grouped in a dedicated sidebar category, with matching violet icon shades across pages and Summary.
- **Project Activity** shows 7, 14, or 30 days of commits, saved Agent Session starts, and cached document modifications, with agent filters, daily and weekly totals, activity patterns, agent session coverage, source drilldown, and filtered CSV or Markdown export. The Battery page can also show screen-on minutes by local hour of day.
- **Summary at a glance:** live tiles for every area (per-core load, memory composition, traffic and disk charts, busiest apps, running agent sessions, containers, updates), with what needs attention at the top; Arrange to drag tiles into order and choose 1×1, 2×1 or 2×2 shapes with size-aware details and top-five resource consumers; neighbors move while dragging and the layout is remembered for next time.
- **Live dashboard:** CPU, GPU, memory, network, disk, battery and thermal, with live, 1h, 24h and 7d charts. System details shows what is keeping the Mac awake, and Battery shows what last night cost.
- **Applications and processes:** sortable lists with open files, connections, threads, libraries, signature, ancestry and logs; filter active and network-facing sockets and expand details.
- **Profiling:** `footprint`, `vmmap`, `heap`, `leaks` and `sample` results summarized per application.
- **Network:** per-process traffic, listening ports and who held them before (`smack who PORT --history`), and every TCP connection grouped by application.
- **Dev servers:** local listeners grouped by project, with git branch, Docker Compose context and every HTTP(S) endpoint linked on an expandable Summary tile.
- **AI agents:** live coding-agent sessions with Working/Idle state, an estimated footprint per session, live CPU, memory, disk and network charts, nested sessions, MCP servers, helpers, listeners and recent commands, with separate Active Sessions, Saved Sessions (clickable column sorting, combinable agent filter chips, search and key stats), and Configs pages.
- **Session Timeline:** every prompt, answer, command, MCP and tool call of a Claude Code, Codex or OpenCode session on zoomable lanes, live or replayed from History, with each event's full text, output or diff a click away and the details box beside or under the chart.
- **Projects:** Git repositories discovered under your Project folders, with a Summary tile of recent projects and clickable ports, a folder-filtered table with visible sort buttons (latest activity first by default), sortable by name, latest activity, running session start time, size, language, branch, status or location, and a detail page with an at-a-glance Overview (sync and working-tree state, last commit, 12-week activity, what is running, stack install status), the repository's active and saved AI agent sessions, a file browser and text viewer, Git Insights (activity heatmap, punchcard, top authors, line churn and most changed files), local commit history and patches, branches, tags, remotes, deep git status, clickable listening ports, related dev servers, Docker Compose containers (statistics, ports, inspect and start/stop/restart in place), AI agent sessions (the full session detail and Session Timeline in place) and the runtimes each repository pins or carries (virtualenvs, `.tool-versions`, `.nvmrc`, `mise.toml`, each expandable to its version and packages, plus a summary of every language file at the root and whether the runtime it asks for is installed); Summary rows show ports, running agent sessions, container counts and runtimes per project.
- **Project Agents context:** collapsible per-agent User and Project lists of instruction, rule, skill and agent files, with recursive discovery limited to Markdown context documents and recognized extensionless instructions, context-loading labels, Claude Code AGENTS.md fallback and Project instructions mode support, Finder actions and a selectable preview that merges instructions plus SKILL.md name/description metadata; full skill bodies remain on demand.
- **Documents:** a Summary tile of recent files, a sortable recent-files table with type icons, saved folder locations and full document Detail Pages, plus the shared Projects/Files and User Home folder browser with filesystem details, text contents, Quick Look, Open, Open With, sharing and Finder actions.
- **Docker:** containers, images, volumes and networks, with start, stop and restart.
- **Homebrew:** browse, install, update, uninstall, services and cleanup.
- **Startup items:** login items, launch agents, daemons and cron jobs, with status, expandable details and on/off controls.
- **Security:** offline checks for SIP, encryption, exposure, MDM, privacy grants and persistence changes.
- **Timeline:** Smack activity, on-demand unified logs, diagnostic reports and selected log files, with source coverage, custom time ranges and event inspection.
- **History and Insights:** stored system and per-program history, zoomable charts with event markers and comparison with the previous period, top disk writers, new destinations, crash trends per program and a weekly pattern of when the Mac is busy; `smack insights` prints them.
- **Baselines:** snapshot a Mac and see what has changed since, or compare it with another Mac ([format](docs/baseline-format.md)). Export one as [Puppet facts](docs/baseline-format.md#facts).
- **Alerts:** local notifications for thresholds and events (CPU, memory, disk, battery, new listeners, persistence).
- **Storage explorer:** a disk usage map of your home folder or the whole disk.
- **Installed apps:** app sizes and uninstall to the Trash.
- **Dev environments:** 26 languages and runtimes with versions, paths and packages.
- **Menu-bar icons:** every menu-bar icon in the panel, including those hidden by the notch.
- **Standard window (optional):** run Smack as an ordinary app with a Dock icon, minimize and full screen. In both window styles, size and position survive quit, force quit and reboot.
- **Quick lookups:** check IP addresses and file hashes on IPinfo, AbuseIPDB, VirusTotal, Shodan and others.
- **Automation:** `smack://` URLs, a `smack` CLI with JSON/CSV output, and Shortcuts actions. See the [CLI](docs/cli.md) and [URL scheme](docs/url-scheme.md).
- **Superuser sampling (optional):** a signed helper that also shows other users' processes and files.

Lookups send only an address or hash, and only when you click.

## Requirements

macOS 15 or later on Apple silicon.

## Install

```bash
brew install alvagante/tap/smack
```

Or download `Smack-<version>-macOS-arm64.dmg` from [Releases](../../releases), open it and drag Smack to Applications. Releases are signed and notarized.

Open the panel by hovering over or clicking the notch, or by clicking the menu-bar icon. Quit with ⌘Q. To use Smack as a regular resizable window with a Dock icon, set App settings > General > Window style to Standard Window.

## Update

```bash
brew upgrade --cask smack
```

Or replace `/Applications/Smack.app` with the new release.

**From 0.7.0 or earlier:** 1.0.0 has a new signature, so reset the old permission grants once:

```bash
pkill -x Smack
tccutil reset All it.lab42.smack
open /Applications/Smack.app
```

Grant Screen Recording and Accessibility again when asked. If you used superuser sampling, turn **Sample processes owned by other users** off and on in Settings. Then approve Smack in System Settings > General > Login Items & Extensions.

## Uninstall

Turn off superuser sampling in Settings, then delete `Smack.app` (`brew uninstall --cask smack`). If you deleted the app while the helper was installed:

```bash
sudo launchctl bootout system/it.lab42.smack.helper
sudo rm -f /Library/LaunchDaemons/it.lab42.smack.helper.plist /Library/PrivilegedHelperTools/it.lab42.smack.helper
```

## Build from source

Requires full Xcode 16 or later (Command Line Tools alone are not enough).

```bash
Scripts/build-app.sh
open dist/Smack.app
```

Without a signing certificate the app is ad-hoc signed. It runs, but superuser sampling is unavailable and you must grant permissions again after each rebuild. To avoid both, create a `Smack Local Dev` certificate as described in [docs/development/signing.md](docs/development/signing.md). Specs, design notes and release procedures are in [docs/development](docs/development).

## License

[MIT](LICENSE)
