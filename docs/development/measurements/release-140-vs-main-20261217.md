# 1.4.0 release measurement against `main`, 2026-12-17

Before: `main` at `347ce16` (1.3.0 plus fixes). After: `140` at `9da40b8` (all of 1.4.0 so far, spec 009 and spec 010).
Release builds from `Scripts/build-app.sh`, both signed with the Developer ID, same Mac (M5 Max, macOS 27.2.1),
same history database (318 MB), on AC power, in light use. One run of 10 minutes per row after 3 minutes of
warm-up: `top -l 61 -s 10` with the first sample dropped, plus `proc_pid_rusage` at start and end.

## Steady state

| Run | CPU (rusage) | CPU median (top) | Memory mean (min to max) | Idle wakeups |
| --- | --- | --- | --- | --- |
| Panel closed, `main` | 1.46% | 1.4% | 114 MB (110 to 119) | 2 |
| Panel closed, `140` | 1.61% | 1.4% | 124 MB (116 to 130) | 0 |
| Insights open, `main` | 16.45% | 15.9% | 168 MB (162 to 175) | 141 |
| Insights open, `140` | 18.76% | 18.4% | 171 MB (167 to 174) | 62 |

- Panel closed: Window style set to Menu-bar Panel for the run, so neither build had a window. No change beyond
  run-to-run noise: same median CPU, 10 MB more memory.
- Insights open: Standard Window on Insights, on screen for the whole run (checked with CoreGraphics every 5 s).
  `140` uses 2.3 points more CPU (14%). Insights adds no recurring collection, so the likely cause is rendering:
  `InsightsView` observes the whole store and redraws on every Live Data tick, and it now draws the Crash Trends
  rows and the 168 Weekly Pattern cells as well. Not yet confirmed by a profile.
- WAL file size is not compared: `140` checkpoints every 4,000 pages instead of 1,000, so its file grows larger
  between checkpoints by design.

## Opening Insights

CPU seconds in 15 s on Summary, then 15 s after navigating to Insights (`smack open`), five cycles:

| Build | Summary, 15 s | Insights, 15 s | Difference |
| --- | --- | --- | --- |
| `main` | 2.59 s (cycles 1 and 2) | 3.24 s | +0.65 s |
| `140` | 2.43 s (mean, 2.15 to 2.70) | 3.77 s (mean, 3.53 to 4.18) | +1.35 s |

`main` cycles 3 to 5 were disturbed by other load (Summary up to 5.3 s, Insights up to 8.4 s) and are left out.

## Insights redraw fix

`140fix`: `140` plus `CrashTrendRowContent` and `WeeklyPatternGrid` as `Equatable` views, so a Live Data tick no
longer rebuilds them. CPU seconds in 30 s on Summary, then 30 s on Insights, four cycles per round, window
visibility checked with CoreGraphics at the end of each half:

| Build, window | Cycles | Summary, 30 s | Insights, 30 s | Difference |
| --- | --- | --- | --- | --- |
| `140fix`, on screen | 4 | 4.40 s | 5.70 s | +1.30 s |
| `140fix`, on a hidden Space | 4 | 4.47 s | 11.97 s | +7.50 s |
| `140`, on a hidden Space | 8 | 4.72 s | 12.87 s | +8.15 s |

- Every `140` cycle had the window on a Space the user had switched away from, so there is no same-session
  on-screen comparison yet. The earlier `140` run above (+1.35 s per 15 s, about +2.7 s per 30 s, on screen)
  suggests the fix halves the Insights overhead; to be confirmed.
- The hidden runs exposed a bug present since 1.1.0: `openStandardWindow` reported the window as visible without
  checking occlusion, so `smack open` started Live Data for a window on another Space and nothing stopped it.
  Hidden, Insights then costs twice as much as on screen. Fixed by reporting the real on-screen state at open;
  the occlusion change starts Live Data when the window appears.

## `smack insights` (`140`)

App CPU per command, three runs each, on the same database:

| Section | App CPU | Wall |
| --- | --- | --- |
| summary | 1.43 to 1.69 s | 1.4 to 1.6 s |
| disk, 24 h | 0.35 to 0.46 s | 0.42 to 0.48 s |
| disk, 7 d | 1.94 s | 1.88 s |
| churn | 0.08 to 0.17 s | 0.09 to 0.14 s |
| destinations | 0.02 to 0.03 s | 0.05 to 0.06 s |
| crashes, 24 h and 7 d | 0.01 to 0.02 s | 0.04 to 0.05 s |
| pattern | 0.03 to 0.12 s | 0.05 to 0.07 s |

The new sections (crashes, pattern) cost tens of milliseconds. The summary and the 7-day disk ledger are the
existing digest and ledger queries, now reachable from the CLI.

## CI budgets

`devServerWarmCollectionMeasurementAndIdentityCache` and `agentSteadyStateBenchmark` pass in release
(agent p95 1.28 ms for 1,000 processes).

## Discarded runs

- A first Standard Window "closed" run of `main`: `main` exposes no windows to Accessibility, so the scripted close
  did nothing and the window stayed open (15% CPU). Its result is not a closed measurement.
- Two Insights runs with a pinned Panel: a URL-opened Panel is pinned but not kept open, so ordinary clicks in other
  apps dismissed it after 3 and 6 minutes.

## Not measured

`fs_usage` (needs sudo), one hour of history growth, Project Agents context and Project Activity on their own pages.
