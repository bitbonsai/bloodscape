# Navita Benchmark #2 (`bench2.md`)

**Date:** 2026-12-29  
**Commit:** `tabs-and-spaces-ui` `a929904` (after `t021b` memory trim and `t022` tabs, Spaces and sleeping tabs)  
**Machine:** Apple M5 Pro, macOS 26.7.4  
**Method:** as in `bench1`: 1200×864 headless, fresh temp profile, `ps` RSS of the full descendant process tree. One tab is measured 5 s after launch. Each number is the median of 3 runs.

## One Tab (`https://mauriciowolff.com`)

| Browser | Total RSS | Processes | Runs (MiB) |
|---|---|---|---|
| **Navita `bench2`**, sidebar hidden (same 1200 pt page as `bench1`) | **162.3 MiB** | 3 | 161.4, 162.3, 164.1 |
| **Navita `bench2`**, sidebar open (as it starts, 980 pt page) | **149.1 MiB** | 3 | 147.5, 149.1, 149.2 |
| Navita `bench1` | 241.0 MiB | 3 | |
| myArc (`--headless=new`) | 927.9 MiB (`bench1`: 924.7) | 8 | 924.1, 927.9, 928.8 |
| Google Chrome (`--headless=new`) | 1147.0 MiB (`bench1`: 939.1) | 12 | 931.9, 1147.0, 1149.1 |

Like for like with `bench1` that is 33% less memory. Chrome's total
varied between runs, and its lowest one is close to `bench1`, so its `bench1` number is as good as this one.

| Navita process | `bench1` | `bench2`, sidebar hidden | `bench2`, sidebar open |
|---|---|---|---|
| page | 142.2 | 69.9 | 66.9 |
| window and Metal compositor (`probe`) | 66.0 | 70.7 | 61.2 |
| coordinator | 32.8 | 21.8 | 21.0 |

The coordinator is smaller because it now runs with `MallocLargeCache=0`.

## Five Tabs

`mauriciowolff.com` in front, and behind it `mauriciowolff.com/blog`, `example.com`, Wikipedia's "Web browser" and
`news.ycombinator.com`. All five were opened and loaded in every browser.

| Browser | Total RSS | Processes | Runs (MiB) |
|---|---|---|---|
| **Navita**, 1 active + 4 sleeping | **164.2 MiB** | 3 | 163.2, 164.2, 164.4 |
| **Navita**, 1 active + 2 warm + 2 sleeping | **327.7 MiB** | 5 | 325.2, 327.7, 330.8 |
| **Navita**, 1 active + 4 warm | **437.0 MiB** | 7 | 436.3, 437.0, 437.3 |
| myArc | 1383.4 MiB | 12 | 1364.5, 1383.4, 1386.5 |
| Google Chrome | 1979.3 MiB | 18 | 1970.2, 1979.3, 1982.8 |

- The fair comparison is the row with 4 warm tabs, as every page is still loaded there: 3.2× less than myArc, 4.5× less than Chrome.
- A sleeping tab has no page process. Four of them still leave the tree 15 MiB above a single tab, mostly in the
  coordinator (30 MiB instead of 21) and the window, which keep some of what they used.
- Warm pages took 39 to 109 MiB each. The size depends on the page.
- A tab sleeps after 10 minutes in the background. For this run the probe let that time pass at once (`sleep 700`).

## Speed

| | |
|---|---|
| Scroll on `/blog`, 120 Hz, 2 runs | 120.0 and 118.8 fps, wheel to screen 3.6–3.8 ms median, 7.0 ms p95, 0 reversals |
| Back to a warm tab, 5 switches | 120–122 ms (home), 77 ms (`/blog`) from key press to first frame |
| Back to a sleeping tab, 1 switch | 305 ms (`/blog`), with the page loaded again over the network |

`MallocLargeCache=0` in the coordinator costs no scroll speed: before it, `t021b` measured 119.3–120.0 fps and 7.1–7.3 ms p95.

## Disk Size

| Browser | Size on Disk |
|---|---|
| **Navita** (`out/navita` 3.2 MB + `out/blood-browser` 25.5 MB) | **28.7 MB** |
| myArc | 380 MB |
| Google Chrome | 756 MB |
| Arc | 894 MB |

## Caveats

- `ps` RSS counts pages shared between processes once per process, which weighs on browsers with many processes.
- Navita was measured through `out/probe`, the same window code without a visible window. `out/navita` itself was not measured.
- The two other browsers were opened with one address, and got the other four over DevTools, because headless Chrome takes
  only one. Their five-tab trees were measured 8 s after that, Navita's 5 s after its last tab. Neither had put tabs to sleep.
- Tabs that play sound or hold unsaved input are not yet exempt from sleep: the engine doesn't tell the window about them.
