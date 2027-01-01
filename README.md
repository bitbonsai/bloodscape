<p align="center">
  <img src="docs/assets/logo.png" alt="Bloodscape logo: an ivory B dipping into a crimson pool" width="180">
</p>

<h1 align="center">Bloodscape</h1>

<p align="center">A native browser written in <a href="https://blood-lang.org/">Blood</a>, for people and their agents.</p>

<p align="center">
  <a href="https://bloodscape.org/">Website</a> · <a href="#use-it-with-an-agent">Agent CLI &amp; MCP</a> · <a href="#build-it">Build it</a> · <a href="docs/SUPPORT.md">What works</a> · <a href="ROADMAP.md">Roadmap</a> · <a href="docs/ARCHITECTURE.md">Architecture</a> · <a href="docs/benchmarks/bench5.md">Benchmarks</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-0.1%20pre--release-58000b" alt="Status: 0.1 pre-release">
  <img src="https://img.shields.io/badge/macOS-15%2B%20(arm64)-000000?logo=apple&logoColor=white" alt="macOS 15 or later on Apple silicon">
  <a href="https://blood-lang.org/"><img src="https://img.shields.io/badge/written%20in-Blood-ff545b" alt="Written in Blood"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2ea44f" alt="MIT license"></a>
  <a href="https://github.com/bitbonsai/bloodscape/stargazers"><img src="https://img.shields.io/github/stars/bitbonsai/bloodscape?color=58000b" alt="GitHub stars"></a>
</p>

<p align="center">
  <img src="docs/assets/demo.webp" alt="Bloodscape interactive desktop demo: warm frosted glass sidebar with Favorites, Personal Profile and Spaces, nested folders, and an editorial web page" width="900">
</p>

Bloodscape is a native macOS browser with its own engine — HTML, CSS, layout, painting, Metal GPU compositing and JavaScript are written in Blood, with no Chromium or WebKit inside. You browse in a quiet, sandboxed native window. Your agents get a fast, isolated headless browser they can drive from the `bloodscape` CLI, over MCP, or with Playwright and Puppeteer.

> [!WARNING]
> Version 0.1 is an early pre-release. Nobody outside the project has audited its security yet, so don't use it for banking, real passwords or sensitive accounts.

## What works today

In the macOS window:

- **Profiles, Spaces & Tabs:** sidebar with Favorites, nested folders, pinned and temporary tabs, automatic tab sleeping, and isolated Profiles (`profile.sqlite` with Keychain-encrypted cookies and per-Profile network processes).
- **Command Bar (`⌘T`) & Navigation:** switch tabs, open URLs, or press `Tab` / `/` / `⌘⇧P` for actions. Includes Split View (`⌘⇧D`), trackpad back/forward and Space/Profile gestures, and domain/app Routing with Peek and Drop overlays.
- **Live Settings (`⌘,`):** customize window color, gradient, tint opacity, blur, chrome grain, roundness, and Top or Sidebar location bar live.
- **Shields:** native ad and tracker blocker shipping with EasyList and EasyPrivacy (102,000+ domains, 4-day refresh, zero overhead on headless CLI runs).
- **Reader Mode (`⌘⇧R`):** floating glass controls, Listen voice readout (`AVSpeechSynthesizer`), typography popover, inline images and links.
- **DevTools (`⌘K` or `⌘⌥I`):** Console, Network, and Elements with in-place text and CSS live editing, **Copy Diff**, and **Copy for agent** (selected HTML, matched CSS rules, and live-edit diff with secrets redacted).
- **Media, WebGL2, PDF & Passkeys:** inline PDFs, AVFoundation/VideoToolbox hardware video, Web Audio, Metal GPU WebGL2, WebRTC, and Touch ID passkeys.

From the command line, on macOS and Linux:

- Screenshots, PDFs, Markdown, text, links and structured data from any page.
- An MCP server with 24 `browser_*` tools.
- A CDP and WebDriver server for Playwright, Puppeteer and Selenium.

[What works and what doesn't](docs/SUPPORT.md) has the full list.

## How it compares with Chrome

An agent has to wait for its browser to start. Here is the headless engine next to Chrome 159 on an Apple M5 Pro:

| | Bloodscape | Chrome 159 |
|---|---:|---:|
| Ready for an agent | 12 ms | 272 ms |
| Screenshot of a 1,500-row table | 45 ms | 455 ms |
| Memory, one page | 35 MiB | 216 MiB |
| Memory, five pages | 149 MiB | 343 MiB |
| Size on disk | 34.8 MB | 793 MB |

Chrome is still faster on heavy JavaScript apps because Bloodscape runs JavaScript in an interpreter. [Benchmark 5](docs/benchmarks/bench5.md) has every run and the script.

## Use it with an agent

Open Bloodscape, press `⌘T` (then `Tab` for Actions), and run **Install Command Line Tool** to link `bloodscape` onto your `PATH`. Each CLI command runs in its own isolated browser and never touches your personal Profiles.

Read a page as Markdown or take a screenshot:

```sh
bloodscape markdown https://example.com
bloodscape screenshot https://example.com -o page.png
```

Add the MCP server to Claude Code:

```sh
claude mcp add bloodscape -- bloodscape mcp
```

Or without linking `bloodscape` on `PATH` first:

```sh
claude mcp add bloodscape -- /Applications/Bloodscape.app/Contents/MacOS/blood-browser mcp
```

Let Playwright or Puppeteer connect on port 9222 (loopback only by default):

```sh
bloodscape serve --cdp --port 9222
```

Guides: [MCP](docs/MCP.md) · [DevTools Protocol (CDP)](docs/CDP.md) · [WebDriver](docs/WEBDRIVER.md) · [Terminal Agent](docs/AGENT.md).

## Build it

You need a Mac with Apple silicon, macOS 15 or later, Xcode Command Line Tools and about 20 GB of memory.

```sh
git clone https://github.com/bitbonsai/bloodscape.git
cd bloodscape
./install.sh doctor
./install.sh toolchain
export PATH="$HOME/.blood/bin:$PATH"
```

`doctor` checks prerequisites and `toolchain` installs the pinned Blood compiler. Then build the engine and window and bundle the app:

```sh
blood build app.main --release -o out/blood-browser
blood build shell.main --release -o out/bloodscape
scripts/bundle_macos.sh --shell out/bloodscape --browser out/blood-browser
open out/Bloodscape.app
```

The engine build takes 5 to 20 minutes. For WebRTC calls, build the transport library before bundling (requires CMake or `uvx`) and pass `--rtc-lib out/libdatachannel.dylib`:

```sh
python3 pkg/webrtc/build_lib.py
```

On Linux there is no desktop window yet. `./install.sh build` builds the headless engine and installs it as `blood-browser`.

## Contribute

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to test a change and send it. Report security issues privately as described in [SECURITY.md](SECURITY.md).

## Credits

The engine comes from [Blood Browser](https://github.com/context-dot-dev/blood-browser), released under the MIT License by [Context.dev](https://context.dev) and its contributors. Its own [README](docs/UPSTREAM-README.md) is kept here. Bloodscape is an independent project and isn't affiliated with or endorsed by Context.dev.

## License

[MIT](LICENSE). Third-party files (including EasyList and EasyPrivacy) keep [their own terms](THIRD-PARTY.md).
