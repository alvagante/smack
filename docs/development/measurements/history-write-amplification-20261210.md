# History write amplification (2026-12-10)

Spec 006 found that Smack itself ranked first in its own disk write ledger. This note measures why and records the fixes.

## Setup

- M5 Max, macOS 27.2. Direct build from `dist/Smack.app`, running for 8 days, Panel closed during the trace.
- History settings: storage limit 350 MB, retention 14 days, full resolution 24 hours, one-minute process rows 7 days. Background intervals: system 5 s, processes 10 s. Superuser Sampling on.
- `history.sqlite3`: 432 MB file, 353 MB of live pages, 4 KiB pages, WAL mode, `synchronous = NORMAL`, default `wal_autocheckpoint` (1000 pages).
- Row rates: `process_samples` 768 per minute, `process_minutes` 533 per minute, events 34 per minute (at the 100,000-row cap), 63,309 `processes` rows.

## Method

1. Daily totals from Smack's own Historical Data (`process_minutes` of the process named Smack).
2. A one-second trace of the running app's `ri_diskio_byteswritten` (`proc_pid_rusage`, `RUSAGE_INFO_V4`) with the WAL and database file sizes, for 661 seconds. No sudo needed.
3. Attribution: a copy of the live WAL is parsed frame by frame (page number per frame, commit boundaries) and each page is mapped to its table or index with `dbstat`.

## Before

Daily writes from Historical Data: 0.8 to 7.1 GB per day between 2026-12-04 and 2026-12-10 (one to seven instances per day).

Trace: 48.4 MB in 661 s, 73 KB/s on average, **6.3 GB per day** projected. Every byte arrived in five bursts of 10 to 14 MB, about 2.5 minutes apart. Each burst is a WAL checkpoint: the WAL reaches about 1000 frames, and the checkpoint writes the frames' pages to the main file.

WAL growth: every 30-second batch commit adds 400 to 950 KB. The 5-minute maintenance adds about 2.2 MB.

WAL frames per minute, by table:

| Writer | Frames/min | Share | Cause |
| --- | --- | --- | --- |
| `processes` (`last_seen`) | 126 | 31% | `writeProcessMetadataIfDue` updates every live process, idle ones too, once a minute. The rows are spread over the table, so each update dirties a different page. `last_seen` only sorts the Program list. |
| Maintenance rollup and retention | about 108 | 26% | Every 5 minutes. `process_minutes` is keyed by `(process_key, timestamp)`, so the rollup touches the tail leaf of about 670 processes, and the retention delete touches about 870 head leaves. |
| `events` key and kind indexes | about 100 | 24% | The event id is a sha256 hex string and the primary key, so every insert, and every prune at the row cap, lands on a random leaf of `sqlite_autoindex_events_1`. |
| `process_samples` and index | about 50 | 12% | The actual data. Appends. |
| Other (system samples, schema) | about 25 | 7% | |

Each frame is 4 KiB in the WAL and its page is written again by the checkpoint, so about 410 frames per minute become about 3.4 MB per minute.

The table covers the steady state only. On top of it, the same long-running instance wrote 1.0 to 1.9 GB in a single minute every 15 to 30 hours (2026-12-06 00:32, 12-07 12:22, 12-08 03:41, 12-08 21:35, 12-09 13:15), at 1 to 2% CPU and never near a launch.

### Storage-limit bursts

The storage limit, not retention, decides how much process history is kept. The limit is 350 MiB; live pages reach it with about six days of one-minute process rows, while process retention is seven days. Each time live pages pass the limit, `enforceStorageLimit` deletes the oldest process rows until 85% of the limit remains: about 15% of process history, roughly a day. That matches the burst cadence. The file (432 MB) stayed under the VACUUM threshold (350 MiB × 1.25), so `compactFile()` is not needed to explain the bursts.

The deletion runs in transactions of 10,000 oldest rows. Those rows are about 11 minutes across about 870 processes, and `process_minutes` is keyed by process, so every batch rewrites the same per-process head leaves again.

Replay on a consistent copy of this database (`sqlite3 .backup`), freeing 15% of process history with autocheckpoint off, so WAL frames equal page writes:

| Strategy | Transactions | WAL frames | Written, WAL only | Time |
| --- | --- | --- | --- | --- |
| Current: batches of 10,000 rows | 84 | 101,666 | 416 MB | 9 s |
| One cutoff, one DELETE per table | 1 | 9,528 | 39 MB | 2 s |

With the checkpoint copy, the current prune writes about 0.8 GB or more; one cutoff writes about 80 MB. The live burst below wrote 1.27 GB. Fix 5 below reduces it.

## Fixes

1. Write `processes.last_seen` when a process is first seen, when it exits and at most every 15 minutes, instead of every minute (`HistoryRepository.processMetadataInterval`).
2. Run history maintenance every sixth pass of the five-minute loop, so every 30 minutes; scheduled drift checks stay at five minutes and a Settings change still maintains at once (`CollectionScheduler.historyMaintenancePasses`). Each run touches about the same leaves, so fewer runs write fewer pages. Queries union raw samples and one-minute rows, so the longer interval leaves no hole at the full-resolution boundary.
3. Time-ordered event ids: `<10-digit second>-<32 hex>` (`ActivityEvent.makeID`). No schema change: existing hash-only ids keep working and leave through retention and the row cap (about 2 days at 100,000 rows and 34 events a minute). Until then, pruning still deletes random-hex keys.
4. `PRAGMA wal_autocheckpoint = 4000` on the writer connection, so pages rewritten by every batch reach the main file once per checkpoint. The WAL file can reach about 16 MB and is reused.

Expected: about 410 frames a minute fall to about 100 to 150, so roughly 1.5 to 2 GB a day, plus the storage-limit bursts.

## Fix 5: prune in proportional passes

Added after the measurement under "After", so that run does not include it. Each pass of `enforceStorageLimit` now deletes the share of rows by which used bytes exceed the target, and at least 10,000. The share is of all live pages, not only the process tables, so it undershoots and repeats instead of deleting too much history.

Replay of the whole prune on a copy of this database, with 23 hours of raw samples rebuilt from one-minute rows, autocheckpoint off, 299 to 246 MiB:

| Step | Before | After |
| --- | --- | --- |
| Compaction of raw samples | 87 MB | 87 MB |
| Deletion | 436 MB, 88 passes | 64 MB, 4 passes |
| Total WAL | 523 MB | 151 MB (71% less) |
| Longest deletion pass | 0.04 s | 0.57 s |

The checkpoint copies come on top. The replay is SQL run from Python, not the app, and no live prune has run with this fix yet.

## After

Release builds, fresh launch, 3 minutes of warm-up, same database and Mac, run one after the other on 2026-12-10. The branch build also contains the two commits it is ahead of `main` and uncommitted Agents context work.

| Trace | `main` (347ce16) | Branch |
| --- | --- | --- |
| Panel closed, 60 min, excluding the storage-limit burst | 144 MB/h (3.5 GB/day), 16 flushes | 60 MB/h (1.5 GB/day), 3 flushes |
| Storage-limit burst in that hour | none | 1,267 MB in 4 seconds |
| Panel open, 15 min | 36 MB, 7 flushes | 36 MB, 1 flush: inconclusive |

Steady writes with the Panel closed fell by roughly half. Read the 60 MB/h as a lower bound:

- The branch trace ended with 13 MB in the WAL that was not yet flushed or checkpointed, against 4.6 MB at its start. Counting that backlog and its checkpoint copy gives up to about 77 MB/h (47% less than `main`).
- The burst ran inside the 30-minute maintenance pass, so that pass's normal rollup is hidden in the excluded seconds. It also compacted raw samples older than one hour, which left the next pass almost nothing to roll up.
- The windows differ in machine load. The branch hour recorded more events (5,648 against 1,886).

The Panel-open trace is too short: it holds a single checkpoint, which includes 13 MB of WAL carried over from the closed phase. CPU and memory were not measured.

### A burst, caught

The burst came at 23:22 local time, in the branch's 30-minute maintenance pass. The database file stayed at exactly 432,615,424 bytes, so it was not `VACUUM`, which would have shrunk it. Raw samples older than one hour were gone afterwards, which only `enforceStorageLimit` does. This code is the same on `main`; the burst is not caused by the fixes. At about one a day, it costs nearly as much as all steady writes without fix 5.
