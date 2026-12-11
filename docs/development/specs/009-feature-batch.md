# Spec 009: First feature batch

Status: implemented; measured with the window open, closed not yet ([measurement](../measurements/spec009-feature-batch-20261211.md)).
Date: 2026-12-11
Sources: spec 006 section 6, spec 003 section 9 (chart markers), spec 005 open question 1

## Scope

Seven features, plus one prerequisite found while planning. Costs are estimates until measured.

| Step | Feature | Size | New background work | New disk writes | Depends on |
| --- | --- | --- | --- | --- | --- |
| 1 | Keep rare Activity Events longer (prerequisite) | S | none | none | |
| 2 | Baseline facts output | S | none | none | |
| 3 | Event Markers on Resource Insights | S | none | none | 1 |
| 4 | Port history | S | none | none | 1 |
| 5 | Power assertions | S | none | none | |
| 6 | Period compare | S | none | none | |
| 7 | Agent session footprint | M | a few additions per process sample | about 200 bytes per ended session | 1 |
| 8 | Overnight drain report | M | none | none | 1, 5 |

Steps 2, 5 and 6 are independent and can move. Each step is one commit.

Before step 1: commit the disk-write fixes and run them for a day, so a regression is not confused with this batch.

## Step 1: keep rare Activity Events longer

**Problem.** Retention is 7 days, but the reference Mac holds under 2. The 100,000-row cap is filled by process events (65%) and connection events (34%), which evict everything else: 184 listener, 159 agent session and 27 power and sleep rows. Steps 3, 4, 7 and 8 read those rare rows.

**Design.** At the cap, `pruneEvents` deletes the oldest process and connection events first. It deletes other kinds only if the total is still over the cap. The retention period still applies to all. No new Setting.

**Cost.** The same number of rows is deleted. The oldest-first lookup filters by kind, every 30 minutes and only over the cap. Alternative: raise the cap, at roughly 30 MB per 100,000 rows; rejected, it only delays the problem.

**Tests.** Over the cap, a listener event older than every process event survives; rare events alone over the cap are still pruned; expired rare events are deleted.

## Step 2: baseline facts output

**Design.** `smack baseline export ID --format facts` prints a baseline as JSON under one `smack` key for configuration management. The formatter is pure, over `BaselineDocument`. Items nest by the `BaselineDiff.rules` identity fields, sorted, so keys need no escaping. Sections that are not `complete` carry their status, so missing data never reads as absent.

**Cost.** None unless run.

**Tests.** Stable order; keys with dots, spaces and slashes do not collide; incomplete sections are marked; other commands reject the format.

**Files.** `Baseline.swift`, `AutomationSnapshot.swift`, `ControlProtocol.swift` (the app builds the facts, so the request gains a `format` field), `SmackCLI/main.swift`, `docs/cli.md`, `docs/baseline-format.md`, `control-protocol.md`.

## Step 3: Event Markers on Resource Insights

**Design.** Reuse the markers of `HistoryView` on the Resource Insight chart, history ranges only, under the existing Show events on charts Setting. Show only kinds relevant to the resource:

- All: sleep, wake, power source, alerts
- CPU: thermal pressure
- Memory: memory pressure
- Network: interface and address changes
- Disk Activity: volume mounts

Process and connection events are excluded: there are too many to draw.

**Cost.** One bounded, indexed event query per range change.

**Tests.** Kinds per resource; no query for the live range or with the Setting off; marker cap.

## Step 4: port history

**Design.** `smack who PORT --history` lists who listened on a port and when, newest first. A pure builder pairs listener opened and closed events by port, process and address. An interval with no opening reads "before <coverage start>"; one with no closing reads "still open" only if the live snapshot confirms it, otherwise "end unknown". Events store the port inside `details`, so the query uses the existing text search and then matches exactly.

Today `who` finds dev servers only. History covers every listener. The Network Ports page gets a History action that opens the Timeline filtered to the port.

**Limits to state in help.** Listeners are sampled every 60 seconds in the background here, so shorter ones are missed. Coverage starts at the oldest event.

**Cost.** One event query per command.

**Tests.** Pairing, overlap, missing ends, port 300 not matching 3000, bounded output, older app rejecting the new field cleanly.

**Files.** `ControlProtocol.swift`, `SmackCLI/main.swift`, the control query handler, `docs/cli.md`, `control-protocol.md`.

## Step 5: power assertions

**Design.** A Keeping this Mac awake section on System details: which process prevents system or display sleep, the reason it gives, and since when. The source is the public `IOPMCopyAssertionsByProcess`, behind a protocol. Direct Build only until tested in the sandbox.

**Change from spec 006.** Spec 006 proposed background events. This reads only while the section is visible; background events can follow if the live view proves useful.

**Cost.** One in-process call per 5 seconds while visible. No subprocess, no history.

**Tests.** Parsing with missing keys; grouping by process; failure shows Unavailable, empty shows None; a `ResourceBudgetTests` entry that nothing runs while hidden.

## Step 6: period compare

**Design.** A Compare with previous switch on Historical Data. It overlays the preceding window of the same length as a dashed line and shows the change in average and peak: 1 hour against the hour before, 24 hours against the day before, 7 days against the week before.

**Limits.**

- Seven days needs 14 days of retention; the default is 7. Below that it shows Unavailable and the covered days.
- System metrics only. The storage limit leaves about 5 to 6 days of process history on the reference Mac.
- A delta needs comparable coverage: show the share of each window that has samples.

**Cost.** One more range query when the switch is on.

**Tests.** Window arithmetic across a daylight-saving change; partial and missing coverage; zero baseline gives no percentage.

## Step 7: agent session footprint

**Design.** `AgentSessionTracker` already computes each session's totals on every process sample. Accumulate from them CPU time, peak memory and bytes read and written. Show "so far" on active sessions. Write the final figures into the existing `agentSessionEnded` event's details, so there is no new table, row or migration.

- Elapsed time per sample is capped, so sleep does not count as work.
- Figures are estimates: processes that live between two samples are missed. Label them so.
- A nested session counts in its own total and in its parent's. Do not add the two.
- If Smack quits first, no end event exists, and the footprint is Unavailable.

Linking the footprint to a Saved Session is out of scope: the event identifies a process, not a Transcript.

**Cost.** Five numbers per live session and a few additions per sample.

**Tests.** Integration over explicit timestamps; sleep gap; nested sessions; end event details; older events without figures read as Unavailable.

## Step 8: overnight drain report

**Design.** A card on the Battery Page for the last night: charge lost, time asleep, number of wakes, and programs active while awake. Inputs already exist: charge levels from `BatteryHistory`, sleep and wake events, and process history. A pure `BatteryAnalysis` function builds it when the Page opens.

The night runs from the first sleep after 18:00 to the last wake before 12:00, local time. It shows Unavailable if there was no sleep, no charge level near either end, or the Mac charged in between.

**Wording.** Programs were "active during the night", not "drained the battery": the data does not prove cause, and nothing is sampled during sleep.

**Cost.** Two bounded queries when the Battery Page opens.

**Tests.** Plain night; several wakes; plugged in part way; level gap; desktop Mac; daylight-saving change.

## For every step

1. Add new glossary terms to `CONTEXT.md` first: Power Assertion, Port History, Session Footprint.
2. Failing test, then code. Full suite and the App Store flavor compile.
3. CHANGELOG entry and docs; README line when user-visible.
4. Release measurement against `main` for steps 5 and 7, which touch sampling. The other steps add no recurring work.

## Decisions

- **A. Facts format (step 2).** Decided: structured JSON under one `smack` key. Spec 005 suggested flat dotted keys, which are easier to grep, but paths and bundle ids contain dots and need escaping.
- **B. Event policy (step 1).** Decided: evict process and connection events first. The cost is slightly shorter process history on the Timeline.

## Left out on purpose

Crash trends, first-seen destinations, the digest notification and the menu-bar badge are next in line. Leak detection and per-app energy history need more process history than the storage limit keeps today.
