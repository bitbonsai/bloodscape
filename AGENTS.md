# Bloodscape

macOS browser with its own engine, written in Blood. Fork of Blood Browser (Context.dev). `blood-browser` = engine, CLI, agent server. `pkg/shell` = window. Start with `docs/ARCHITECTURE.md`.

`landing/site.html` = landing page. Hero = welcome screen of onboarding v4 (`landing/site-hero.js`), not older `landing/gel.html` / `landing/HERO.md`.

## Gotchas

### Benchmarks

- Summed RSS vs Chrome misleads: counts shared memory once per process, made gap look 7x. Use `/usr/bin/footprint`.
- Chrome memory needs 30 s settle: 362 MiB at 15 s, 216 at 30 s, one page headless. Earlier readings flatter us.
- Window vs headless Chrome not like for like: window has Metal surfaces. Compare headless with headless, window with window.
- `blood build` in another worktree doubles timings for both browsers. `bench/mac.py` waits for 80% idle CPU.
- `ps` lists Chrome's exited updater as zombie, `footprint` can't read it. Skip stat `Z`.
- Idle CPU vs Chrome unstable: 0.1% one round, 2.3% next. Don't publish.
- Page loads vs Chrome 159 mixed: new tab, ours ahead on 5 of 8 sites; fresh browser, Chrome ahead on 6 of 8. Show all sites, don't claim faster browsing.
- One tab, both windows on screen: 168 vs Chrome 297 MiB (`bench/mac.py --only shown`). 147 = probe, window never shown. 221 and 218 = headless Chrome. Don't mix them. Chrome still grabs focus for a moment despite `open -g`.
- `tests/boxes` against Chrome started by Playwright: 97.84%. Plain Chrome over CDP: 99.69%. Say which.

### Product claims

- Only cookie values encrypted at rest. `localStorage`, history plain in `profile.sqlite`. Don't write "encrypted profiles".
- Agents get separate `blood-browser` process, not Profile in window.
- Touch ID passkeys: unit tests only, never tried on real site.

### UI Lab

- New files under `.rex/mockups/` can be ignored. Verify with `jj --no-pager status`; use `jj --no-pager file track --include-ignored <file>` for intended additions.
- DevTools copies sample CSS from `#labStyles`. Index 0 points to `switch.css` and strips page typography. Verify before/after opening DevTools.

### Landing and docs

- `python3 -m http.server` has no byte ranges: hero audio seek restarts at 0. Test sound with range-capable server.
- Hero film: measure `#orb` relative to `#frame`, not viewport. Scrolling mid-film moves camera target otherwise.
- `#film-tools` must keep its row while buttons sit in corner. Taking it out of flow makes browser jump when film ends.
- Sound on by default still silent: browsers reject `play()` until click or key. Button says "Click for sound", first click joins at film time.
- WebGL canvases have no `preserveDrawingBuffer`: copy in same task as draw (`view.ink`, `view.badge`), later copy is blank.
- Iframe can't blur what lies outside it. Wallpaper sits on `.desk`, blur on iframe element. `color-scheme:dark` on page makes iframe opaque white.
- `landing/demo/` = copies from UI Lab (`.rex/mockups/` on `ui-lab`, last `980e6a85`): `index.html` = `button-levels.html`, `devtools-edit-mockup.html` (takes glass and dividers from it, so copy both), favicons, two pictures. Don't edit, recopy. Only `favicons/bloodscape.png` is ours. DevTools section opens it with `show('devtools')`. `site-window.js` adds Bloodscape tab through its globals: `spaces`, `samples`, `logos`, `hosts`, `renderPage`, `switchSpace`. After recopy check both.
- `focus()` and `scrollIntoView()` inside same-origin iframe move whole landing page. DevTools copy does both on load. `inspect()` in `site.js` keeps frame `inert` and stubs scroll until loaded.
- Feature cards = same UI Lab window in `iframe.lab`, state set in `scenes` and `looks` of `site.js`. They are pictures: `focus()` and `scrollIntoView()` stubbed inside, else palette input drags page to Features on load.
- Film plays on every visit. Inline script in `site.html` decides: reload below half a screen restores scroll, `#section` waits in `window.goal` until film ends.
- bloodscape.org = repo `bitbonsai/bloodscape.org` (`~/bit/bloodscape.org`): `bun run sync <landing/>`, commit, `bun ship`. Its Caddy entry must not send `X-Frame-Options: DENY`, page frames itself.
- Check landing in five setups: desktop, phone, reduced motion, no WebGL (`--disable-3d-apis`), scroll during film. Without WebGL hero covered whole page, reduced motion showed empty tab, nobody saw it.
- `bloodscape` is on PATH only after "Install Command Line Tool" in Command Bar. Commands for visitors say so, or use `/Applications/Bloodscape.app/Contents/MacOS/blood-browser`.
- Download buttons link to zip of one version (`releases/download/v0.1.0/…`): file name has version in it, so `releases/latest/download/…` breaks with next release. Change both on each release.
- Next landing recopy: include `context-menu.js`, `lab-visuals.js` and `switch.css`. UI Lab now highlights JavaScript. Retire `colour()` in `site.js` after verifying both demos. Page inside hero's DevTools is copy of hero, ids included.
- `docs/SUPPORT.md` "Works" and "Not yet" lists parsed by `apps/web/lib/repo.ts`: each item `- **Name.** One sentence.` on one line.
