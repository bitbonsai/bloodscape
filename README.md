<p align="center">
  <img src="docs/assets/logo.png" alt="Bloodscape logo: an ivory B dipping into a crimson pool" width="180">
</p>

<h1 align="center">Bloodscape</h1>

<p align="center">A browser written in <a href="https://blood-lang.org/">Blood</a>, for people and their agents.</p>

<p align="center">
  <a href="#build-it">Build it</a> · <a href="docs/SUPPORT.md">What works</a> · <a href="ROADMAP.md">Roadmap</a> · <a href="docs/ARCHITECTURE.md">Architecture</a> · <a href="docs/benchmarks/bench5.md">Benchmarks</a> · <a href="https://bloodscape.org/">Website</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-0.1%20in%20development-58000b" alt="Status: 0.1 in development">
  <img src="https://img.shields.io/badge/macOS-15%2B%20(arm64)-000000?logo=apple&logoColor=white" alt="macOS 15 or later on Apple silicon">
  <a href="https://blood-lang.org/"><img src="https://img.shields.io/badge/written%20in-Blood-ff545b" alt="Written in Blood"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2ea44f" alt="MIT license"></a>
  <a href="https://github.com/bitbonsai/bloodscape/stargazers"><img src="https://img.shields.io/github/stars/bitbonsai/bloodscape?color=58000b" alt="GitHub stars"></a>
</p>

<p align="center">
  <img src="landing/site/window.webp" alt="The Bloodscape window with tabs in a sidebar, a website in the middle and DevTools docked on the right" width="900">
</p>

Bloodscape is a macOS browser with its own engine. The HTML, CSS, layout, painting and JavaScript are written in Blood, and there's no Chromium inside. You browse in a native window. Your agents get a separate browser they can drive from the command line, over MCP, or with Playwright and Puppeteer.

> [!WARNING]
> Version 0.1 is in development and has no download yet. Nobody outside the project has audited its security, so don't use it for real accounts, passwords or private data.

## What works today

In the window, on macOS:

- Tabs in a sidebar, sorted into Spaces, with Profiles that keep logins apart. Tabs you haven't used for a while go to sleep and give back their memory.
- Reader Mode (`Cmd+Shift+R`), find in page, zoom, downloads and PDFs.
- Video, audio and Web Audio.
- WebGL2 on the GPU, through Metal.
- DevTools (`Cmd+Opt+I`) with a console, network list and element tree. You can edit a page's text and CSS in place and copy the changes as a diff.
- Passkeys with Touch ID. These have unit tests but haven't been tried on a real site yet.

From the command line, on macOS and Linux:

- Screenshots, PDF, Markdown, text, links and structured data from any page.
- A server for Playwright, Puppeteer and Selenium.
- An MCP server with 27 browser tools.

[What works and what doesn't](docs/SUPPORT.md) has the full list.

## How it compares with Chrome

An agent has to wait for its browser to start. This is the engine next to Chrome 159, both without a window, on an Apple M5 Pro:

| | Bloodscape | Chrome 159 |
|---|---:|---:|
| Ready for an agent | 12 ms | 272 ms |
| Screenshot of a 1,500-row table | 45 ms | 455 ms |
| Memory, one page | 35 MiB | 216 MiB |
| Memory, five pages | 149 MiB | 343 MiB |
| Size on disk | 34.8 MB | 793 MB |

Chrome is still ahead on large JavaScript apps, because Bloodscape runs JavaScript in an interpreter. With one tab and its window open, Bloodscape takes 168 MiB and Chrome 297. [Benchmark 5](docs/benchmarks/bench5.md) has every run and the script.

## Build it

You need a Mac with Apple silicon, macOS 15 or later, Xcode's command line tools and about 20 GB of memory.

```sh
git clone https://github.com/bitbonsai/bloodscape.git
cd bloodscape
./install.sh doctor
./install.sh toolchain
export PATH="$HOME/.blood/bin:$PATH"
```

`doctor` tells you what's missing. `toolchain` installs the version of Blood this repository needs. Then build the engine and the window, and put them in an app:

```sh
blood build app.main -o out/blood-browser
blood build shell.main -o out/bloodscape
scripts/bundle_macos.sh --shell out/bloodscape
open out/Bloodscape.app
```

The engine is the slow part, at 5 to 20 minutes.

For WebRTC calls, build the transport library before the last two commands. It needs CMake, or `uvx` to run it. Without the library, pages see a browser that can't make calls.

```sh
python3 pkg/webrtc/build_lib.py
```

On Linux there is no window yet. `./install.sh build` builds the engine and installs it as `blood-browser`.

## Use it with an agent

These commands use the `blood-browser` you just built. Each one starts its own browser with its own cookies, and none of them opens your Profiles.

Read a page or take a picture of it:

```sh
out/blood-browser markdown https://example.com
out/blood-browser screenshot https://example.com -o page.png
```

Add the MCP server to Claude Code:

```sh
claude mcp add blood-browser -- "$PWD/out/blood-browser" mcp
```

Let Playwright or Puppeteer connect to port 9222:

```sh
out/blood-browser serve --cdp --port 9222
```

Anyone who can reach that port controls the browser. It listens on your own machine only, unless you change that.

The guides for [MCP](docs/MCP.md), [the DevTools protocol](docs/CDP.md), [WebDriver](docs/WEBDRIVER.md) and [the terminal agent](docs/AGENT.md) cover the options.

## Contribute

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to test a change and send it. Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## Credits

The engine comes from [Blood Browser](https://github.com/context-dot-dev/blood-browser), which [Context.dev](https://context.dev) and its contributors released under the MIT License. Its own [README](docs/UPSTREAM-README.md) is kept here, and its install commands download Blood Browser, not Bloodscape. Bloodscape is an independent project and isn't affiliated with or endorsed by Context.dev.

## License

[MIT](LICENSE). Third-party files keep [their own terms](THIRD-PARTY.md).
