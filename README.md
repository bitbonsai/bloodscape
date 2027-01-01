<p align="center">
  <img src="docs/assets/logo.png" alt="Bloodscape logo: an ivory B dipping into a crimson pool" width="180">
</p>

<h1 align="center">Bloodscape</h1>

<p align="center">A browser written in <a href="https://blood-lang.org/">Blood</a>, for people and their agents.</p>

<p align="center">
  <a href="https://bloodscape.org/">Website</a> · <a href="https://github.com/bitbonsai/bloodscape/releases/latest">Download</a> · <a href="#how-to-use-bloodscape-with-an-agent">Agent CLI &amp; MCP</a> · <a href="#how-to-build-from-source">Build from source</a> · <a href="docs/SUPPORT.md">Features</a> · <a href="docs/ARCHITECTURE.md">Architecture</a>
</p>

<p align="center">
  <a href="https://github.com/bitbonsai/bloodscape/releases/latest"><img src="https://img.shields.io/badge/release-v0.1.0-58000b" alt="Release v0.1.0"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B%20(arm64)-000000?logo=apple&logoColor=white" alt="macOS 15 or later on Apple silicon">
  <a href="https://blood-lang.org/"><img src="https://img.shields.io/badge/written%20in-Blood-ff545b" alt="Written in Blood"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2ea44f" alt="MIT license"></a>
  <a href="https://github.com/bitbonsai/bloodscape/stargazers"><img src="https://img.shields.io/github/stars/bitbonsai/bloodscape?color=58000b" alt="GitHub stars"></a>
</p>

<p align="center">
  <img src="docs/assets/demo.webp" alt="Bloodscape desktop demo showing the sidebar with Favorites, Personal Profile and Spaces, nested folders, and an open page" width="900">
</p>

Bloodscape is a macOS browser built on its own engine. HTML, CSS, layout, painting, Metal GPU compositing, and JavaScript are written in Blood, with no Chromium or WebKit inside. Desktop browsing runs in a sandboxed macOS window; automation runs through the `bloodscape` CLI, MCP, CDP, or WebDriver in separate headless processes.

## How to install

Bloodscape requires macOS 15 or later on Apple silicon.

1. Download `Bloodscape-0.1.0-arm64.zip` from [the latest release](https://github.com/bitbonsai/bloodscape/releases/latest).
2. Unzip the archive and drag `Bloodscape.app` into `/Applications`.
3. Open Bloodscape, press `⌘T` then `Tab`, and run **Install Command Line Tool** to link `bloodscape` onto your `PATH`.

## How to use Bloodscape with an agent

Every CLI command starts its own headless engine and never reads your personal Profiles.

To fetch a page as Markdown or save a screenshot:

```sh
bloodscape markdown https://example.com
bloodscape screenshot https://example.com -o page.png
```

To register the MCP server (24 `browser_*` tools) in Claude Code:

```sh
claude mcp add bloodscape -- bloodscape mcp
```

If you have not linked `bloodscape` onto your `PATH`, point directly to the bundled binary:

```sh
claude mcp add bloodscape -- /Applications/Bloodscape.app/Contents/MacOS/blood-browser mcp
```

To expose a CDP endpoint on `127.0.0.1:9222` for Playwright or Puppeteer:

```sh
bloodscape serve --cdp --port 9222
```

Refer to [docs/MCP.md](docs/MCP.md), [docs/CDP.md](docs/CDP.md), [docs/WEBDRIVER.md](docs/WEBDRIVER.md), and [docs/AGENT.md](docs/AGENT.md) for all flags and protocols.

## How to build from source

Prerequisites on macOS: Apple silicon, macOS 15 or later, Xcode Command Line Tools, and 20 GB of free memory.

1. Clone the repository and install the pinned Blood compiler:

```sh
git clone https://github.com/bitbonsai/bloodscape.git
cd bloodscape
./install.sh doctor
./install.sh toolchain
export PATH="$HOME/.blood/bin:$PATH"
```

2. Build the headless engine (`5` to `20` minutes) and the desktop shell, then bundle the app:

```sh
blood build app.main --release -o out/blood-browser
blood build shell.main --release -o out/bloodscape
scripts/bundle_macos.sh --shell out/bloodscape --browser out/blood-browser
open out/Bloodscape.app
```

To include WebRTC calls, build the transport library first (requires CMake or `uvx`) and pass `--rtc-lib out/libdatachannel.dylib` to `scripts/bundle_macos.sh`:

```sh
python3 pkg/webrtc/build_lib.py
```

To build the headless engine on Linux:

```sh
./install.sh build
```

## Features

Desktop window (macOS):

- Profiles store spaces, tabs, history, permissions, favicons, and AES-256-GCM encrypted cookies in per-Profile `profile.sqlite` databases with keys in macOS Keychain. Each Profile runs its own network process.
- Sidebar organizes Favorites, Spaces, nested folders, pinned tabs, temporary tabs, paired Split View rows (`⌘⇧D`), and automatic tab sleeping.
- Command Bar (`⌘T`, `+ New tab`, or location bar click) switches tabs, opens URLs, runs actions (`Tab`, `/`, or `⌘⇧P`), and scopes Site Search across 9 built-in sites (`gh` + `Tab` + query).
- Settings (`⌘,`) edits window tint, gradient, opacity, blur, grain, roundness, location bar placement, Spaces, and domain/app Routing rules (`Peek`, `Tab`, `Drop`) live.
- Shields ships EasyList and EasyPrivacy (`102,858` domains) beside the app with 4-day HTTPS refresh and zero overhead in headless CLI runs.
- Reader Mode (`⌘⇧R`) provides floating typography controls, inline images and links, and `AVSpeechSynthesizer` Listen readout.
- DevTools (`⌘K` or `⌘⌥I`) provides Console, Network, and Elements with live text/CSS editing, Copy Diff, and Copy for agent (selected HTML, matched CSS rules, and diff with secrets redacted).
- Media and web platform support includes inline PDFs, AVFoundation/VideoToolbox hardware video, Web Audio, Metal GPU WebGL2, WebRTC, and Touch ID passkeys.

Command line (macOS and Linux):

- Single-command screenshots, PDFs, Markdown, plain text, links, and structured extraction.
- MCP server with 24 `browser_*` tools.
- CDP and WebDriver servers for Playwright, Puppeteer, and Selenium.

See [docs/SUPPORT.md](docs/SUPPORT.md) for the complete support matrix.

## Benchmarks

Headless engine compared with Chrome 159 on an Apple M5 Pro:

| Metric | Bloodscape | Chrome 159 |
|---|---:|---:|
| Startup to first command | 12 ms | 272 ms |
| Screenshot of a 1,500-row table | 45 ms | 455 ms |
| Memory, 1 page | 35 MiB | 216 MiB |
| Memory, 5 pages | 149 MiB | 343 MiB |
| Size on disk | 34.8 MB | 793 MB |

See [docs/benchmarks/bench5.md](docs/benchmarks/bench5.md) for all runs and reproduction scripts.

## Documentation

- Reference: [Feature support](docs/SUPPORT.md) · [MCP tools](docs/MCP.md) · [CDP](docs/CDP.md) · [WebDriver](docs/WEBDRIVER.md) · [Terminal agent](docs/AGENT.md)
- Explanation: [Architecture](docs/ARCHITECTURE.md) · [Benchmarks](docs/benchmarks/bench5.md) · [Roadmap](ROADMAP.md)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development and test instructions, and [SECURITY.md](SECURITY.md) for private security reporting.

## Credits

The browser engine derives from [Blood Browser](https://github.com/context-dot-dev/blood-browser), released under the MIT License by [Context.dev](https://context.dev) and its contributors ([upstream README](docs/UPSTREAM-README.md)). Bloodscape is an independent project and is not affiliated with or endorsed by Context.dev.

## License

[MIT](LICENSE). Third-party components, including EasyList and EasyPrivacy, keep their own terms in [THIRD-PARTY.md](THIRD-PARTY.md).
