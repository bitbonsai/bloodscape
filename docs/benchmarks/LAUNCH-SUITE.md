# Bloodscape Launch & Landing-Page Benchmark Suite

*Run on demand for milestones, launch verification, and landing-page numbers — NOT on every commit.*

## 1. Industry Browser Benchmarks (vs Chrome 159 & Safari)
Run side-by-side on the same machine, idle (no background builds), 3 runs taking median:
- **Speedometer 3.1** (`https://browserbench.org/Speedometer3.1/`) — real-world React, Vue, Svelte, Angular, Preact, Charts, Editor & News SPA responsiveness.
- **MotionMark 1.3** (`https://browserbench.org/MotionMark1.3/`) — 120 fps Metal GPU compositor, Canvas, and SVG rendering.
- **JetStream 2.2** (`https://browserbench.org/JetStream/`) — JavaScript & WebAssembly compute throughput.

## 2. Diverse 20-Site Real-World Matrix (Load Time, RAM, FPS, JS Errors vs Chrome 159)
- **Baseline / Fast:** `example.com`, `mauriciowolff.com`, `mauriciowolff.com/blog`
- **News & Content:** `news.ycombinator.com`, `en.wikipedia.org/wiki/Web_browser`, `www.bbc.com/news`
- **Modern SPAs & Dev Docs:** `github.com/bitbonsai/bloodscape`, `developer.mozilla.org/en-US/docs/Web/HTML`, `docs.stripe.com`, `vercel.com`, `linear.app`, `npmjs.com`
- **Media, Video & WebGL:** `myarc.dev` (3D WebGL2), `mauriciowolff.com/blog/52` (hardware MP4), `threejs.org/examples/`
- **Complex Grids & E-commerce:** `airbnb.com`, `ikea.com`
- **International (RTL / CJK / Complex Fonts):** `ar.wikipedia.org` (Arabic RTL), `ja.wikipedia.org` (Japanese CJK)
- **Documents & Auth:** `arxiv.org` PDF paper (native inline PDF viewer), `webauthn.io` (Touch ID passkey flow)

## 3. Core Bloodscape Metrics (Already Scripted)
- **Page loads (warm tab & `--fresh`):** `node bench/load.mjs out/blood-browser` and `--fresh`
- **Launch / tab / scroll FPS:** `python3 bench/mac.py --only launch,tabs,scroll`
- **Memory & disk footprint:** 1-tab open/hidden, 5-tab sleeping vs warm, network process RSS, `.app` bundle size
- **Conformance suites:** Chrome 159 Layout Boxes (`99.69%`), CDP Connect (`99.74%`), Honest Web APIs (`95.81%`), Smoke (`50/50`), Sandbox (`188/188`)
