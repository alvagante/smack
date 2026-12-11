# Spec 009: release measurement, 2026-12-11

Before: `57ba709`. After: `a849f60` (all 8 steps). Release builds from `Scripts/build-app.sh`, same Mac, same
history database (433 MB), on AC power, in light use. `top -l 61 -s 10`, first sample dropped. One run each.

The baseline is `57ba709` and not `main`, which lacks the history write fix. The comparison covers the whole
batch; only steps 5 (Panel open, System details) and 7 (per process sample) add recurring work.

| Run | CPU mean | Memory mean (min to max) | Idle wakeups added | WAL growth |
| --- | --- | --- | --- | --- |
| Window on launch page, before | 14.1% | 458 MB (329 to 487) | 12 | 2.9 MB |
| Window on launch page, after | 13.5% | 483 MB (334 to 502) | 30 | 3.0 MB |
| Window minimized, before | 2.2% | 222 MB (163 to 496) | 2 | not comparable (checkpoint) |
| Window minimized, after | 2.1% | 259 MB (155 to 363) | 0 | 2.3 MB |
| Panel open, before | 9.8% | 138 MB (121 to 144) | 26 | 3.3 MB |
| Panel open, after | 9.8% | 148 MB (145 to 152) | 37 | 5.2 MB |

- This Mac uses the Standard Window style, which opens the window at every launch. The two "launch page" runs
  were meant as Panel closed, but the window was never closed, so they are not closed measurements.
  The "minimized" rows are the closed state: the window was minimized by hand after launch, checked off
  screen before and after each run, with 3 minutes of warm-up.
- The open runs kept the window in the foreground on System details, started about 1 to 2 minutes after launch.
- No CPU change is visible, minimized or open.
- Memory is 10 MB higher open. Minimized, the mean is 37 MB higher but the new build ended lower (157 MB
  against 361 MB). One run per build does not separate either from the spread within a run (up to 330 MB).
- Wakeups and WAL growth are single, small readings; the main database file did not grow in any run.
- A first Panel-open run of the new build (9.6%, 175 MB) is left out: that process was 25 minutes older than
  the one it was compared with.
- Not measured: `fs_usage` (needs sudo), and a run with Agent Sessions held constant.
