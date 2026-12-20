# Linux prototype measurements

Flutter 3.32.8, Dart 3.8.1, release x86-64, Debian 13, Xvfb at 1360 × 860,
1280 × 800 window, software OpenGL, four logical cores of CPU quota.
Studio Core 0.2.2 with local 10.1 changes and SDK 0.2.0 ran Beacon Step,
which requests 30 FPS. Both panels were visible. One run per mode with
16 input samples each. Results characterize this setup only.

| Metric | Mono 128 × 64 | Color 320 × 240 |
| --- | ---: | ---: |
| Sample duration (seconds) | 14.982 | 15.000 |
| Core FPS | 30.04 | 30.00 |
| Flutter submitted FPS | 29.97 | 29.87 |
| Missing Core sequences | 0 | 1 |
| Median input to changed Flutter frame (ms) | 45.4 | 43.1 |
| P95 input to changed Flutter frame (ms) | 49.9 | 47.3 |
| Viewer CPU (% of one logical core) | 164.7 | 147.0 |
| Whole process tree CPU (%) | 167.8 | 149.9 |
| Viewer mean RSS (MiB) | 196.0 | 196.4 |
| Whole process tree mean RSS (MiB) | 227.4 | 228.3 |

[Method and commands](../README.md#reproduce-the-benchmark). The small sample
cannot establish that either resolution is faster. The viewer accounts for
most of the CPU load under software rendering. Keep Flutter for Phase 11,
retain the Core protocol and compare the current image upload with a native
texture on GPU-equipped machines before settling on a rendering path. Test
60 FPS content and actual hardware input separately. This prototype does
not establish Windows, macOS or physical display performance.
