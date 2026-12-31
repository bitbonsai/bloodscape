# What works and what doesn't yet

The first two lists are about `blood-browser`, the engine and command line. [The macOS window](#the-macos-window) can do more, and has its own list.

The upstream website in `apps/web` is built from those two lists, so keep each item to one short sentence with a bold name first. Move an item up only once a test proves it. Pass rates are in [CONFORMANCE.md](CONFORMANCE.md), every DevTools gap is in [CDP.md](CDP.md).

## Works

- **JavaScript.** Modern syntax with modules, promises, async functions and generators.
- **Pages.** HTML, CSS with flexbox, grid, tables, 3D transforms and vertical text, web fonts, images and SVG.
- **Output.** PNG and JPEG screenshots, Markdown, HTML, text, links, metadata, tables, PDF and structured extraction.
- **Actions.** Click, type, press, hover, select, scroll, wait and run scripts before reading a page.
- **Network.** HTTP and HTTPS, cookies, compression, and HTTP, HTTPS and SOCKS5 proxies.
- **Playwright and Puppeteer.** Common scripts run unmodified over the Chrome DevTools Protocol, with isolated script worlds, workers, popups and downloads.
- **Selenium.** Scripts run over WebDriver.
- **WebDriver BiDi.** Navigation, scripts, console messages, downloads, workers and network interception, from Selenium and Puppeteer.
- **Agent.** Use explicit commands or ask a local model to read a page through llama.cpp or Ollama.
- **Saved scripts.** Run JavaScript files with the page API without a model.
- **MCP server.** Connect Claude Code, Codex or Cursor over standard I/O, or use Streamable HTTP.
- **HTTP service.** Return several outputs from a single page load, with optional bearer authentication.

## Not yet

- **Looking exactly like Chrome.** Many pages still differ from Chrome in layout or detail.
- **All of WebDriver.** Some of the standard's own tests that Chrome passes still fail here.
- **Live service tests.** Hosted model providers and paid search APIs were tested with local responses only.
- **All of DevTools.** Traces contain fewer events than Chrome’s, and JavaScript coverage works by function, not by block.
- **Audio and video outside the window.** Media plays only in the macOS window; elsewhere pages show their player and its cover.
- **Stealth.** Pages that block automated browsers will block this one.
- **An audit.** Blood is pre-alpha and its TLS code hasn't been audited, so don't rely on it for secrets.
- **Long WebGL draws.** In the macOS window, and in screenshots and PDFs made with `--gpu` on macOS, the GPU draws most canvases. Elsewhere, and for what it can't draw, the software renderer limits each draw to **1.2 seconds** while a context has used less than **2.4 seconds** drawing time, then to **350 ms**, plus an instruction budget, to prevent a page from monopolizing the process. A time-truncated draw reports `OUT_OF_MEMORY` and emits one console warning per context because its framebuffer may contain partial geometry; instruction-budget exhaustion also reports `OUT_OF_MEMORY` but does not claim that a time limit caused it.

## The macOS window

Works:

- **Tabs, Spaces and Profiles.** Tabs come back after a restart. Each Profile has its own cookies, storage and history.
- **Sleeping tabs.** A tab gives up its page process after 10 minutes in the background, and loads again when you open it.
- **Video and audio.** macOS decodes them. Web Audio plays too.
- **WebGL2.** The GPU draws it through Metal.
- **PDFs.** They open in the tab.
- **Reader Mode.** It shows an article with its links and pictures, with a choice of typeface, size and paper. macOS can read it aloud. Pictures over 256 KiB, AVIF and SVG are left out.
- **DevTools.** Console, Network and Elements, docked at any edge. Text and CSS can be edited in place.
- **Everyday tools.** Find in page, zoom, downloads, copy and paste, and a context menu.
- **Sandbox.** Page processes can't open network connections or read your files.

Not yet:

- **Passkeys on real sites.** Touch ID passkeys have unit tests only.
- **Composed text.** Japanese, Chinese and Korean input doesn't work inside pages.
- **VoiceOver.** Screen readers don't get the page's content.
- **Calls on real sites.** WebRTC connects two pages with sound, pictures and data in tests. Nobody has made a call on Google Meet or any other site with it. [Calls](#calls-in-the-window) lists what is missing.
- **Updates.** The app doesn't update itself.
- **Linux and Windows.** The window runs on macOS only.

## Calls in the window

- **Codecs.** Video is H.264 only and sound is Opus only. macOS has no VP8 encoder or decoder in VideoToolbox, so VP8 is a follow-up. A site that offers only VP8, VP9 or AV1 gets no video from us and shows us none.
- **Pictures.** Four videos show at a time. There is no screen sharing and no simulcast.
- **What a connection can't change.** Its ICE servers, transport policy, certificates and bundle policy stay as they were when it was made, and ICE can't be restarted. `setConfiguration`, `restartIce` and `iceRestart` fail for anything else. A session description that a script has changed is refused with `InvalidModificationError`.
- **What a sender can't change.** `setParameters` turns a sender on and off. A limit on bitrate, frame rate or size that the window wouldn't keep by itself fails with `NotSupportedError`, and so does another stream for a track.
- **Relays.** TURN works over UDP. Addresses with `turns:` or TCP are skipped.
- **Devices.** Only a page and its frames of the same origin can use or list cameras and microphones. A camera ignores an exact size or frame rate in `getUserMedia`; `getSettings` tells what came. A page loses them, and can't ask again before it is loaded anew, when a window that it opened in its own process goes to another site, or when it was left for another site and came back out of the history cache.

## Details

- **Audio and video outside the window.** `canPlayType` answers as Chrome does, so that pages show their player and its cover instead of an "unsupported" message. The element then stays without data, and `play()` is rejected.
