# Architecture

Bloodscape is two programs. `blood-browser` is a command line, an HTTP service and a browser engine, all in Blood. The window is a second program that starts `blood-browser` and shows its pages; [The window](#the-window) describes it, and the rest of this page is about the engine.
 This page says what the parts are, what each may touch, and the interfaces that let them be built at the same time.

## Ideas that shape everything

1. **Pages hold no authority.** Blood makes every function name the host services it uses. The engine (HTML, CSS, layout, paint, JavaScript, web APIs) names none, so the compiler guarantees that page code can't open a file or a socket. A page asks an I/O thread through `net.Handle`, and every policy lives there: proxies, private networks, size and time limits.
2. **Arenas and indexes, not pointers.** DOM nodes, boxes, styles, syntax nodes and JavaScript objects live in flat arrays and name each other with `u32`s. It's compact, quick to walk, cheap to drop, and a bad index is a trap rather than memory corruption.
3. **One page, one process,** except that a page and the popups it can reach share one ([below](#pages-popups-and-processes)). The service pools workers. Automation can reuse a worker sequentially, never for two live groups at once. A trap, a runaway script or a memory blow-up ends a worker, never the service. Starting one takes a few milliseconds.
4. **Do less.** Nothing is computed until something needs it: scripts are compiled function by function, styles and layout are recomputed only when read after a change, images are decoded only for output that shows them, and Markdown needs no paint.

## Processes and threads

```
blood-browser serve                 blood-browser screenshot URL
  service process                     one page process
    HTTP API, CDP, metrics
    worker 1 ─┐
    worker 2  ├─ page processes
    ...      ─┘

page process
  main thread   js + web + dom + css + layout + paint     no host services
      │  net.Cmd ▼      ▲ net.Event                       (channels in pkg/net/protocol.blood)
  I/O thread    files (fonts, `file:` pages), and on macOS the socket to the network process
      │  net.PageCmd ▼  ▲ net.Event                       (pkg/net/page_wire.blood)
network process, one for each browser context (macOS)
  a thread per page   sockets, TLS, proxies, cache        the threads share cookies, idle connections, names, certificates
```

Elsewhere than on macOS there is no network process yet: the page's I/O thread has the sockets, cookies and cache itself.

The page runs on the main thread because it has the big stack. It waits for events with `Handle.next(timeout)`, where the timeout is its next timer. A synchronous need (sync XHR, a font during forced layout, `document.cookie`) sends a command and waits for the answer, which costs about 20 µs.

Two packages share the `net` namespace. The engine depends only on `pkg/net`, whose capability list is empty. The app also depends on `pkg/netio`, which provides `net.run` and `net.with_io`. Only this second package needs authority to open sockets, read files, or get host randomness. The I/O thread sends a poller waker and the initial clock and seed through a boot channel. The page consumes its linear handle with `Handle.close` (which sends `Quit` and wakes the loop) before `with_io` joins the thread.

## The network process

On macOS a page process can't open a connection: Seatbelt denies it all of them, and the system's name service (`direct network: blocked` in `tests/sandbox`). It starts with one end of a socket pair as descriptor 3, and the browser process passes the other end to the network process of the page's context, together with the page's `net.Config`. That process has no engine, reads no file of the user, and can't connect to the port that drives the browser.

- **What a page can say is a type.** `net.PageCmd` has requests, uploads, `document.cookie` and WebSockets for the page's own use, and nothing else. All other commands (`AllCookies`, `LoadCookies`, `PutCookies`, `ClearCookies`, `SetHeaders`, `ProxyLogin`, `IgnoreCertificateErrors`, `ReadFile`, `BeginPage`, the cache's) have no form on that socket. A frame that isn't a `PageCmd` ends the connection, and `file:` addresses are refused.
- **What a page hears has no cookie in it** but those that its scripts may read. A DevTools client may see all of them, and what it sees comes through the page process. So that gets a mask for each `Cookie` and `Set-Cookie` value (`net.Secret`, `masks.blood`): in the answer to `RequestCookies`, in the raw headers of a request that is looked at, and in those of a WebSocket. The network process tells the browser process first what is under it, which takes it off in `Network` and `Fetch` events and puts one on what a client sends back (`front_secrets.blood`). A mask is only for showing: a page process that sends one back gets no cookie for it, and what goes out is what the jar has at that moment. When a client changes the cookies of a request it was asked about, the browser process says so to the network process (`net.CookieOverride`): for one request, to one address, from that page process. If the server or a proxy asks for a password, they go again only after the client gave one (`HostCmd.RetryOverride`). Of those cookies the ones that were the jar's still end with it, so nothing goes out after `Storage.clearCookies`. Headers that a client sets itself, other than cookies, do reach the page process.
- **The rest comes from the browser process** over a second socket (`net.HostCmd`, `front_network.blood`, `pool_network.blood`). It reads a client's command before it passes it to the page, and orders what follows from it. An order is in the socket before the page hears of the command. The browser process never takes such an order from a page, nor the list of cookies.
- **Uploads** are read by the browser process and sent to the page. **Fonts** the page process reads itself: Seatbelt lets it read the font folders and nothing of the user.
- **The home network** (`space.blood`): a page from a public address gets nothing from `localhost`, private, link-local or unique local addresses, by whatever name, also not through a redirect or a name that turns into such an address after the first look. It fails with `net::ERR_BLOCKED_BY_LOCAL_NETWORK_ACCESS_CHECKS`. A page that is itself at home may. The user may go there: a navigation that a client or the command line asks for is announced by the browser process, and one that a page starts isn't. A navigation says which document began it (`Request.initiator`), so a public frame or popup can't send another window there.
- **Local and public documents in one page process**: with the first public document, in whatever frame or window, the process loses the home network, all of it. That includes the server of a local page beside it, and WebSockets and uploads to it that were already open: a public frame that says it is the page around it looks no different from that page, so `Request.referrer` and `Request.initiator` open nothing any more. Only an address that the browser process names does, and when that is what the only window shows, the process is a local one again. So a local page with a public frame in it can't reach its own server once that frame is there; frames have no process of their own that would keep the two apart. A page process that a page opens starts with what its opener had. Others aren't touched.
- These rules also hold where there is no network process, but there a page process that has been taken over could ignore them, and it has the cookies.
- Behind an HTTP proxy, or a SOCKS proxy that looks names up itself, only the address in the URL counts. For a SOCKS proxy that takes addresses (`socks5:` on the command line) we look the name up, and it gets none of a private address for a public page.
- **What pages share** (`pool.blood`) is in the memory of the context's one network process, so nothing of it reaches another profile. A connection belongs to the page that uses it. When it has been idle for a quarter of a second, or its page ends, it waits up to a minute for another page. It keeps to the site in the address bar it was used under, and one that served two sites, a proxied one, and one made under special certificate or host rules is never passed on. A TLS session that a connection leaves (`tls12.Sessions`) is kept by the same rule, under that site, host and port, and each TLS 1.3 one is used once. Names are shared for as long as their DNS answer allows. Pages also share whether IPv6 has just hung: then an IPv4 address is tried after 25 ms instead of 100, for ten minutes or until IPv6 answers. Clearing cookies or the cache drops all of it. A pool worker's jobs can belong to different sessions, so they share none.
- **Names** (`host_names.blood`): macOS often knows an address already, but Seatbelt keeps the network process from asking it. So under a DevTools, WebDriver or MCP server it asks the browser process (`HostSay.DnsAsk`), which has twelve threads for that and says what the system said, nothing more. The network process judges those addresses like any others. After 150 ms, or at once when the browser process has no answer or no time, it asks the name servers itself. `.local` names never go to the browser process. Pool workers and the terminal agent always ask the name servers.
- **Shields** (`blocklist.blood`, `shield_lists.blood`): in the window each Profile has them on, with our own list, EasyList, EasyPrivacy and a `blocklist.txt` from the Profile's folder. The network process may not read files, so the browser process reads them and sends them before the first page (`HostCmd.ShieldRules`). The first two are files beside the program, in the app's `Resources/blocklists`, because their licence isn't ours. When a window shows its first document and the copies in `blocklists` beside the Profiles are missing or older than four days, a helper (`blood-browser __blocklists`) has `curl` ask easylist.to for them, over HTTPS and up to 8 MiB each. They are replaced whole, count from the next start, and the newer of the two copies is used. The same helper compiles both to one table, `blocklists/shields.table` (`net.DomainTable`: sorted domains that share their beginnings, searched as they are in the file, with a checksum and the versions of the lists in its first line). A network process gets that table as long as it is whole and made from the lists in use, else the lists. It is made on the user's machine and ships with nothing. Behind a proxy the helper compiles and doesn't fetch. There is no timer, and no request where a proxy is set. Only rules for whole domains are understood; exceptions with a path, a type or `domain=` aren't. Without the window Shields are off and no list is opened.
- **The system's certificates** are read once, on a thread of their own, as soon as a browser has its first page, because that takes over 100 ms. A worker reads them when a page first needs them. Until they are there a connection can be opened, but nothing a server says is accepted. The browser process (`sandbox/roots.blood`) asks macOS for them and keeps the answer for its next start in the user's temporary folder, where no locked process can write. It counts for a day at most, and only while macOS's certificates, its trust settings (`/private/var/protected/trustd/private`) and the keychains are the same unchanged files. The file must be the user's own, mode 0600, and no link.
- **Two groups for one server**: requests that must keep out of the home network queue apart from the others. They may use the other group's connection if every address tried for it was on the internet.
- When a network process ends, the pages of its context end as crashed, and new ones get a new process.
- The browser process keeps its copy of a passed socket until the network process says it has it (`HostSay.Attached`). macOS can drop a Unix socket that nobody holds while it is on its way.

## Pages, popups and processes

`window.open` gives the script the new window at once, and `popup.document.body` must work on the next line when the origins match. Two processes can't do that without stopping both for every property. So:

- **Pages that can reach each other share a process.** A popup with an `opener` is another top-level document in its opener's page process: a *browsing context group*. It's to its opener what a same-origin or cross-origin frame is, with the same bridge between heaps and the same checks (`html_heap.blood`, `html_proxy.blood`).
- **Pages that can't, don't.** `noopener`, `noreferrer`, plain `target=_blank` links and pages opened by a client get a process of their own. A script in one can't slow, crash or read the other. They still share cookies and `localStorage` through the front process.
- **`Host.tops` lists the windows of a process.** Each has a browsing context number that never changes, the document it shows now, its opener's number, and its name for `window.open(url, name)`. A `WindowProxy` names the context, so it survives navigation. When a window navigates while others are open, its documents are replaced one by one (`Page.navigate_top`); a window alone starts from a clean `Host`, which is faster and frees everything.
- **To DevTools clients each window is a target.** The page process keeps one `Cdp` per window and says which one a message is about; the front process maps several targets to one process. Closing one target ends its window, and the process goes with the last.
- **Limits.** 20 windows to a process: past that `window.open` answers `null`, as a popup blocker makes it. A trap ends all windows of a group, and clients hear of each crash.

**Frames are not page processes.** Cross-origin frames use the same process boundary as
other frames. A distinct realm, the WindowProxy access checks and the response-time
framing policy enforce the script boundary. CDP addresses a child by frame id and
execution context; it doesn't advertise a second iframe target or support Chromium's
`--site-per-process`. A target facade alone wouldn't provide crash isolation, and
would deliver contexts and network events twice without separate session routing.
When a frame changes documents, keep its browsing context, destroy the old execution
contexts and retire its descendants. Removing its owner ends the context.

**Session history** belongs to the top-level browsing context, not a JS heap or a
DevTools session. `win_journal.blood` keeps a first entry per context and up to 49
additional joint steps. JS, CDP and WebDriver traverse the same cursor. Entry data
is a structured clone, never a JS pointer into a retired heap. The optional page
cache parks the actual page tree separately. A restored document rejoins the live
journal rather than rolling the entire history back to when it was frozen.

**Automation: one live group per process, sequential reuse.** The front may give a worker another independent page only after the previous group is gone. Pages of one browser context may land on different workers, but a worker serves one context only and ends with it: a page that has taken its process over must not see another profile, however clean the process says it is. The front owns intentionally shared context state. Never fork the front with its tokens, client descriptors and other contexts' data.

- A pooled worker prepares one offline desktop HTML Window before reading the first open. It is not a spare live realm. Bootstrap code alone constructs the image; no page can update it. Copy the heap arenas and property tables, WebAssembly prototype/dispatch records, wrapper bindings and UA rules into independently owned storage. Leave clocks, host handles, heap identity, random state, history, tools and scripts to the actual page. Workers, XML, touch and insecure HTTP use ordinary binding installation instead. Isolated worlds are protocol metadata until code needs the realm.
- Between tasks the controller can write a reply to the front through a private, send-only service. The engine gets no such capability. As soon as a script sends anything (e.g. a dialog), that worker assignment switches permanently to the writer queue so no subsequent reply overtakes the script. The same FIFO carries the clean acknowledgement.
- Last-window close detaches the transport from its old target. The front sends a private retirement ticket and accepts nothing but the matching clean acknowledgement on that stream. No new assignment can reach an old page. Concurrent groups still have separate processes. A queued target holds its open frame and commands in the front, not the worker.
- Between tasks the main thread, which runs the page, waits on one poller for the client's commands and for the network (`Line` and `take_turn` in `pkg/app`). The I/O thread rings a `net.Bell` when it has sent something, which costs a system call only while the main thread waits. The engine still can't poll: `Page.pump_ready` says until when nothing is due, and the controller waits. As soon as a script sends something, the client's answer may be needed while that script still stands, so the reader thread takes over the wire for the rest of the assignment, starting with whatever command had only begun to arrive.
- The front process queues what it sends while it handles a batch of events and writes once to each client and each page before it sleeps. A page answers a row of `*.enable` commands in one write. Neither changes the order within a stream.
- Whoever reads the wire stops at the ticket. The main thread must reach it between turns, drop every Cdp and close the linear Page (all heaps, documents, worlds, bindings, workers, timers, storage, ports, blobs, fonts and other host state). The network thread must have destroyed its Io including sockets, cookies, DNS, HTTP cache and poller. Reader and I/O completion, empty handoff channels, descriptor baseline and memory limits are checked before the writer can acknowledge behind all prior output. A new job gets fresh channels, entropy, time, configuration and page state. Keep threads, not page objects.
- This saves exec, faults and thread startup, but the allocator may keep freed memory resident and the OS address space is no longer new per page. This is ownership isolation, not secure erasure or protection against a compromised native process. Use `--process-per-page` for fresh process isolation. Tool-policy workers are not pooled. See [CDP](CDP.md#page-process-lifetime) for bounds and failure handling.

**Experimental prepared launch (Linux, `BLOOD_BROWSER_PAGE_FORK=1`).** Only for a local shared browser or a standalone driver configured with `--max-sessions=1`. Private-client services, multi-session drivers and authenticated listeners do not fork; their workers remain direct children. Forked workers are single-use, and `--process-per-page` disables the launcher too. The extra process costs resident memory and its children inherit a common address layout, so this is not the default.

- The front starts a separate executable with the same filtered environment as a page. Before any thread starts it builds a pristine JS runtime, window and HTML document bindings against an offline handle, and parses the built-in stylesheet. It never runs a script. It verifies a single thread before forking. No warm spare has to be refilled on every new page.
- A private socket pair carries only start and stop tickets, not page data. Each page gets a separate Linux abstract Unix stream. Both sides check the kernel peer PID; only the front can request a fork. The launcher accepts in ticket order, forks and closes its copy of the page socket **without reading it**. The child replaces the control descriptor and closes the listener before reading configuration. On platforms without this support, or while the launcher is unavailable or backed up, the front starts a fresh executable instead.
- The child starts its own I/O threads, gets fresh entropy, clock and state, and uses the prepared heap at most once, on a matching HTML window. Preloads, isolated worlds and client-specific setup are still local. A close ticket names a target generation, never a PID supplied by a client. Only the launcher kills and reaps its children. Each child re-arms parent-death handling after fork; if the launcher dies its pages crash, and subsequent pages use fresh exec.

**Workers** run in the process of the page that made them, as hidden documents with a heap of their own that take turns with it on the page thread. Clients see each as a target under the page's session (shared ones under the browser's). While a client is connected a worker doesn't start until the front process has asked every session that wants to hold it.

## Packages

Arrows point at what a package may use. Lower ones never know about higher ones.

| Package | Job | Uses |
|---|---|---|
| `base` | Ids, geometry, colour, atoms (interned names) | |
| `dom` | Node arena, tree surgery, attributes, mutation log | `base` |
| `html5` | Encodings, tokenizer, tree builder, serializer | `dom` |
| `css` | Tokenizer, parser, selectors, media, cascade, computed values | `dom` |
| `raster` | Paths, fills, strokes, gradients, images, clips, layers, blending | `base` |
| `fonts` | sfnt, CFF, WOFF, WOFF2, matching, shaping, bidi, line breaks, outlines | `raster` |
| `layout` | Boxes, lines and their geometry | `css`, `dom`, `fonts` |
| `paint` | Stacking, backgrounds, borders, text, images, inline SVG | `layout`, `raster`, `image` |
| `net` | Messages, the page handle, public suffixes and address policy | `base` |
| `netio` | The I/O thread | `net`, `base`, `http`, `tls`, `tls12`, `brotli` |
| `engine` | `js` (the language) and `web` (platform APIs, event loop, pages) | all of the above except `netio` |
| `extract` | Markdown, text, links, metadata, structured extraction | `dom`, `css`, `layout` |
| `app` | CLI, service, workers, DevTools protocol | all |

The interface files are written first and compile already. Read them before writing code against a package:
`pkg/base/base.blood`, `pkg/dom/dom.blood`, `pkg/html5/api.blood`, `pkg/css/computed.blood`, `pkg/raster/types.blood`, `pkg/fonts/types.blood`, `pkg/layout/tree.blood`, `pkg/paint/images.blood`, `pkg/net/protocol.blood`, `pkg/engine/js/ast.blood`, `pkg/engine/js/value.blood`, `pkg/engine/web/host.blood`.

### Entry points each package provides

```blood
// html5
html5.Parser.new(options: html5.Options) -> html5.Parser
Parser.feed(mut p, mut doc: dom.Document, bytes: [u8])       // network bytes, decoded here
Parser.write(mut p, mut doc, text: str)                      // document.write, at the insertion point
Parser.finish(mut p)                                         // no more input
Parser.run(mut p, mut doc) -> html5.Step                     // until input or a script is needed
html5.parse(bytes: [u8], options: html5.Options) -> dom.Document
html5.parse_fragment(mut doc, context: base.NodeId, text: str) -> base.NodeId    // a Fragment node
html5.serialize(doc, n: base.NodeId, outer: bool) -> str
html5.decode(bytes: [u8], label: str) -> str                 // any WHATWG encoding

// css
css.parse_sheet(text: str, base_url: str) -> css.Sheet
css.Engine.new(media: css.Media) -> css.Engine               // holds the UA sheet and author sheets
Engine.set_sheets(mut e, move sheets: Vec<css.Sheet>)
Engine.style_all(mut e, mut doc: dom.Document) -> css.Styles // whole document
Engine.restyle(mut e, mut doc, mut styles)                   // only what changed since styles.version
css.parse_selector(text: str) -> css.SelectorList fails { css.BadSelector }
css.query(doc, root, list, first: bool) -> Vec<base.NodeId>
css.matches(doc, n, list) -> bool
css.computed_text(styles, n, pseudo, property: str) -> str   // getComputedStyle

// raster: device pixels, premultiplied; the canvas keeps a transform and clip stack
raster.Canvas.new(w: u32, h: u32) -> raster.Canvas           // transparent
Canvas.save(mut c)  Canvas.restore(mut c)                    // transform and clip
Canvas.concat(mut c, m: base.Affine)
Canvas.clip_rect(mut c, r: base.Rect)  Canvas.clip_path(mut c, p: raster.Path, rule: raster.FillRule)
Canvas.fill_rect(mut c, r: base.Rect, color: base.Color)     // the fast path
Canvas.fill(mut c, p: raster.Path, rule, s: raster.Source, blend: raster.Blend)
Canvas.stroke(mut c, p: raster.Path, st: raster.Stroke, s: raster.Source, blend)
Canvas.image(mut c, img: raster.Bitmap, src: base.Rect, dst: base.Rect, q: raster.Sampling, alpha: f32, blend)
Canvas.shadow(mut c, shape: raster.Path, sigma: f32, color: base.Color)     // blurred shape
Canvas.push_layer(mut c, alpha: f32, blend, filters: Vec<raster.Filter>)  Canvas.pop_layer(mut c)
raster.mask(p: raster.Path, m: base.Affine) -> raster.Mask   // 8-bit coverage with an origin: glyph caches
Canvas.draw_mask(mut c, m: raster.Mask, x: i32, y: i32, color: base.Color)
Canvas.finish(move c) -> raster.Bitmap

// fonts
fonts.FontDb.new() -> fonts.FontDb
FontDb.add_file(mut db, path: str, move bytes: Vec<u8>)      // system font, from the I/O thread
FontDb.index_file(mut db, path, size, mtime, bytes: [u8])    // names and coverage only; bytes not kept
FontDb.missing(mut db) -> Vec<str>                           // files a chosen face needs: add_file them, lay out again
FontDb.declare_web(mut db, move rule: fonts.WebFace) -> fonts.WebId    // @font-face, before its file is here
FontDb.wanted_web(mut db) -> Vec<fonts.WebId>                // rules whose file text asked for
FontDb.load_web(mut db, id, move bytes) -> bool   FontDb.fail_web(mut db, id)   FontDb.local_web(mut db, id, name) -> bool
FontDb.select(mut db, q: fonts.Query, ch: u32) -> fonts.FaceId     // with fallback for `ch`; ' ' gives the primary font
FontDb.metrics(mut db, f: fonts.FaceId, size: f32) -> fonts.Metrics
FontDb.shape(mut db, text: str, f: fonts.FaceId, o: fonts.ShapeOptions) -> fonts.Run
FontDb.outline(mut db, f: fonts.FaceId, glyph: u32) -> raster.Path  // 1.0 is one em (scale by the font size), y up
fonts.bidi_levels(text: str, base_rtl: Option<bool>) -> Vec<u8>
fonts.line_breaks(text: str) -> Vec<u8>                      // UAX 14, per byte: 0 no, 1 may, 2 must

// layout, paint
layout.run(doc, styles, mut db: fonts.FontDb, replaced: Map<u32, layout.Replaced>, o: layout.Options) -> layout.Tree
paint.render(tree, doc, styles, mut db, images: paint.Images, o: paint.Options) -> raster.Bitmap

// net
net.run(config, cmds, events, boot)                          // the I/O thread's body
net.with_io<R>(config: net.Config, body: (move net.Handle) -> R) -> R     // starts and joins it

// extract
extract.markdown(doc, styles: Option<view css.Styles>, o: extract.Options) -> str
extract.text / links / metadata / select(doc, spec)
```

```blood
// engine, as the CLI and the service see it
web.Page.open(move io: net.Handle, o: web.PageOptions) -> web.Page          // linear
Page.goto(mut p, url: str) -> web.Loaded fails { web.LoadError }
Page.wait(mut p, w: web.Wait, timeout_ms: u64) fails { web.LoadError }
Page.evaluate(mut p, source: str) -> str fails { web.ScriptError }           // JSON
Page.screenshot(mut p, o: web.ShotOptions) -> raster.Bitmap fails { web.LoadError }
Page.html(mut p) -> str
Page.click(mut p, selector: str)  Page.type_text(mut p, selector, text)  Page.press(mut p, key)
Page.close(move p)
```

A package may offer more. Changing one of these signatures needs every caller fixed in the same commit.

## Loading a page

1. The page asks for the document. Bytes are fed to `html5.Parser` as they come; the encoding is sniffed as the standard says.
2. A preload scan of the fed bytes requests stylesheets, scripts and images early.
3. `Step.Script` stops the parser. A blocking script waits for its bytes and for earlier stylesheets, runs, and may `document.write`. `defer`, `async` and modules follow the standard.
4. `DOMContentLoaded`, then images, fonts and frames, then `load`.
5. The event loop runs tasks, microtasks, timers and animation frames until the wait condition holds: `load`, `domcontentloaded`, network idle, a selector, a function, or a delay.
6. The output is made: styles, layout and paint only for screenshots or when hidden elements matter.

`web` caches styles and layout with the document version they were computed for. A script that reads geometry gets a fresh layout only when something changed.

**User agent.** The default is `Mozilla/5.0 (…) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36 blood-browser/0.1`. The compatibility part is there because sites choose their scripts by it: with an unknown browser they serve bundles for browsers of ten years ago, or a notice to upgrade. Our own name stays in it, and the client hints name only us. We don't imitate Chrome beyond that (no `window.chrome`, for example). `--user-agent` changes it.

## JavaScript engine (`pkg/engine/js`)

- **Values** are 64-bit: a double, or a 16-bit tag with a 32-bit payload (int32, object, string, symbol, BigInt, special).
- **Parsing** gives the flat tree in `js/ast.blood`, with every name already resolved to a binding. Functions are compiled to bytecode when first called.
- **Bytecode** is for a register machine, 32-bit instructions with wide forms. JavaScript-to-JavaScript calls push a frame on the same value stack; they don't recurse in the interpreter. Functions that only compute a number from properties and arguments have a compact copy beside their code that needs no frame (`formula.blood`); it gives up before anything can be observed, and then the function itself runs. Generators and async functions copy their registers out when they pause.
- **Objects** have a shape (hidden class) and slots. Property sites have inline caches keyed by shape. Arrays keep dense elements in one `Vec<Value>`. Rare kinds (maps, typed arrays, proxies, dates, DOM wrappers) keep their data in side tables named by an index.
- **Strings** are Latin-1, UTF-16 or a rope, and property names are interned.
- **Natives** are reached through `NativeMod { f: fn(mut Runtime, id: u32, base: u32, argc: u32) -> bool }`: one dispatcher per module with a `match` on `id`. It puts its result in `rt.ret`, or a thrown value in `rt.exc` and answers `false`. Inside a module, natives are ordinary functions, `fn x(mut rt: js.Runtime, this: js.Value, a: js.Args) -> js.Value fails { js.Throw }`. Only scalars go through the pointer: the borrow checker refuses structs there.
- **Garbage collection** is mark and sweep over the arenas. It runs between tasks and at interpreter safepoints, but only while no native that holds bare values is on the stack: `rt.no_gc` counts those. A native that calls back into scripts and wants collections to go on keeps its values on the runtime's stack.
- **Limits**: a deadline checked on loop back-edges and calls, a heap limit, and a native recursion limit. Each ends the script with an error no script can catch.

## Web platform (`pkg/engine/web`)

- `web.Host` is the page state, reachable as `rt.host`. `Host.doc` is the current document and `Host.view` everything else about it: phase, viewport, stylesheets, styles, layout, scroll. A page with frames has several documents; `Host.enter(i)` swaps one in, and 0 is the page itself. Requests, images, fonts and decoded pictures belong to the `Host` and are shared.
- A binding changes the tree through `dom_mutate.blood`: `pre_insert` (checks, then inserts), `insert_node`, `remove_node`, `replace_all`, `set_text_content`, `put_attr`, `change_attribute`, `set_data`. They keep ranges, mutation observers, slots, custom elements, form owners and the loader right. The bare `dom.Document` methods only move links: use them for nodes no script has seen yet. Styles and layout notice `doc.version` by themselves; lists that depend only on where nodes are compare `doc.shape`.
- **Documents made by scripts** (`DOMParser`, `createHTMLDocument`, `new Document`) live in the page's arena under their own document node, with their address and type in `dom.Document.more`. `Node.owner` is `ownerDocument`, so moving a node between documents only changes that. `dom.PAGE` is the page's own document node. The HTML parser and the CSS matcher build and look under `Document.root`, which is lent to another document while they work.
- **Attributes are plain data.** An `Attr` node is made when a script asks for one, and kept in `DomState.attr_nodes` while the attribute is there.
- **Ids** are found through a list of the elements with each id, threaded through the nodes: inserting and removing cost nothing extra, and `getElementById` checks which of the few holders are in the tree.
- A binding calls `h.ensure_style()` before reading `h.view.styles`, and `h.ensure_layout()` before reading `h.view.tree` (`h.box_of(n)`, `h.content_box(n)`). Both are free when nothing changed. They never run scripts.
- `h.fetch(request, api, token)` starts a request for a binding. Its events come back in `h.bound` with the same `api` and `token`, and the event loop hands them on.
- **Fonts**: the I/O thread lists font files; names, weights and coverage come from an index in its cache (`fonts.idx`), rebuilt when a file's size or time changes. Layout says which files it lacked (`FontDb.missing`), the page reads them and lays out again. A web font is requested once text asks for it.
- **Lazy images** load when they're within 1250 px of the viewport, or all of them for a picture of the whole page.
- **`<meta http-equiv=refresh>`** is followed by `wait(.Load)` when its delay is a second or less, at most 10 times.
- **A page that isn't done when time runs out** is still rendered, with a note. A document that never came, or a selector that never matched, is a failure.
- **CSSOM, geometry, observers and animations** keep their state in `Host.cssom` (`css_state.blood`), one for all documents of the page. Handles in it are slots of the realm of the document stored beside them, so whoever reads them compares the document first, and must run with that realm's heap entered. Between tasks `Page.host` has no slots and no listeners at all, so what looks there takes the runtime, not the `Host`.
- **Sheets for scripts** (`css_sheets.blood`): a tree of rules is made from a sheet's text when a script first looks. Changing it marks the affected top-level rule and the sheet dirty. Text is rebuilt on demand. `element.style` and `rule.style` edit `css.Decls`, one entry per longhand; `css_typed.blood` puts Typed OM's objects over the same text.
- **A changed sheet** doesn't start styles again. `set_sheets` compares the author's sheets with those before by edition and tree. Sheets that are still there, in the same order, keep their place in the rule index: `extend_index` (`pkg/css/engine.blood`) gives their rules new sheet and layer numbers, drops the rules of sheets that went, and reads only new ones. Everything is indexed again for another order of sheets or layers, other media, quirks mode, `@property`, `@counter-style` and `@view-transition`, and when too many rules went. The dependency filters (`reads`, `watches`, `places`, `escapes`) only grow meanwhile. Whoever adds a field to the index or to `RuleKey` that holds a sheet's or layer's number has to renumber it in `renumber_refs`; `restyle_fuzz_tests.blood` compares the index after random changes of sheets with one made from nothing.
- **What a change restyles** is a `Plan` (`pkg/css/invalidate.blood`). Names that selectors look at for the sake of others are looked up around the change, not in the whole page. A change in a shadow tree stays inside the outermost host, and children of a host are matched again only when a slot came or went, unless a rule sees further across the edge (`looks_across`), asks containers, or the focus moved to another slot.
- **A frame** (`run_frame` in `observe_frame.blood`) goes in the order of the HTML standard: autofocus, `resize`, `scroll`, media queries, animations and their events, `requestAnimationFrame` callbacks, styles, sizes of inner frames, fonts, then `ResizeObserver` and `IntersectionObserver`. One is only asked for when something waits for it (`frame_due`, `motion_due`): at the end of a task, and when a script of another document leaves this one. A quiet page has none. Ticks come 60 times a second, or 120 while the window draws a WebGL canvas of the page, and each has room for one frame of a document. As in Chrome, a parsed page that had none since the last tick gets its frame at once, with the time stamp of that tick (`frame_slot`). While something holds back `load`, a task of 50 ms or more is followed by a turn for the network, as long as that task and at most 100 ms, before the next frame (`loads_first`). Else a page that needs longer for a frame than there is between two would put a whole frame before each answer.
- **WebGL** is drawn by the CPU (`pkg/webgl`), and in the macOS window by its GPU. While a window with a compositor shows the page, `webgl/record.blood` only logs what is drawn on a canvas. `paint.plan_layers` makes the canvas a layer of its own, and `app/gl_cast.blood` sends the log to the window as state, geometry, textures and shader code: what hasn't changed isn't sent again, and nothing of the page is painted. The page process never calls Metal and never sends Metal source. It sends the code its own CPU would run (`webgl/ir.blood`); the window checks every register, jump and lookup of it and writes the source itself with `webgl/msl.blood`. The page runs the same translation first, so that it knows what the window will refuse. The window (`compositor/gl.blood`) checks every draw against the buffers and textures it has before Metal sees it, writes index lists for fans, line loops, byte indices and flat varyings, and draws with four samples a pixel. The CPU draws the same log when a script reads pixels or the canvas can't be a layer. What the GPU path doesn't do (transform feedback, queries during draws, sample coverage, vertex strides that aren't a multiple of four) gives that canvas back to the CPU for good.
- **Blend modes and masks around a canvas** are the window's work. A group with a canvas in it keeps its `mask-image` apart (`find_masks` in `pkg/paint/layers.blood`): the painter draws the mask alone, black with as much alpha as shows, and it goes to the window as tiles like any other slice. They come last in the group with `Blend.DestIn`, which keeps what is below them as far as they cover it. The group is isolated, or the mask would cut the page too, and clipped to the tiles that are there, so what scrolls in before its mask stays hidden. `mix-blend-mode` and opacity then apply to the masked group. The painter still does all of it, and the CPU the canvas, for hue, saturation, color and luminosity, for `clip-path`, for SVG `<mask>` elements, and for a mask together with a filter or a backdrop filter. Masked groups without a canvas stay one picture.
- **WebGL framebuffers** with one colour go to the GPU too. Their clears, draws and `blitFramebuffer` copies are steps of the canvas's own log, each with what it draws on. The window puts steps with the same target into one pass, and all passes of a frame into one command buffer, so a blur reads what the last one drew without the CPU. It checks each target before Metal sees it: that it exists and is complete, that size, format and samples of colour and depth agree, that no draw reads what it draws on, and that a depth in tile memory is cleared first and never read. Canvas steps are forgotten with the next frame. Framebuffer steps stay until what they drew is covered or deleted (`Context.sweep`), so the CPU can always make a picture that a script reads. A clear covers it, and so does a screen-wide triangle or square, whose corners the page works out itself (`Context.covers`). The CPU draws the log first when a script reads or changes such a picture. One that is needed that way twice is drawn by the CPU from then on, and so is one that piles up draws of more than eight frames. Several colours at once, colours of integers, volumes, blending into 32-bit floats and `generateMipmap` on a target are always the CPU's, and the result is uploaded. None of this helps a canvas that can't be a layer: the CPU draws the whole log each time the page is painted.
- **WebGL without a window** is drawn by the CPU, framebuffers too. A page lends its context to a task (`webgl/pool.blood`) that shades large triangles in strips of 16 rows, and points in lots of 1024 vertices and then such strips. The pixels are those of a draw on one core. With `--gpu`, a page command on macOS has it drawn by the process that started the page process (`app/gpu_shot.blood`): before a screenshot or a PDF, the page sends its logs there in the window's own messages, and gets the pixels back. That process keeps nothing of one page for the next.
- **PDFs** show in the macOS window only. It starts the browser with `--pdf-viewer`, and then a navigation of the whole page that is answered with `application/pdf` ends in an empty document with the PDF's address (`app/cdp_pdf.blood`), so history, reload and sleeping tabs need nothing special. The page process keeps the bytes and never parses them; its sandbox is the same as for any page. The window fetches them with `IO.read` for the tab on show (`shell/pdf_page.blood`), and `pkg/pdf` has PDFKit draw tiles on a queue of its own: those in sight and half a viewport around. They are put together in the slot of the page's picture. A tab in the background keeps its place in the PDF and no pixels. PDFKit runs in the window's process, which has no sandbox. `navigator.pdfViewerEnabled` and the entries of `navigator.plugins` come from the same switch (`PageOptions.pdf_viewer`): without a window a PDF is a download and they say so. PDFs in frames are downloads everywhere.
- **Observer scheduling:** record the version and scroll counter after measuring layout and before calling scripts. Otherwise restoring scroll positions during layout dirties the next frame. Visibility tracking pays for paint-order probes, ordinary intersection tracking does not. A delayed change requests a frame at its deadline.
- **Scrolling:** `geom_smooth.blood` groups nested destinations into one promise in the originating heap. DevTools and `PageOptions.observe_wait` enable intermediate frames; static jobs apply destinations directly. Scroll progress timelines use the last layout and scroll events, never an independent periodic clock.
- **Reading geometry** lays out only when the document, its sheets or its fonts changed. `doc.changes` lists what scripts did since styles were made, so most changes restyle a few elements and not the page. Scroll offsets are kept by node and put back after layout. `elementFromPoint` walks the painted order with the inverse of each box's transform (`geom_hit.blood`).
- **Animations** (`anim_model.blood`: timing; `anim_css.blood`: CSS transitions and animations; `anim_api.blood`: objects) give the style engine samples per element, which it adds after the cascade. `ShotOptions.motion` says how a picture shows them: as they are, at their end, or at their start (`--animations run|finish|freeze`).
- **A picture of the whole page** treats all of it as visible for `IntersectionObserver` (`load_lazy`).
- A DOM wrapper is an object of the host class that holds a `NodeId`. A table from node to wrapper keeps identity. The wrappers of a tree live while the tree is the document's, or a script can reach any of them, or something of the page holds one of its nodes (`dom_weak.blood`); the collector drops the others. A platform object that holds a `NodeId` needs a line in `pinned` there.
- **Worlds**: a frame's heap can have several realms over the same page state: the page's own, and isolated ones for DevTools and BiDi sandboxes. Each has its own prototypes, constructors, `window` and wrappers. `rt.realm` says which runs, and `sync_world` puts its bindings in place. Values that go from one world to another through page state are translated on the way (`dom_world.blood`). State that belongs to the page and not to a script goes in the `Host` or a slot, never on a wrapper.
- **Custom element registries**: the page world owns constructors and pending promises, indexed by registry and name. The DOM knows only registry numbers, not script objects. An explicit null association is different from the default registry. Parse fragments with the context's registry, keep the association when an element moves, and initialize a null subtree without crossing nested shadow roots.
- **Documents are never renumbered.** Frames and popups that navigate get a new document number; what a document held is given back some navigations later (`sweep_documents`). `View.gone` marks those: nothing may enter them.
- Each API area is one native module in its own file with its own dispatcher and its own `install` function, so areas can be written in parallel.

## Service (`pkg/app`)

- `serve` listens on `127.0.0.1` unless told otherwise. Any other address needs a token, and then private networks are blocked unless allowed.
- Each request goes to a worker process over a pipe. The service enforces the time limit by killing, watches memory, replaces workers after a number of pages, and queues above the concurrency limit.
- `GET /health`, `GET /metrics`, `POST /v1/screenshot`, `/v1/markdown`, `/v1/html`, `/v1/text`, `/v1/links`, `/v1/metadata`, `/v1/extract`, `/v1/evaluate`, `/v1/pdf`, and a DevTools endpoint.

## The window

`pkg/shell` is the macOS app. It holds no engine code, and opens no port except for the UDP sockets of a call. It starts `blood-browser` as a child process and speaks the DevTools protocol to it over a pair of pipes.

```
window (pkg/shell)            tabs, sidebar, DevTools, Metal
  │ DevTools over pipes
blood-browser                 one browser context for each Profile
  ├─ page processes           sandboxed, no network
  └─ network process          one for each Profile
```

- **Drawing.** A page process sends layers, not finished pictures. `compositor` keeps the layer tree and draws it with Metal, so scrolling and animation don't wait for the page. It also turns the checked WebGL shaders of a page into Metal's language, outside the page process.
- **Tabs.** `workspace` decides which tab shows, which keep a page process and which sleep. The shell carries that out.
- **Profiles.** Each has a SQLite file for cookies, `localStorage`, history, permissions and site icons. Cookie values are sealed with AES-256-GCM, with a key from the macOS Keychain.
- **Media, sound and PDFs.** `media`, `audio` and `pdf` hand decoding, sound output and PDF drawing to macOS. They run in the window's process, because page processes can't reach those services.
- **Calls.** Page processes have no sockets, camera or microphone, so an `RTCPeerConnection` in a page only holds state. It sends its wishes over the pipes (`pkg/webrtc/WIRE.md`), and `webrtc` in the window's process does the work: ICE, DTLS and SRTP with libdatachannel, H.264 with VideoToolbox, Opus with AudioToolbox. The library is a separate file that is loaded at the first call. The window treats every message as a stranger's, asks the person before a device opens, and shows a mark while one is on. A call goes on in the background and ends with its page: devices, sockets and codecs are closed in the same turn. When another Profile comes on show, the devices of the one before go off. A page hears random `.local` names in place of this Mac's addresses until it has been given a device.
- **Who may have the camera.** The address in the bar is the page process's word. So the network process tells the browser process which documents each page process really got (`HostSay.Document`), and the browser process puts the origin on everything a page says about calls, with a secret that only it and the window know (`app/front_calls.blood`). Only the last document that the page process got counts: with an older one another site could have the process by now. Without that stamp the window hears nothing, and without the same origin in both places there are no devices and no prompt. When the stamp changes, open questions and requests are refused, and with another origin the devices close. What you allowed before opens a device without asking only for a page process that never had a document of another origin. Otherwise you are asked again.
- **Site icons.** When a page has loaded, the window reads which icons its document names and asks the page's own process for the best one with `Page.bloodscapeIcon`. That request goes through the Profile's network process like a picture of the page, with its Shields, and with cookies only for the page's own origin. The window takes at most 256 KiB and 262,144 pixels, makes a PNG of at most 64×64 of it, and keeps that by origin in the Profile's `profile.sqlite`, 512 of them at most. Clearing a site's data clears its icon. A mark without a colour on nothing is shown in white or black, as the words around it are. `pkg/shell/favicon.blood` has all of it, `pkg/app/cdp_icon.blood` the request.
- **Command Bar.** `pkg/shell/palette.blood`. Cmd+T opens what is picked in a new tab, a click on the location bar opens it in the tab on show. Cmd+L still types in the bar itself. Its list is made when it opens and when something is typed. It has a timer only for the 240 ms its height changes and the 2 s a site's light fades, and none with less motion.
- **Site Search.** `pkg/shell/search_engines.blood` has nine sites, which the person may change, kept in `search_engines.json` beside the Profiles. A shortcut and Tab limit the Command Bar to one site. An address needs `http` or `https` and a `%s` after its host, both when it is saved and when the file is read, and the words are percent-encoded. Settings > Search is `pkg/shell/search_pane.blood`: it edits a site where it stands in the list and saves with `Scene.save_site` and `Scene.delete_site`. A file from a newer version is never written over, so the pane only shows the sites then.
- **Where links open.** `pkg/shell/routing.blood` has the rules: those about the destination come first, then those about the app a link comes from, then a default. They lead to a Space of a Profile, as a tab, a Peek or a Drop, and are kept in `routing.json` beside the Profiles, without those for private Profiles. macOS names the app that sent a link. In a page the window asks what is under the pointer before the page hears of a click, but only for Shift+click or when a rule or default could matter, so a routed link is never requested by the wrong Profile.
- **Peek.** `pkg/shell/over.blood` shows a page on a card over the window, with its two buttons beside it. It is a third pane beside the two of Split View, with a compositor of its own and a page process in the Profile it will open in. The workspace doesn't know of it, so nothing of it is saved. Closing it ends both, and "Open in tab" hands the living page to a new tab.
- **Drop.** `pkg/shell/drop_window.blood` gives such a page a window of its own (`WindowId.Drop`), up to eight at once. They wait in `Browser.drops`. When something is due in one, it changes places with the Peek for a moment, and everything else is as with that. Each window has texture slots of its own, so all use the same numbers. `Shown.turn_drops` places a new one on the screen with the pointer before it is declared, and `chrome_mac.m` gives it the main window's glass and corners. It has the colour of its Space or Profile. "Open in" moves the living page to any Space of its Profile. In another Profile the address is opened anew, as a page can't leave the cookies it was made with. Without the main window there is no app, so closing that ends the Drops too.
- **Glass.** In a real window of macOS everything around the page is one surface: a hole in the window's background with a thin tint over it, and `pkg/ui` puts an `NSVisualEffectView` behind all of it, whose material `pkg/shell/chrome_mac.m` picks. Only the page's card is solid. The probe and other systems draw the window's gradient there.
- **Sidebar.** `pkg/shell/sidebar.blood` draws it: Favorites, the line with Profiles and Spaces, the Space's Pins, Folders and tabs, and Downloads and Settings at the foot. `pkg/shell/spaces.blood` has that line. How many Spaces there are in all says what it is: nothing for one, icons up to six, and from seven on the name of the one on show with a list to search. Nothing in the sidebar runs at rest. Names of icons and the recent downloads (`pkg/shell/downloads.blood`) wait for one point in time each, and the step from one Profile to another has a timer for half a second. Settings > Spaces & Profiles is `pkg/shell/spaces_pane.blood`. It reads the Spaces of Profiles that were never on show, and nothing else of them.
- **Whose colour the window has.** A Space has its Profile's window colour and tint opacity until it gets its own, and a Profile without one has what `window.json` says. Both are kept in the table `tints` of the Profile's `profile.sqlite`, as text that only the shell reads (`Tint`). `Scene.wear_tint` puts the right one in `Look` whenever another Space shows. Blur, grain and layout are the window's. From one Profile to another `Turnover` blends the two colours in the 64×64 picture of a gradient, which is freed after it.
- **Window colour.** What the person chose in Settings > Appearance is the `Look` in `pkg/shell/settings.blood`, kept in `window.json` beside the Profiles. Files of older versions are read. The colour, or a gradient of up to four, lies over the glass as thin as "Tint opacity" says, and grain over that (`pkg/shell/paint.blood`). Both are small pictures on the GPU, 64×64 and 128×128, uploaded only when they change. The words around the page are dark or light by how light that colour comes out. "Roundness" moves the radius of every surface from its least to its most: `Edge.range`.
- **Resizing.** `chrome_mac.m` holds the window's own buttons with constraints, and from then on macOS holds every view in the window that way. A view held at both its left and its right edge then keeps the window at least as wide as its margins. `pkg/ui`'s opaque backing beside the glass begins at the window's right edge, so it is held only there. While an edge is dragged macOS would stay in a loop of its own, and the page would keep its old size until the button is up. So `chrome_mac.m` ends that loop at once and sizes the window itself, once in each turn of the window. The page is told one size at a time. Until its next picture comes the last one stays as it is, and the rest of the pane has the page's own background.
- **Memory of the window.** The app starts with `MallocLargeCache=0`, as the page processes do: `LSEnvironment` in the `Info.plist` that `scripts/bundle_macos.sh` writes. Without it macOS keeps the freed pixels of pages. The bare program doesn't have it.
- **Command line tool.** "Install Command Line Tool" in the Command Palette links the app's `blood-browser` into Homebrew's folder, `/usr/local/bin` or `~/.local/bin` (`pkg/shell/cli_install.blood`). It replaces only a link to another `blood-browser`, and needs no administrator.
- **Updates.** `pkg/shell/updater.blood`. "Check for Updates" in the Command Bar, and the window's start when the last look is 24 hours old (`update_state.json` beside the Profiles), read `https://bloodscape.org/appcast.xml`. `BLOODSCAPE_NO_AUTO_UPDATE=1` stops the second, and a window with a data directory of its own never does it. The work is in a helper, the same program with `__update`, which the window hears through a socket, so there is no timer. It downloads with `curl` from four hosts over HTTPS and looks at each redirect first. The archive needs our Ed25519 signature before it is unpacked, and the app in it Apple's signature for our team and the version that was offered. It waits beside the installed app until the window has said "go" and ended, then the two are renamed, the old one comes back if that fails, and the app opens again. `scripts/make_appcast.py` signs a release. Its public key belongs in `UPDATE_ED25519_PUBKEY_HEX`, and while that is zeros there are no updates.
- **Page-load line.** `pkg/shell/progress.blood` draws it over the top of each pane. It has a timer only while a page loads and for the 220 ms of its fade, and none with less motion.
- **Blur behind overlays.** While Settings, the palette, a sheet, the recent downloads, the list of Spaces, a toast, DevTools or a Peek is open, `compositor.Backdrop` borrows the page's newest frame and draws one blurred picture of the window, with the radius from "Background blur". Each overlay lies on its part of it (`pkg/shell/glass.blood`). It is drawn again only when something behind it changes, and freed with the last overlay. PDFs and Reader Mode aren't compositor layers, so over those `pkg/ui` blurs, with one fixed width.
- **Reader Mode.** One script that only reads the page gives the article as JSON, and `pkg/shell/reader.blood` checks and draws it. The script marks links with control characters, which it takes out of the page's own text, and links lead to `http` and `https` only. `pkg/ui` can't say where a word of a text is, so `reader_flow.blood` breaks paragraphs with links into lines itself, once for each width and look. Pictures come one at a time through `Page.bloodscapeIcon`, like site icons, so from the tab's own process and Profile (`reader_pictures.blood`): 256 KiB and 4 million pixels each at most, 48 MiB for all, freed with the article. "Listen" (`reader_voice.blood`, `reader_speech_mac.m`) uses `AVSpeechSynthesizer` in the window's process. It says through a pipe when a paragraph is over, so there is no timer, and it is silent in the same turn in which its article doesn't show any more.
- **Icons.** `icons` has them as SVG paths, the same on every system. The shell strokes them on the GPU at the window's scale, so no picture of them is kept.
- **DevTools.** The drawer uses the same pipes as the rest of the window, and subscribes to nothing while it's closed.

| Package | Job |
|---|---|
| `shell` | The window, its input, tabs, DevTools and Reader Mode |
| `icons` | The window's icons as paths |
| `compositor` | The layer tree and its Metal drawing |
| `workspace` | Profiles, Spaces, tabs and what is saved of them |
| `media`, `audio`, `pdf` | Video, sound and PDF pages, through macOS |
| `webrtc` | Calls: connections, data channels, camera, microphone and their codecs |
| `webauthn` | Passkeys, with keys in the macOS Keychain |
| `sandbox` | The Seatbelt profile around page and network processes |

`shell.probe` runs the same window code without showing it. The benchmarks and screenshots use it.

## Tests

- Unit tests sit beside the code in `*_tests.blood` and run with `blood test`.
- `tests/` holds conformance runners and their expectations: test262, html5lib-tests, web-platform-tests, page comparisons with Chrome, network behaviour, fuzzing and soak. Suites split into shards with `--shard i/n`. External suites are pinned by commit and fetched, not copied in.
- Results go to `docs/CONFORMANCE.md` as measured.
