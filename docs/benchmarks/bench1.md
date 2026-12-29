# Navita Benchmark #1 (`bench1.md`)

**Date:** 2026-12-29  
**Commit:** `navita-dev` `e1d878c` (after `t018a`–`t020` Unified Metal GPU Layer Compositor + `t018b` Home logo fix + retiring `scrollgpu`)  
**Machine:** Apple M5 Pro, macOS 26.7.4  
**Test page:** `https://mauriciowolff.com` (fresh temp profile, 1 tab, 1200×864 headless, full descendant process tree measured 5 s after launch)

## Disk Size

| Browser | Size on Disk | Ratio vs Navita |
|---|---|---|
| **Navita** (`out/navita` 2.9 MB + `out/blood-browser` 24 MB) | **26.9 MB** | 1.0× |
| **myArc** (`/Applications/myArc.app`) | **380 MB** | 14.1× |
| **Google Chrome** (`/Applications/Google Chrome.app`) | **756 MB** | 28.1× |
| **Arc** (`/Applications/Arc.app`) | **894 MB** | 33.2× |

## Live Memory (1-Tab Apples-to-Apples, Full Process Tree RSS)

| Browser | Total RSS | Processes | Ratio vs Navita |
|---|---|---|---|
| **Navita** (`out/probe` + `out/blood-browser`) | **241.0 MiB** | **3** | 1.0× |
| **myArc** (`--headless=new`, fresh `--user-data-dir`) | **924.7 MiB** | **8** | 3.8× |
| **Google Chrome** (`--headless=new`, fresh `--user-data-dir`) | **939.1 MiB** | **10** | 3.9× |

### Process Breakdown

- **Navita (241.0 MiB, 3 procs):**
  - `142.2 MiB` `blood-browser` (sandboxed page worker)
  - `66.0 MiB` `probe` (window + Metal GPU compositor)
  - `32.8 MiB` `blood-browser` (coordinator)
- **myArc (924.7 MiB, 8 procs):**
  - `285.8 MiB` `myArc` (main browser)
  - `120.9`, `118.5`, `112.4`, `110.9`, `74.3`, `64.3`, `37.6 MiB` (7 helper/renderer processes)
- **Google Chrome (939.1 MiB, 10 procs):**
  - `194.5 MiB` `Google Chrome` (main browser)
  - `128.6`, `120.1`, `107.9`, `77.1`, `73.7`, `73.4`, `65.5`, `60.9`, `37.3 MiB` (9 helper/renderer processes)

## Metal GPU & Frame Performance (`navita-dev` `e1d878c`)

- **GPU frame time (2400×1728):** `0.3–1.4 ms` (`0.47–0.64 ms` median on 2400×1600 compositor benchmark)
- **GPU texture VRAM (`mauriciowolff.com`):** `24 MiB` (`32 MiB` on `/blog`)
- **Scroll rate (`/blog`):** `120.0 fps` (`3.2 ms` median wheel-to-bound-frame, `0` reversals)

## Caveats & Feature Scope at `bench1`

- `ps` RSS double-counts shared read-only framework pages across multi-process browsers, so actual physical footprint (`phys_footprint`) is somewhat lower than summed RSS (especially for Chromium's 8–10 processes).
- At `bench1`, Navita has: native macOS window, address bar, Back/Forward/Reload, dark/light mode, macOS Seatbelt page sandbox, View Transitions Step 2, and unified Metal GPU layer compositor.
- At `bench1`, Navita does **not** yet include: multi-tab UI, profiles/spaces on disk, separate network process, video codecs (`AVFoundation`/`VideoToolbox`), PDF viewer (`PDFKit`), WebRTC, DevTools UI, or a JS JIT.
