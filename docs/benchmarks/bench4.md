# Navita Benchmark #4

**Date:** 2026-12-29

**Commit:** `7fb00c3` (webgl-metal-complete), Blood 0.0.26 (#26b18274)

**Machine:** Apple M5 Pro, macOS 26.7.4

One tab at 1200 pt used **176.69 MiB**, 1.74 MiB more than in [bench3](bench3.md). Five loaded tabs used **473.03 MiB**, up 13.61 MiB. The Glass page used **308.66 MiB**, up 66.30 MiB. The build from before this commit (`a81005e`), measured in turns with this one, used 176.36 and 308.17 MiB for one tab and Glass, so the growth came with earlier changes.

## One and five tabs

Each row covers three fresh profiles in run order. Total RSS sums the full process tree before taking the median. Network RSS is included in each total.

| Case | Processes | Runs (MiB) | Median (MiB) | Network median (KiB) | Bench3 (MiB) |
|---|---:|---|---:|---:|---:|
| hidden | 4 | 176.69, 176.70, 176.56 | 176.69 | 17392 | 174.95 |
| open | 4 | 165.00, 165.23, 165.09 | 165.09 | 17408 | 162.95 |
| glass | 4 | 312.42, 307.91, 308.66 | 308.66 | 34528 | 242.36 |
| cold | 4 | 186.08, 195.30, 186.53 | 186.53 | 28032 | 186.30 |
| mixed | 6 | 360.83, 355.03, 368.39 | 360.83 | 31232 | 353.50 |
| warm | 8 | 477.05, 467.92, 473.03 | 473.03 | 33296 | 459.42 |

- **hidden** and **open**: https://mauriciowolff.com with a 1200 pt or 980 pt page.
- **glass**: https://myarc.dev/ with sidebar open.
- **cold**, **mixed**, **warm**: home active with sidebar open and 0, 2 or 4 warm pages respectively. Remaining background tabs slept.

### Process RSS

Exact `ps` readings in KiB. Probe includes the window and Metal compositor. Page workers are listed in launch order. Sleeping tabs had no page worker.

| Case | Process | Runs (KiB) | Median (KiB) |
|---|---|---|---:|
| hidden | probe | 71120, 71312, 70896 | 71120 |
| hidden | coordinator | 22368, 22368, 22432 | 22368 |
| hidden | home page | 70048, 69872, 70016 | 70016 |
| hidden | network | 17392, 17392, 17456 | 17392 |
| open | probe | 61472, 63680, 63536 | 63536 |
| open | coordinator | 21584, 21584, 21552 | 21584 |
| open | home page | 68496, 66528, 66560 | 66560 |
| open | network | 17408, 17408, 17408 | 17408 |
| glass | probe | 114336, 114112, 112544 | 114112 |
| glass | coordinator | 21616, 21536, 21568 | 21568 |
| glass | glass page | 147408, 148240, 147424 | 147424 |
| glass | network | 36560, 31408, 34528 | 34528 |
| cold | probe | 63632, 66160, 63664 | 63664 |
| cold | coordinator | 29840, 32192, 29824 | 29840 |
| cold | home page | 69264, 69088, 69488 | 69264 |
| cold | network | 27808, 32544, 28032 | 28032 |
| mixed | probe | 64464, 66768, 70880 | 66768 |
| mixed | coordinator | 36368, 36320, 36352 | 36352 |
| mixed | home page | 69104, 68224, 69504 | 69104 |
| mixed | network | 31232, 26832, 33248 | 31232 |
| mixed | Wikipedia page | 115216, 112304, 115216 | 115216 |
| mixed | HN page | 53104, 53104, 52032 | 53104 |
| warm | probe | 71264, 65904, 67744 | 67744 |
| warm | coordinator | 49392, 47296, 49328 | 49328 |
| warm | home page | 69312, 68000, 69440 | 69312 |
| warm | network | 34896, 33024, 33296 | 33296 |
| warm | blog page | 55328, 54816, 55184 | 55184 |
| warm | example page | 41296, 41296, 41376 | 41296 |
| warm | Wikipedia page | 115376, 115344, 114848 | 115344 |
| warm | HN page | 51632, 53472, 53168 | 53168 |

## Speed

The probe sent wheel events at 120 Hz for two seconds. FPS counts frame uploads. Wheel-to-upload measures the time until a frame reaches the requested scroll position, before physical display.

| Metric | Runs | Median | Bench3 |
|---|---|---:|---:|
| /blog FPS | 119.2, 119.6, 117.5 | 119.2 | 120.0 |
| /blog wheel p50 (ms) | 4.0, 4.3, 3.6 | 4.0 | 3.9 |
| /blog wheel p95 (ms) | 7.4, 7.7, 7.4 | 7.4 | 7.3 |
| Glass FPS | 91.5, 90.3, 90.2 | 90.3 | 65.3 |
| Glass post-scroll gpu_ms | 2.1, 2.7, 1.9 | 2.1 | 1.4 |
| Glass post-scroll tree | 88, 88, 88 | 88 | 87 |
| Warm home (ms) | 125.6, 123.7, 124.9 | 124.9 | 125.3 |
| Warm /blog (ms) | 77.4, 83.6, 78.6 | 78.6 | 80.95 |
| Sleeping /blog (ms) | 396.5, 305.4, 381.8 | 381.8 | 384.4 |

Both pages reported `layers: true` and zero reversals in all runs. The build from before scrolled /blog at 119.2, 119.4 and 119.6 FPS and Glass at 87.0, 92.0 and 90.9 FPS.

Glass started at `tree=84`. Only 200, 198 and 197 of 240 requested positions registered by the end of sampling. For those positions, p50 was 331.5, 331.5 and 338.5 ms (median 331.5 ms). The GPU readings are snapshots, not end-to-end frame times.

Switch times measure key press to first frame. Each run alternated home and /blog, then woke /blog after sleep. Warm values are per-run medians. Reload time depends on network conditions.

### A round that was thrown away

An earlier set of three rounds isn't in the tables. In its last round /blog fell to 30.8 FPS and Glass to 29.8 FPS, with GPU frame times of 4 to 55 ms, while other programs were building and testing on this machine. All three rounds were measured again. Each run then waited until no Blood build was running and the GPU was less than 25% busy, and the drop didn't come back.

## WebGL2 and video

- **Ribbon on myarc.dev:** 116.2, 116.2, 116.2 and 116.4 frames per second over five seconds without scrolling, at 941×941 with four samples a pixel. GPU time was 0.09 to 0.14 ms a frame. The build from before drew 116.4, 115.8, 114.6 and 116.4. These eight runs alternated between the builds and came before the wait for a quiet GPU.
- **`<video>` on mauriciowolff.com/blog/52:** playing in all three runs. Its clock advanced by 3.50, 3.50 and 3.51 seconds during a wait of 3.5 seconds.

One-shot screenshots at 1200×800, whole command, after a first run had indexed the fonts:

| Page | CPU (ms) | `--gpu` (ms) | CPU median | `--gpu` median |
|---|---|---|---:|---:|
| myarc.dev | 549, 539, 575 | 346, 337, 449 | 549 | 346 |
| Local scene, 20 frames of a cube map | 159, 176, 161 | 159, 57, 56 | 161 | 57 |

The first `--gpu` run of the local scene spent 129 ms on the GPU step, the other two 27 and 28 ms.

## Disk size

`out/navita` (8,070,723 bytes) and `out/blood-browser` (25,773,274 bytes) totaled **33.84 MB** decimal, about 5.05 MB above bench3. This commit added 149,088 and 85,632 bytes: the window now holds the shader translator, and the engine can draw on Metal. The rest of the growth came before it.

## Measurement protocol

As in [bench3](bench3.md#measurement-protocol), with the same commands, addresses and sampling times. Build entries were `app.main`, `shell.probe.main` and `shell.main` with `nice -n 19 blood build ENTRY -o out/NAME`. Each run used a fresh temporary HOME and TMPDIR, `NAVITA_TABS=none` and `NAVITA_SIDEBAR=1` (0 for hidden).

- Before each run: wait until `pgrep -f "blood (build|test|check)"` finds nothing and two readings of `Device Utilization %` from `ioreg -r -d 1 -c IOAccelerator` are below 25.
- Before and after: `a81005e`, built the same way in another folder, ran right after this build for hidden, glass and both scroll cases.
- Ribbon: `say 0 wait 5000 say 0`. FPS is the difference of the two `webgl: frames` counts over five seconds.
- Video: `say 0 wait 3500 say 0`, comparing the times on the `media:` lines.
- Screenshots: `blood-browser screenshot URL --json --timings --viewport 1200x800`, with and without `--gpu`.
