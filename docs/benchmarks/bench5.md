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

## Loading live pages

Measured on 30 and 31 December with a later build, `413cd44`. Each number is the median of seven loads in milliseconds, from navigation to the load event. Neither browser drew a window or used its cache, and they took turns. The single runs weren't kept.

| | New tab: Bloodscape | New tab: Chrome 159 | Fresh browser: Bloodscape | Fresh browser: Chrome 159 |
|---|---:|---:|---:|---:|
| BBC News | **184** | 293 | 706 | **338** |
| Wikipedia, Web browser | 158 | **156** | 199 | **162** |
| example.com | **43** | 59 | **77** | 81 |
| GitHub, bloodscape | 221 | **197** | 294 | **265** |
| mauriciowolff.com | **117** | 138 | 221 | **196** |
| MDN, HTML | 126 | **93** | 149 | **118** |
| Hacker News | **505** | 541 | **850** | 879 |
| mauriciowolff.com/blog | **107** | 130 | 251 | **187** |

**The result depends on the browser's state.** In a new tab of a browser that was already open, Bloodscape was faster on five of the eight pages. In a browser that had just started, Chrome was faster on six. BBC News is uneven there: Bloodscape's median is 706 ms, but one run took 272. Shields were off, as they are for the commands. In the window they are on.

## With the window code

These ran Bloodscape's window without showing it. Its Metal surfaces count.

| | Memory (MiB) | Processes |
|---|---|---:|
| One tab | **247** (247, 247, 247, 246, 246) | 4 |
| Five tabs, all loaded | **367** (367, 355, 372) | 8 |
| Five tabs, four asleep | **251** (251, 251, 251) | 4 |

**One tab takes less since 31 December: 147 MiB** (147, 146, 147), measured the same way with build `a0aeafa`. The window used to draw a frame every second while nothing moved, which kept memory of the graphics driver in use. The rows with five tabs are from before.

**There is no Chrome number for this table**, because nothing here was on the screen. The next one has both.

### Both windows on the screen

Measured on 31 December with the app built at 18:23 that day. Each browser had one window of 1200 by 864 on the built-in 2x display, with mauriciowolff.com open and an empty profile. The windows took turns, and the numbers were read after 40 seconds. The Mac was in use meanwhile.

| | Bloodscape | Chrome 159 |
|---|---|---|
| Memory, one tab (MiB) | **168** (168, 168, 171) | **297** (297, 301, 297) |
| Processes | 4 | 7 |

Chrome gives up the pixels of a window that others cover, and Bloodscape doesn't. Chrome ran with `--disable-backgrounding-occluded-windows`, so that both kept theirs.

### Launch and scrolling

Measured on 31 December with the window code of `233abee` and an engine built that day. Each line gives the median and then every run.

| | Bloodscape |
|---|---|
| App launch until a page on the same Mac shows (ms) | **125** (128, 122, 125, 130, 125, 122, 120) |
| App launch until mauriciowolff.com shows (ms) | **402** (345, 402, 396, 483, 331, 504, 471) |
| Scrolling mauriciowolff.com/blog (frames a second) | **120** (120.0, 120.0, 119.9) |
| Scrolling Wikipedia, Web browser (frames a second) | **118** (117.8, 117.5, 118.0) |
| Wheel to new frame, mauriciowolff.com/blog (ms) | **6.1** (6.3, 5.9, 6.1) |
| Wheel to new frame, Wikipedia (ms) | **6.2** (5.9, 6.2, 6.5) |

A frame counts once it is ready for the display, which adds its own delay.

## Size on disk

`blood-browser` (26,207,818 bytes) and the window (8,587,187 bytes) take **34.8 MB**. Chrome.app takes 793 MB.

Bloodscape.app as released in version 0.1.0 takes **41.9 MB**, all files counted. That includes the lists for Shields (3.8 MB) and the library for calls (1.6 MB).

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

It takes about 20 minutes and needs a network connection. The pages are listed in [bench/mac.py](../../bench/mac.py). The windows on the screen are a run of their own, which opens them behind the others:

```sh
python3 bench/mac.py --probe out/probe --browser out/blood-browser --only shown
```

The page loads have a script of their own, [bench/load.mjs](../../bench/load.mjs). `--fresh` starts a new browser for each load.

```sh
node bench/load.mjs out/blood-browser
node bench/load.mjs out/blood-browser --fresh
```
