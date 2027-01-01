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
