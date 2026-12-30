# Bloodscape benchmark #5

**Date:** 2026-12-30

**Machine:** Apple M5 Pro, macOS 26.7.4

**Programs:** `blood-browser` built at 11:12 that day, the window code (`shell.probe`) from `47ddf27`, Chrome 159.0.8154.113

This round compares the engine with Chrome when neither draws a window, which is how agents and scripts use them. Memory is now the physical footprint. [Bench4](bench4.md) and earlier added up RSS, which counts memory that processes share once for each of them. Don't compare the two.

## Without a window

Chrome ran with `--headless=new`. Each line gives the median and then every run.

| | Bloodscape | Chrome 159 | Factor |
|---|---|---|---:|
| Start until DevTools answers (ms) | **12** (12, 13, 13, 12, 12, 11, 10) | **272** (272, 385, 251, 277, 244, 282, 269) | 23 |
| Screenshot, one paragraph (ms) | **36** (44, 39, 36, 37, 35, 35, 35) | **384** (388, 408, 378, 384, 400, 378, 378) | 11 |
| Screenshot, table of 1,500 rows (ms) | **45** (39, 46, 51, 47, 41, 45, 39) | **455** (456, 455, 436, 541, 451, 546, 439) | 10 |
| Memory, one page (MiB) | **35** (35, 35, 34) | **216** (228, 214, 216) | 6.2 |
| Memory, five pages (MiB) | **149** (146, 150, 149) | **343** (343, 438, 342) | 2.3 |
| Processes, one page and five | 3 and 7 | 8 and 12 | |

Screenshot times are for the whole command, at 1200 by 800, of pages served from the same Mac.

## With the window code

These ran Bloodscape's window without showing it. Its Metal surfaces count.

| | Memory (MiB) | Processes |
|---|---|---:|
| One tab | **247** (247, 247, 247, 246, 246) | 4 |
| Five tabs, all loaded | **367** (367, 355, 372) | 8 |
| Five tabs, four asleep | **251** (251, 251, 251) | 4 |

**There is no Chrome number for this table.** Headless Chrome used 218 MiB for the same tab, less than Bloodscape, but it had no window to draw. A fair comparison needs both windows on screen.

## Size on disk

`blood-browser` (26,207,818 bytes) and the window (8,587,187 bytes) take **34.8 MB**. Chrome.app takes 793 MB.

## What didn't hold

- **Waiting changes Chrome's memory.** After 15 seconds Chrome used 362 MiB for one page without a window, and after 30 seconds 216. Its spare processes had ended by then. Only the 30-second numbers count here.
- **Idle processor use isn't reported.** With five pages open, Chrome used 0.1% in one round and 2.3% in the next. Bloodscape stayed near 1%.
- **A disturbed round was thrown away.** A compiler was running on this Mac, and both browsers took about twice as long. The script now waits until the processor is at least 80% idle before each run.

## Run it again

```sh
blood build app.main -o out/blood-browser
blood build shell.probe.main -o out/probe
python3 bench/mac.py --probe out/probe --browser out/blood-browser
```

It takes about 20 minutes and needs a network connection. The pages are listed in [bench/mac.py](../../bench/mac.py).
