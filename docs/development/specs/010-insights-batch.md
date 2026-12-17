# Spec 010: Crash Trends, Weekly Pattern and `smack insights`

Status: implemented, release measurement pending.
Date: 2026-12-17
Sources: spec 006 sections 6 (hour × weekday heatmap, crash trends, CLI parity), spec 009 "Left out on purpose"

The last features of 1.4.0. None adds background work, a table, a schema change or a Setting.

| Step | Feature | New background work | New disk writes |
| --- | --- | --- | --- |
| 1 | Crash Trends card on Insights | none | none |
| 2 | Weekly Pattern card on Insights | none | none |
| 3 | `smack insights` | none | none |

## Step 1: Crash Trends

**Design.** An Insights card counting diagnostic reports per program over the Insights range: hourly bars for 24 hours, daily bars for 7 days, kinds, the latest report. The scan is `TimelineSources.reports`, the one the Timeline already uses: two folders, one level, at most 5,000 entries each, file modification time. A pure `CrashTrends.make` groups the files.

Kinds come from the file name only. Reports are never opened:

| File name | Kind |
| --- | --- |
| `panic…`, `.panic` | Kernel panic |
| `JetsamEvent…` | Jetsam (memory) |
| `ExcUserFault_<program>…` | Fault (not fatal) |
| `.diag` (`.cpu_resource.diag`, plain `.diag` is disk writes) | Resource limit |
| `.hang`, `.spin` | Hang |
| other `.ips`, `.crash` | Crash |

The program is the name before the `-YYYY-MM-DD-HHMMSS` or `_YYYY-MM-DD-HHMMSS` date. `.panic` joins the scanned extensions, so the Timeline lists panics too.

Clicking a row opens its latest report in the default app. Direct Build only (`Capabilities.supportsDiagnosticReports`): the sandbox cannot read these folders.

**Cost.** One directory listing of two folders and one `stat` per entry, when Insights loads (on open, range change, Refresh). Nothing while the Page is hidden, nothing stored. The listing runs off the main actor and is cancelled with the Page.

## Step 2: Weekly Pattern

**Design.** An Insights card: average of one system metric (CPU, Memory pressure, Disk Write, Net In) per local weekday and hour over the last 28 days, as a 7 × 24 grid. Cells without samples are Unavailable, not zero. The caption says how many days are covered; with the default 7-day retention every cell is one hour.

The query is the existing `controlSeries` at one-hour resolution (at most 672 rows), so no new SQL. A pure `WeeklyPattern.make` bins hours with the injected calendar, so daylight saving and the first weekday follow the user's locale. Time zones with a half-hour offset bin by the hour that contains the UTC hour start.

**Cost.** One aggregate query over at most 28 days of `system_minutes` (about 40,000 rows), when Insights opens or the metric changes; the range picker does not reload it. Measured on a copy of a real 318 MB history (14,292 minute rows, 49,046 raw samples, 333 hours returned): 30 ms cold, 10 ms warm. Nothing while hidden.

## Step 3: `smack insights`

```
smack insights [summary|disk|churn|destinations|crashes|pattern] [--since D] [--until T] [--metric M]
```

- `summary` (default): the Summary digest as one record.
- `disk`, `churn`, `crashes`: the Insights cards over `--since` (default 24 hours, at most 31 days). Hourly buckets up to 48 hours, daily beyond.
- `destinations`: always the last 24 hours, as on the Page. Direct Build only.
- `pattern`: seven rows, Monday first, `h00` to `h23`; `--metric` (default `cpu`), `--since` default 28 days.

The section travels in the existing `action` field; `since`, `until` and `metric` are allowed only where they apply. No protocol version bump (pending ADR on optional control fields): an older app answers `unsupportedOperation`, or `invalidRequest` when a section is given; the CLI then says to update Smack.

A section whose recording is off and that has no rows answers `unavailable` with "Off: …", like `who --history`.

**Cost.** None unless run; each command runs the same queries as the Page.

## Tests

- File name parsing per kind and program, unknown extensions skipped, bucket placement, ranking, latest report, scan message.
- Weekly Pattern: binning by local weekday and hour, Unavailable cells, covered days, a daylight-saving week, first weekday ordering.
- Insights load runs the report scan once, never for the digest and never in the App Store flavor; the pattern does not reload on a range change (`ResourceBudgetTests`).
- Control request validation per section; records and Off answers; CLI columns.
