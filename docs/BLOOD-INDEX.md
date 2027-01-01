# Bloodscape Opportunity Index: Blood Ecosystem & Memory-Saving Playbook

*Living index — updated whenever we check `anomalyco/blood` releases/packages, macOS frameworks, or memory-saving patterns. Check this before building new subsystems so we reuse Blood's std/pkg libraries and avoid Chromium-scale bloat.*

**Last updated:** 2027-01-01  
**Bloodscape Blood toolchain:** **`v0.0.30`** (published 2027-01-01, the latest upstream release on the date above — releases drop roughly daily!).

---

## 1. Blood First-Party Packages (`github.com/anomalyco/blood/tree/main/pkg`)

Blood bundles first-party libraries directly in `anomalyco/blood/pkg/` (no external registry). High-value packages for Bloodscape:

| Package | What it gives us | Bloodscape use case |
|---|---|---|
| **`pkg/bsqlite`** | Pure-Blood SQLite 3 reader, transaction engine, WAL writer | **Profiles on disk** (cookies, history, bookmarks, permissions, archive) — replaces the 16 MB JSON file with zero C deps |
| **`pkg/cache`** | Pure-Blood O(1) LRU, Window-TinyLFU, **weighted byte-capacity bounds**, TTL/TTI expiration | **Memory caps** on decoded images, glyphs/fonts, HTTP cache, and tile caches in page & network processes |
| **`pkg/objc`** | Objective-C interop handles, `MainThread`, `blood_objc_try` guards | Call macOS `AVFoundation`, `VideoToolbox`, `PDFKit`, `SecTrust`, `AuthenticationServices`, `NSAccessibility` from Blood without `.m` files |
| **`pkg/ui`** | Retained Metal UI toolkit, `bind_external` (`.Surface` / video buffers), `watch_fd`, `ui.desktop` (Keychain, dialogs, notifications) | Window chrome, sidebar, tabs, spaces, zero-copy Metal compositor & video display |
| **`pkg/motion`** | Pure-Blood springs, designer spring tokens, easing curves, combinators | Smooth 120 Hz Space switches, tab drag/reorder, peek previews |
| **`pkg/pdf`** | Pure-Blood PDF 1.4–1.7 parser, page tree, text extraction, split/merge (`caps: []`, zero unsafe/FFI) | Safe PDF inspection/indexing + pair with macOS `PDFKit` for rendering (avoids bundling PDFium) |
| **`pkg/quic`** | QUIC v1 transport (RFC 9000/9001/9002/9221) via `libngtcp2` + OpenSSL | **HTTP/3** support when we build the network process |
| **`pkg/shader` + `pkg/abi`** | Pure-Blood WGSL subset → MSL 3.x emitter (`Shader.msl`) + `@derive(abi.Metal, abi.Wgsl, abi.Hlsl)` | Maintainable cross-GPU shaders (Metal / WebGPU / Linux Vulkan) & ABI-safe structs |
| **`pkg/gpu`** | Pure-Blood zero-FFI GPU-host contract & deterministic primitives | Cross-platform GPU resource/lease helpers |
| **`pkg/kv`** | Pure-Blood immutable SSTables, Bloom filters, Clock block cache, MVCC | Fast read-heavy indexes (e.g. content-blocker filter lists, URL/history autocomplete) |
| **`pkg/audio`, `pkg/flac`, `pkg/ffv1`** | Pure-Blood zero-alloc audio DSP, FLAC, lossless FFV1 video | Audio utilities & test media (for H.264/HEVC/AV1/AAC playback, borrow macOS `AVFoundation` + `VideoToolbox`) |
| **`pkg/brotli`, `pkg/lz4`, `pkg/xz`, `pkg/zip`** | Pure-Blood compression codecs (`brotli` also compresses since `v0.0.26`) | Fast HTTP decompression & compact tab-state / snapshot compression |
| **`pkg/svg`, `pkg/image`, `pkg/bitmap`, `pkg/color`, `pkg/text`** | Pure-Blood graphics & text primitives | Shared image/color/text utilities |
| **`pkg/crypto`** (new in `v0.0.26`) | Swappable `crypto.Crypto` service with no capabilities: AES-GCM, Ed25519, HMAC, PBKDF2, Argon2 | Candidate for encrypting Profile data with a Keychain-held key *(unaudited, upstream says not for production)* |
| **`pkg/mcp`, `pkg/jsonrpc`, `pkg/http`, `pkg/tls`, `pkg/watch`** | Networking, RPC, MCP, file watching | Agent space MCP control, local IPC, live config reload *(note: `pkg/tls` is unaudited — borrow macOS `SecTrust`/Network for real accounts)* |

### New in `v0.0.29` and `v0.0.30`

Checked against the release notes of [`v0.0.29`](https://github.com/anomalyco/blood/releases/tag/v0.0.29) and [`v0.0.30`](https://github.com/anomalyco/blood/releases/tag/v0.0.30) and their `UPGRADE.md`. `v0.0.30` only fixes things: its API is that of `v0.0.29`. Speedups are upstream's claims, not measured here.

| Addition | What it is | For Bloodscape |
|---|---|---|
| **`@sealed`** | Closes a `trait`, `service` or `struct`: other packages can't implement it, provide a layer for it or build it from a literal | Services that hold authority, such as those of `pkg/sandbox`, and tokens that only their own package may make. Not used yet |
| **Stores per package** | `blood check`, `blood test` and `blood build` load only the packages that the target needs | Quicker runs on one package, such as `blood test pkg/net` |
| **`Ffi.links`** | One list of `Link` entries in a manifest, each with an optional target, in place of the `common`, `macos`, `linux` and `windows` sections | The seven packages with a `macos: Link` section still build, since the old form is accepted for now. `blood rewrite --pass ffi-links --apply` moves them |
| **`std.Log.Sim`** | A log that a test can read back (`std.sim.Log.events()`, `spans()`, `drain()`), without `pkg/log` | Tests of anything that logs through `std.Log` |
| **RSA and ECDSA in `crypto.Crypto`** | Sign and verify with RSA (PKCS#1 v1.5 and PSS), P-256 and P-384, with types in `crypto.rsa`, `crypto.p256` and `crypto.p384`. Only `crypto.awslc` implements them: `crypto.Unaudited` answers `Error.Unsupported` | Not used. `pkg/webcrypto` and `pkg/tls12` have RSA and ECDSA of their own. AWS-LC could replace them for native code. Needs `allow_ffi` and `caps: [.Random]` |
| **`pkg/s3/sigv4`** | Signs S3 requests and URLs. No capabilities, no FFI | None today. Would suit sync or backup to the user's own bucket |
| **`pkg/epub`** | Reads EPUB 2 and 3 and writes EPUB 3. No capabilities, no FFI | Open books in a tab, or save Reader pages as a book |
| **`pkg/bibtex`** | Reads BibTeX files | None today |
| **`pkg/html`, `pkg/xml`, `pkg/pdf`** | A tolerant HTML parser with limits, a streaming XML writer, and document info, page boxes and outlines of a PDF | The PDF outline suits a table of contents in the viewer. Pages keep `pkg/html5` |
| **`View.editor` with `EditorSpec`** | One text editor view with input methods, scrolling and selection | Candidate for longer text in the window, such as Site Search or userscripts |

What this upgrade asked of our code, and will ask of new code:
- **`std.os.from_raw` needs `std.os.Libc`.** Making a descriptor out of a number is authority now, and only `main` and tests can provide it. Hand over an owned `std.os.Fd` where you can: the I/O thread gets its socket to the network process that way, so `net.Config` has no `link` any more. `pkg/netio` declares `ffi: Ffi {}` for the network process, which gets its sockets as numbers, and packages that use it say `allow_ffi: true`.
- **`std.sys.Poller` can't be copied,** nor can a struct that holds one. `let _ = line` on such a parameter is an error. Leave it out.
- **`impl` takes no `pub`, and neither do its methods or the operations of a `layer`.** `priv impl` is only for a type or trait that is itself `priv`.
- **Don't assign to a borrowed local while something borrowed from it is in use.** Returning or storing a `view buf<T>` made from one fails with `view_escapes`. Bind a new name or `.clone()`.
- **Arm64 needs Clang 18, or Apple Clang 17.** `install.sh` checks it. Debian 12 has `clang-19`.
- **`blood` refuses a checkout pinned below `0.0.30`** (`OLDEST_CHECKOUT_PIN`). In an older branch set `BLOOD_TOOLCHAIN=0.0.28`, or merge the new pin.

### New in `v0.0.27` and `v0.0.28`

Checked against the release notes of [`v0.0.27`](https://github.com/anomalyco/blood/releases/tag/v0.0.27) and [`v0.0.28`](https://github.com/anomalyco/blood/releases/tag/v0.0.28), their `UPGRADE.md` and the source at the tag. Speedups are upstream's claims, not measured here.

| Addition | What it is | For Bloodscape |
|---|---|---|
| **`tls.awslc`, `crypto.awslc`** (`v0.0.28`) | AWS-LC linked statically, as a backend for `tls.Tls` and `crypto.Crypto`. Runs on macOS too, and replaces `tls.openssl` and `crypto.openssl`. Needs `allow_ffi` | Not used. The network process does TLS in `pkg/tls12`. `tls.awslc` speaks TLS 1.3 only, so it can't replace that alone: sites on TLS 1.2 would stop loading |
| **`motion.WheelEase`** (`v0.0.28`) | Smooth scrolling for wheels that turn in notches. `ui.Scroll` and `ui.List` use it by themselves; `ui.Input.Wheel` gains `notch` and `page` | The window's own lists get it for free. Pages still get raw wheel steps: easing them would be work in `pkg/shell` |
| **1024 uploaded image slots in `ui`** (`v0.0.27`) | A higher limit on images held by a window | More favicons and previews at once |
| **2 and 4 shard `Release` builds** (`v0.0.27`) | Small apps rebuild only the part that was edited | Helps small tools and probes, not `app.main` |
| **`pkg/mcp/*`** (`v0.0.27`) | Eight packages: `client`, `testing`, `http`, `oauth`, `process`, `skills`, `events`, `tasks` | Candidates for the MCP server and Agent space, which have their own code today |
| **`pkg/text/font`** (`v0.0.27`) | TrueType and OpenType parser with no capabilities. No variable fonts yet | Compare with `pkg/fonts` before growing that. Not a replacement while variable fonts are missing |
| **`bsqlite` speedups** (both) | Less overhead in small commits, inserts, row lookups and long values; full-text search streams its tokens | Profile databases get it without changes |

What this upgrade asked of our code, and will ask of new code:
- **Every root `Grant` names its `source`**, such as `.Blood`.
- **`bsqlite` needs the `.Random` capability.** SQL `random()` and `randomblob()` fail until the database is seeded. Bloodscape calls neither.
- **Code that uses `http`'s client or `tls.io` must declare `needs { tls.Tls }`** and pick a backend at `main`. Bloodscape uses only their parsers, HTTP/2 headers and WebSocket framing, so nothing changed.
- **`Vec.filled` and the like need `T: std.Clone`**, and a typed C pointer must come from `std.ffi`.

### New in `v0.0.26`

Checked against the [release notes](https://github.com/anomalyco/blood/releases/tag/v0.0.26), its `api-diff.txt` and the source at the tag. Bloodscape uses none of it yet.

| Addition | What it is | For Bloodscape |
|---|---|---|
| **`ui.HostCap.QuadFrost`** | Tells whether the host can blur behind single overlay quads (`Style.frost`). **macOS only**, at most 8 per frame, blurs the window's own base layer | Frosted menus, peeks and popovers in the window chrome. Not for a page's `backdrop-filter`: that stays in `pkg/compositor` |
| **`View.on_right_click`** (with `ui.engine.Action.Secondary`) | A right-click handler on any view, with a route of its own apart from the primary action | Right-click on sidebar tabs and toolbar buttons |
| **`ui.terminal.DragState.Overlay`** | Pointer capture on the find and paste boxes of Blood's *terminal* widget | None. It isn't drag and drop for tabs |
| **`tls.Tls`, `http.ClientTls`** | TLS as a service with swappable layers, also under the HTTP client | A seam for another TLS backend in the network process |
| **`image` TIFF, TGA, `Image16`** | Two more formats, and 16 bits per channel for PNG and TIFF | Pages must not get the new decoders: `paint.probe` refuses both, as Chrome doesn't show them |
| **`brotli.compress`** | Brotli encoder, quality and window as options | Small tab-state and cache files |
| **`std.NonEmptyVec`, `Option.cloned`, `Bytes.with_vec`** | Std helpers | Use where they fit |
| **`blood pkg search`** | Searches the first-party package list offline | Quicker than the `gh api` call below |

What the upgrade asked of our code, and will ask of new code:
- **A package must declare every package it names** in `deps` or `test_deps`. `net.cookie_site` moved from `pkg/netio` to `pkg/net` for this, so that `engine` still can't reach the I/O package.
- **Numbers and booleans out of `get_view` are plain values.** `.to_owned()` on them is an error now.
- **A generic value passed by `move` to a callback needs `T: std.Storable`.**
- **`{ CONST }` in a pattern always binds a new name, silently.** Write `{ name: CONST }` to compare.
- **`wyhash` digests changed and `kv` files of older versions are refused.** Bloodscape stores neither.

**Watchlist for upcoming Blood releases (`v0.0.31+`):**
- `pkg/ui`: extra accessibility roles (links, headings, tables), file drop, custom macOS menus, Linux IME/Wayland improvements.
- Compiler / runtime: incremental build speed & build-RAM reductions (currently ~16–20 GB for `app.main`), arena/allocator tuning.
- New `pkg/` additions: check `gh api repos/anomalyco/blood/contents/pkg` and `gh api 'repos/anomalyco/blood/releases?per_page=5'` before each major wave.

---

## 2. macOS OS Frameworks to Borrow (Zero Binary Bloat)

Instead of bundling multi-hundred-MB C++ libraries like Chromium:
- **Video & Audio codecs:** `AVFoundation` + `VideoToolbox` in a sandboxed `pkg/media` process → zero-copy `CVPixelBuffer` / `IOSurface` straight into `ui.Window.bind_external`.
- **PDF viewer:** `PDFKit` (paired with `pkg/pdf` if we want sandboxed parsing/search).
- **Certificate trust & revocation:** `Security.framework` (`SecTrust`) + Keychain (`ui.desktop`).
- **Passkeys:** `AuthenticationServices` via `pkg/objc`.
- **DevTools UI:** Reuse Chrome's DevTools frontend over our existing CDP protocol (or a lightweight native Inspector pane) instead of writing a full DevTools suite.
- **WebRTC:** Not in Blood or macOS WebKit-free APIs; if needed for video calls, isolate `libdatachannel`/`libwebrtc` in an on-demand sandboxed helper process so it costs **0 MiB** when no call is active.
- **JS JIT:** Keep upstream interpreter as default; build the swappable JS engine seam (`t004`) so Boomkat (once JIT + Wasm land) or another JIT engine can plug in.

---

## 3. Memory-Saving Playbook (Lessons from myArc + Bloodscape-Specific Wins)

*Goal: keep Bloodscape's RAM as low as possible without compromising responsiveness, tracked in `docs/benchmarks/bench1.md`, `bench2.md`, … after every wave.*

### Patterns proven in `~/bit/myarc` (concepts only, no code copied)
1. **Dormant-by-default tabs, Pins & Favorites:** Restored tabs and Pins start **dormant** (metadata only: URL, title, favicon, Space ID, scroll offset — **0 processes, 0 MiB RAM**) and spawn a page process only when clicked.
2. **Lazy Profile loading (`spaces_index`):** Keep a tiny top-level index of `{profile_id → spaces[]}` so the sidebar shows other Profiles' Spaces without loading their cookies, SQLite DBs, caches, or network processes until the user actually switches to that Profile.
3. **Auto-Archive with browser-open clock:** Automatically archive inactive temporary ("Today") tabs after a configurable interval measured only in **browser-open seconds** (monotonic clock, capped at 10 min per tick so a sleeping Mac doesn't expire tabs). Skip foreground/split tabs, audio-playing tabs, captured/PiP tabs, and `beforeunload` pages. Archiving kills the page process completely while keeping the tab searchable and 1-click restorable.
4. **Sidebar virtualization & bounded parser allocations:** Virtualize long tab/archive lists and never spawn renderers for hidden Pins.

### Bloodscape-specific memory levers (beyond Chromium/myArc)
1. **3-tier tab lifecycle:**
   - **Active (foreground):** full Metal layer tree + page worker.
   - **Warm / Background (immediate on tab hide):** immediately send `encode_clear` / drop Metal GPU textures (**saves ~24–64 MiB VRAM per hidden tab**), trim decoded bitmap & paint tile caches via `pkg/cache` weighted byte limits, and throttle timers — keeping DOM/JS state alive for instant switch-back.
   - **Sleeping / Dormant (after idle timeout, e.g. 5–15 min, or under memory pressure):** serialize minimal state (URL, title, scroll position, session history, form drafts if safe) and **terminate the page worker process** — dropping tab RAM from ~140 MiB to **~0 MiB**!
2. **Profile the `142 MiB` page worker (`bench1.md`):** Measure where those 142 MiB go on a simple page (`mauriciowolff.com`): font tables, decoded images, JS runtime startup heap, CSS/DOM arenas. Apply `pkg/cache` weighted byte caps so caches shrink automatically when idle.
3. **Slim coordinator / network processes:** Keep the `33 MiB` coordinator and future network process strictly free of page-engine/font/raster heaps.
4. **On-demand helper processes:** Media decoding (`pkg/media`), PDF viewing, and any future WebRTC helper spawn **only** when a tab uses them and exit shortly after the last consumer closes.
