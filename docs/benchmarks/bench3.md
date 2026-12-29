# Navita Benchmark #3

**Date:** 2026-12-29

**Commit:** `8ffedcc` (navita-dev), Blood 0.0.26 (#26b18274)

**Machine:** Apple M5 Pro, macOS 26.7.4

One tab at 1200 pt used **174.95 MiB**, up 12.65 MiB from [bench2](bench2.md) and down 66.05 MiB from [bench1](bench1.md). The new network process used **16.73 MiB** on its own. Five loaded tabs shared one network process at **26.47 MiB**. Their combined RSS grew 22.42 MiB from bench2. These are separate medians, so the network process's RSS differs from the change in total RSS.

## One and five tabs

Each row covers three fresh profiles in run order. Total RSS sums the full process tree before taking the median. Network RSS is included in each total.

| Case | Processes | Runs (MiB) | Median (MiB) | Network median (KiB) |
|---|---:|---|---:|---:|
| hidden | 4 | 174.95, 174.98, 174.72 | 174.95 | 17136 |
| open | 4 | 166.75, 162.95, 161.95 | 162.95 | 17136 |
| glass | 4 | 242.36, 242.63, 232.11 | 242.36 | 17888 |
| cold | 4 | 186.72, 186.30, 185.14 | 186.30 | 27200 |
| mixed | 6 | 352.48, 353.50, 356.72 | 353.50 | 25056 |
| warm | 8 | 457.39, 459.42, 462.84 | 459.42 | 27104 |

- **hidden** and **open**: https://mauriciowolff.com with a 1200 pt or 980 pt page. Bench2 measured 162.3 and 149.1 MiB respectively.
- **glass**: https://myarc.dev/ with sidebar open.
- **cold**, **mixed**, **warm**: home active with sidebar open and 0, 2 or 4 warm pages respectively. Remaining background tabs slept. Bench2 measured 164.2, 327.7 and 437.0 MiB respectively.

**Bench2 references only:** headless **myArc** used 927.9 MiB for one tab and 1383.4 MiB for five loaded tabs. Chrome used 1147.0 and 1979.3 MiB. Compare five loaded tabs with **warm**.

### Process RSS

Exact `ps` readings in KiB. Probe includes the window and Metal compositor. Page workers are listed in launch order. Sleeping tabs had no page worker.

| Case | Process | Runs (KiB) | Median (KiB) |
|---|---|---|---:|
| hidden | probe | 71104, 70016, 69824 | 70016 |
| hidden | coordinator | 22272, 22256, 22192 | 22256 |
| hidden | home page | 68608, 69776, 69760 | 69760 |
| hidden | network | 17168, 17136, 17136 | 17136 |
| open | probe | 62768, 61936, 60800 | 61936 |
| open | coordinator | 21328, 21312, 21376 | 21328 |
| open | home page | 69520, 66480, 66544 | 66544 |
| open | network | 17136, 17136, 17120 | 17136 |
| glass | probe | 61504, 61248, 62976 | 61504 |
| glass | coordinator | 21328, 21360, 21392 | 21360 |
| glass | glass page | 147504, 147184, 135424 | 147184 |
| glass | network | 17840, 18656, 17888 | 17888 |
| cold | probe | 66544, 64304, 63504 | 64304 |
| cold | coordinator | 29616, 29712, 29680 | 29680 |
| cold | home page | 67952, 69376, 69200 | 69200 |
| cold | network | 27088, 27376, 27200 | 27200 |
| mixed | probe | 64704, 64816, 65696 | 64816 |
| mixed | coordinator | 36144, 36112, 36112 | 36112 |
| mixed | home page | 67936, 69344, 69264 | 69264 |
| mixed | network | 24416, 25056, 25808 | 25056 |
| mixed | Wikipedia page | 114160, 113392, 115152 | 114160 |
| mixed | HN page | 53584, 53264, 53248 | 53264 |
| warm | probe | 63568, 64512, 64848 | 64512 |
| warm | coordinator | 47120, 49184, 49232 | 49184 |
| warm | home page | 67888, 67984, 67952 | 67952 |
| warm | network | 26592, 27104, 27152 | 27104 |
| warm | blog page | 54864, 54896, 54592 | 54864 |
| warm | example page | 41200, 41200, 41280 | 41200 |
| warm | Wikipedia page | 113968, 112080, 115648 | 113968 |
| warm | HN page | 53168, 53488, 53248 | 53248 |

## Speed

The probe sent wheel events at 120 Hz for two seconds. FPS counts frame uploads. Wheel-to-upload measures the time until a frame reaches the requested scroll position, before physical display.

| Metric | Runs | Median |
|---|---|---:|
| /blog FPS | 120.0, 120.0, 116.9 | 120.0 |
| /blog wheel p50 (ms) | 4.0, 3.8, 3.9 | 3.9 |
| /blog wheel p95 (ms) | 7.2, 7.3, 7.8 | 7.3 |
| Glass FPS | 66.0, 60.6, 65.3 | 65.3 |
| Glass post-scroll gpu_ms | 1.5, 1.1, 1.4 | 1.4 |
| Glass post-scroll tree | 87, 87, 86 | 87 |
| Warm home (ms) | 125.3, 127.6, 99.9 | 125.3 |
| Warm /blog (ms) | 80.95, 82.35, 66.45 | 80.95 |
| Sleeping /blog (ms) | 367.1, 405.8, 384.4 | 384.4 |

Both pages reported `layers: true` and zero reversals in all runs. Glass started at `tree=83`. Only 196, 194 and 192 of 240 requested positions registered by the end of sampling. For those positions, p50 was 372.7, 389.0 and 406.2 ms (median 389.0 ms). The GPU readings are snapshots, not end-to-end frame times.

Switch times measure key press to first frame. Each run alternated home and /blog five times, then woke /blog after sleep. Warm values are per-run medians. Bench2 recorded 118.8–120.0 FPS and 7.0 ms p95 on /blog, 120–122 ms for warm home, 77 ms for warm /blog and 305 ms for a single wake. Reload time depends on network conditions.

## Disk size

`out/navita` (3,338,003 bytes) and `out/blood-browser` (25,454,090 bytes) totaled **28.79 MB** decimal, about 0.09 MB above bench2's rounded 28.7 MB and 1.89 MB above bench1. The network worker runs from the engine binary. This comparison includes all intervening changes, including the Blood upgrade.

## Measurement protocol

Build entries were `app.main`, `shell.probe.main` and `shell.main` with `nice -n 19 blood build ENTRY -o out/NAME`. Each run used a fresh temporary HOME and TMPDIR, `NAVITA_TABS=none` and `NAVITA_SIDEBAR=1` (0 for hidden).

- Launch: `nice -n 19 out/probe --browser "$PWD/out/blood-browser" URL PNG say 0 wait 3500`. Sample `ps -axo pid=,ppid=,rss=,command=` at five seconds from launch, following parent IDs from the 1200×864 headless probe. Shared pages count once per process. The visible executable was measured only on disk.
- Five tabs: replace the wait with `newtab URL wait 2400 say 0` for each HTTPS address in order: mauriciowolff.com/blog, example.com, en.wikipedia.org/wiki/Web_browser, news.ycombinator.com. Check titles. For mixed, insert `tab 1 sleep 700` after example.com. Finish with `tab 1`, then `sleep 700` for cold only. Verify with `tabs 0` and sample five seconds into `idle 6000`. Sleep advances the lifecycle clock by 700 seconds.
- Scroll: append `stream 120 2000 -5 say 0` to the single-tab command. Bench2 did not specify wheel distance or duration.
- Switch: open /blog in tab 2, wait 2500 ms, then select tabs 1, 2, 1, 2, 1 with 600 ms between switches. Finish with `sleep 700 tabs 0 tab 2`.
