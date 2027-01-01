# 1.4.1: CPU use with the window closed

1 January 2027, M5 Max, macOS release build of PR #14 at `fbfe4c6` against the installed 1.4.0. Standard Window. CPU is a share of one core from `top -s 10`.

| Run | Length | CPU average | CPU max (10 s) | Memory | Interrupt wakeups |
| --- | --- | --- | --- | --- | --- |
| 1.4.0 closed, Agent Session page | 60 min | 11.3% | 18.9% | 341 MB | 12.8/s |
| 1.4.0 closed, page unknown | 5 min | 2.6% | 3.4% | 235 to 433 MB | 5.2/s |
| 1.4.1 closed, AI Agents page | 5 min | 0.5% | 1.5% | 128 to 132 MB | 0.6/s |
| 1.4.1 open, AI Agents page | 5 min | 16.8% | 31.4% | 137 to 345 MB | 48/s |

The first and third rows are the closest match, but they ran at different times with different Agent Sessions. A 5-second stack sample of 1.4.1 with its window closed on Summary showed no SwiftUI or AppKit drawing.

After three reopens the window kept its size and position, Live Data updated and there were no crashes.

## Limits

- The closed 1.4.1 run is 5 minutes, not the planned 10: the first run was interrupted by the window being opened.
- 1.4.0 was not measured with its window open, so the open figure has no comparison.
- A window that is open but out of sight, such as on another Space, still redraws. A 20-second check of 1.4.1 showed about 9%. 1.4.1 does not change this case.
