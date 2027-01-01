# Freeing the interface when it is closed or out of sight

1 January 2027, M5 Max, release build of PR #15 at `a0376da`. Standard Window on an Agent Session page. CPU is a share of one core from `top -s 10`.

| State | Length | CPU average | CPU max | Memory |
| --- | --- | --- | --- | --- |
| Minimized | 5 min | 2.0% | 2.6% | 115 to 310 MB |
| Covered by another window | two runs, 30 to 40 s | 1.8 to 2.2% | | 108 to 240 MB |
| On another Space | 20 s | 2.1% | | 131 MB |
| In front, Page changed during the run | 30 s | 15.4% | | about 350 MB |
| Closed, whole run | 10 min | 0.43% | 1.3% | |
| Closed, before the release at 5 minutes | | 0.57% | | 129 MB |
| Closed, after the release | | 0.31% | 0.5% | 119 MB |

For comparison, 1.4.1 took about 9% on another Space (20 s), and 0.5% and 128 to 132 MB closed (5 min).

The window came back with the same Page, size, position and titlebar controls, both seconds after a close and after the release. The clock and session timer were right and ticking again, Live Data updated and there were no crashes.

## What is left

- Out of sight still costs about 2%. Live Data stops, but a 5-second stack sample showed SwiftUI laying the hidden Page out again, most likely for each background sample. Those samples reach the views through `MonitorStore`; the engine split has to end that.
- Freeing the interface returns about 10 MB. 119 MB is still far above the proposed 50 MB budget, so most of the closed memory is not the interface.
- Not measured: a launch that never opens the window.

## Where the closed memory goes

Later the same day, `footprint` with the window closed for at least 6 minutes, same Mac.

| Build and state | Footprint | Malloc in use | Malloc fragmentation |
| --- | --- | --- | --- |
| preview.9, only Summary opened | 89 MB | 26 MB | 42 MB |
| preview.9, about 18 Pages opened | 149 MB | 50 MB | 71 MB |
| preview.11, same Pages, also drops baselines, live points and icons | 140 MB | 40 MB | 98 MB |
| preview.12, `--background`, window never opened, 12 min | 23 MB | 8 MB | 8 MB |

- This corrects the guess above: nearly all the closed memory does come from having shown the interface. Freeing its objects leaves the pages they shared partly in use, so macOS cannot take them back. `malloc_zone_pressure_relief` changed nothing measurable and was removed.
- Collecting alone took 0.07% of one core on average and no idle wakeups (preview.12, minutes 2 to 12).
- Hence the Background Relaunch in preview.13: a fresh process is the only way back to the smaller footprint.
