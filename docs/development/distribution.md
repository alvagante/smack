# Distribution

Smack is distributed through GitHub releases and the `alvagante/tap` cask. Releases are signed with
Developer ID and notarized (decision 2026-11-04, superseding the 2026-11-01 ad-hoc decision); the release
workflow fails instead of falling back to ad hoc. The cask keeps stripping quarantine until the first
notarized release ships, then drops it.

There is one build, not sandboxed. The sandboxed App Store build was removed in 2.0: it was never
distributed, and the App Sandbox ruled out the helper and most local environment pages. Exports and the
control protocol keep `flavor: direct` so existing readers still work.

| Feature | Support |
|---|---|
| Signing | Developer ID, hardened runtime, notarized and stapled for releases; ad hoc or self-signed for local builds |
| Directory usage scans | home or startup disk, optional root access |
| Superuser sampling | opt-in root helper |
| Native menu-bar icons | yes, private window-server APIs and ScreenCaptureKit |
| Menu-bar click forwarding | yes, Accessibility events |
| Dev servers | projects, git branches, container/Compose mapping, confirmed stop and directory actions; CLI v2 |
| Projects | Git repositories under Project Folders, Project Runtimes, related dev servers, Compose containers and Agent Sessions |
| Network ports | libproc, all visible processes |
| Dev environments | discover runtimes and version managers, inspect versions, packages and paths |
| Homebrew | installed and outdated packages, search/install, upgrades, uninstall/reinstall, pinning, user services, cleanup |
| Installed apps | inventory, on-demand sizes, confirmed move to Trash |
| AI agents | local configuration inventory and live process sessions, MCP attribution, resource totals, recent commands and log locations |
| User home | configuration browser and bounded file previews |
| Process/application inspections | launch context, logs, startup, security, helper filesystem trace |
| Per-process/application network rates | live rates and sparklines, sampled while visible |
| Startup items | `launchctl`, `sfltool dumpbtm`, `crontab`, System Events; daemons need an administrator password |
| Launch at login | `SMAppService.mainApp` |
| Activity Timeline: process, volume, sleep, power, thermal and pressure events | yes |
| Listener events | yes |
| Startup item change events | yes |
| GPU, memory pressure, swap | yes |
| Per-process wakeups | yes |
| Process ancestry and knowledge base | yes |
| Signature, architecture, quarantine | yes |
| Launchd job label from the startup inventory | yes |
| Gatekeeper check (`spctl`) | on demand |
| Profiling (`footprint`, `vmmap`, `heap`, `leaks`, `sample`) | on demand, own-user processes |
| Terminate and Force Kill | yes; Terminate asks applications to quit, Force Kill sends SIGKILL |
| Hardware temperature sensors | yes, undocumented IOHIDEventSystemClient, read only while the thermal page is open |
| Update channel | GitHub release zip and `alvagante/tap` cask |
| Insights: spike attribution, disk write ledger, process churn, Summary digest | yes |
| Insights: new network destinations | yes, when connection events are on (off by default) |
| Threshold/event alerts and navigation URLs | yes |
| Typed App Intents | five packaged actions; macOS 27.2 checks accepted by user, macOS 15 unverified |
| Same-UID control socket and CLI | cached queries, bounded history, future-only follow, delivery controls, CSV/TSV output |
| Offline posture | scheduled checks, explicit unknown states; TCC requires FDA |
| Persistence | launchd and selected file hashes, bounded offline signature verification |
| BTM and profile polling | hourly with v2 helper; BTM stays manual without helper |

## Building

```bash
Scripts/build-app.sh release
open dist/Smack.app
```

### Releasing

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Sources/Smack/Resources/Info.plist` and the
   baseline generator version in `Sources/Smack/Baseline.swift`.
2. Move `[Unreleased]` in `CHANGELOG.md` under the new version and date.
3. Run `swift test --no-parallel`, then the release measurement from `CONTEXT.md`.
4. Merge to `main` and push a `v<version>` tag. `release.yml` tests, signs with Developer ID, notarizes,
   publishes the zip and DMG, and updates the `alvagante/tap` cask version and sha256.

Local Developer ID builds use [signing.md](signing.md):

```bash
export SMACK_SIGN_IDENTITY="Developer ID Application: Alessandro Franceschi (TEAMID)"
Scripts/build-app.sh release
```

### Privileged sampling helper

The helper is a separate executable, `SmackHelper`, embedded at
`Contents/MacOS/SmackHelper` with its launchd property list at
`Contents/Library/LaunchDaemons/it.lab42.smack.helper.plist`.

- Current self-signed builds use the classic installer described below, only on explicit user request.
- `SMAppService.daemon(plistName:)` and Login Items approval apply to a future Developer ID build.
- The app talks to it over the Mach service `it.lab42.smack.helper`.
- The helper exposes read-only process snapshots, inventory for a PID and start time,
  socket collection, and storage scan start/status/cancel operations. Storage scans have
  a fixed root (`/`), return directory sizes and file counts, and accept no paths. Protocol v2 also exposes
  bounded fixed BTM/profile probes; old helpers skip these operations without prompting. Each
  connection owns one cancellable scan; disconnecting cancels it.
- Protocol v3 adds the Timeline's unified log query, used only when the user includes unified logs and
  turns on **Use Privileged Helper** there. The helper runs the fixed command
  `/usr/bin/log show --style ndjson --start @<start> --end @<end>`; the client supplies only the two
  times. The helper itself rejects non-finite, reversed or future ranges and ranges wider than 30 days,
  stops after 10 s or 1 MiB of output, and refuses the query while another probe is running. It returns
  log text read as root, which can include other users' and system records, and stores nothing.
  With a helper older than v3, the Timeline says it is unavailable or outdated.
- It accepts no arbitrary command or path and cannot read process memory. The
  PID is client-supplied: an accepted client can inspect the open files, sockets, threads,
  and loaded images of any process, root processes included. The start-time check only
  guards against PID reuse; it is not an access control, because the snapshot returns
  every start time.
- Access control is per connection:
  - The client must satisfy a code-signing requirement the helper derives from its own
    signature at launch: `identifier "it.lab42.smack" and anchor apple generic and
    certificate leaf[subject.OU] = "<team>"` for Developer ID builds, or
    `identifier "it.lab42.smack" and certificate leaf = H"<sha1>"` for self-signed builds.
    An ad-hoc helper has no stable signer and exits without listening.
  - The client's effective user must be in the `admin` group, checked on every connection,
    so standard users and users added or demoted later fall back to standard sampling.
- Any failure (not installed, not approved, dropped connection, timeout) falls back to
  the unprivileged collectors. Settings shows the approval state and any error.

The helper returns cumulative counters; the app computes rates with its existing delta
logic. The snapshot has no paths beyond the executable path. The inventory contains paths
of open files and loaded libraries, socket addresses, thread names, and warnings, which
is the same information the unprivileged app already shows for permitted processes. It
returns no file contents, environment, or process memory; the unified log query above is the one operation
that returns recorded text. Superuser sampling therefore
covers process metrics, process inventory, Network Ports, optional startup-disk
directory scans, and the opt-in Timeline unified log query described above. Root access does not bypass TCC: storage scans may require Full Disk
Access for Smack and its helper. Unreadable items are reported and skipped. External
volumes, device nodes, and duplicate APFS mounts under /System/Volumes are excluded.
Only directory metadata is retained in memory, until the next completed scan or exit.

### Installing the helper

Smack picks the install method from its own signature at runtime, and asks for anything
only when the user turns **Sample processes owned by other users** on:

| App signature | Install method | What the user does |
|---|---|---|
| Developer ID (notarized) | `SMAppService.daemon` | approves Smack Helper in Login Items |
| Self-signed certificate | bundled `install-helper.sh` as root | enters an administrator password |
| Ad hoc | none | nothing; the option explains that a signed build is needed |

`SMAppService.h` states that apps containing LaunchDaemons must be notarized, so builds
without Developer ID use the classic install:

- The password prompt runs `Contents/Resources/install-helper.sh install <app path>` with
  `do shell script ... with administrator privileges`. Paths are passed as AppleScript
  arguments and quoted with `quoted form of`.
- The script copies the helper to `/Library/PrivilegedHelperTools/it.lab42.smack.helper`
  (root:wheel, 755), verifies the copy there (strict signature, identifier, not ad hoc),
  writes `/Library/LaunchDaemons/it.lab42.smack.helper.plist` (root:wheel, 644) pointing at
  that copy, and bootstraps it. launchd never runs code from the user-writable bundle.
- Destinations are fixed; the only input is the app path.
- Settings shows the same command for Terminal: `sudo <app>/Contents/Resources/install-helper.sh install <app>`.
- Turning the option off asks for the password again to remove the daemon. If the prompt
  is cancelled, Settings keeps a **Remove Helper…** button.
- After an app update, Settings offers **Update Helper…** when the bundled helper's code
  directory hash differs from the installed one. The old helper keeps working until then.
  There is never a password prompt at launch.
- macOS lists the daemon in Login Items & Extensions. If the user disables it there,
  Settings reports that the helper is not responding and Smack falls back to standard
  sampling.
- Moving to a Developer ID build later: enabling the option removes the classic daemon
  (one password prompt) before registering with `SMAppService`, because both use the same
  launchd label.

Accepted risk: the script itself runs from the user-writable bundle, so malware running
as the user could swap it while the password prompt is open. Such malware could equally
show its own password prompt, so the script does not try to defend against it.

Deleting Smack does not remove a classic daemon. Remove it by hand:

```bash
sudo launchctl bootout system/it.lab42.smack.helper
sudo rm -f /Library/LaunchDaemons/it.lab42.smack.helper.plist \
  /Library/PrivilegedHelperTools/it.lab42.smack.helper
```

## Privacy manifest

`PrivacyInfo.xcprivacy` declares the required-reason APIs the app uses:

- Disk space: `85F4.1`
- System boot time: `35F9.1`
- User defaults: `CA92.1`

No data is collected or transmitted by Smack itself.

## Verification

```bash
# Helper and daemon plist are present
find dist/Smack.app/Contents/Library dist/Smack.app/Contents/MacOS -maxdepth 2 -type f

# Signing and Gatekeeper
codesign --verify --strict --verbose=2 dist/Smack.app
spctl --assess --type execute --verbose dist/Smack.app

# Runtime capability report
dist/Smack.app/Contents/MacOS/Smack --diagnose
```

`--diagnose` prints the process and port counts, and whether the
GPU, disks, volumes, and battery were readable. It exits without opening the panel.

## Baselines

Baselines support all inventories; profiles and full BTM require the current helper. Portable JSON and
JSON/Markdown drift report export are available from the Baselines page.
