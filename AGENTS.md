# Bloodscape

macOS browser with its own engine, written in Blood. Fork of Blood Browser (Context.dev). `blood-browser` = engine, CLI, agent server. `pkg/shell` = window. Start with `docs/ARCHITECTURE.md`.

`landing/site.html` = landing page. `landing/gel.html`, `landing/gel.js` = approved hero reference, don't edit. Hero rules in `landing/HERO.md`.

## Gotchas

### Benchmarks

- Summed RSS vs Chrome misleads: counts shared memory once per process, made gap look 7x. Use `/usr/bin/footprint`.
- Chrome memory needs 30 s settle: 362 MiB at 15 s, 216 at 30 s, one page headless. Earlier readings flatter us.
- Bloodscape window vs headless Chrome not like for like: window has Metal surfaces (247 vs 218 MiB). Compare headless with headless.
- `blood build` in another worktree doubles timings for both browsers. `bench/mac.py` waits for 80% idle CPU.
- `ps` lists Chrome's exited updater as zombie, `footprint` can't read it. Skip stat `Z`.
- Idle CPU vs Chrome unstable: 0.1% one round, 2.3% next. Don't publish.
- Chrome 159 loads live pages 1.6 to 3x faster. Don't claim faster browsing.
- `tests/boxes` against Chrome started by Playwright: 97.84%. Plain Chrome over CDP: 99.69%. Say which.

### Product claims

- Only cookie values encrypted at rest. `localStorage`, history plain in `profile.sqlite`. Don't write "encrypted profiles".
- Agents get separate `blood-browser` process, not Profile in window.
- Touch ID passkeys: unit tests only, never tried on real site.

### Landing and docs

- `python3 -m http.server` has no byte ranges: hero audio seek restarts at 0. Test sound with range-capable server.
- `#hero` styles need `#hero` prefix on every rule: `#hero button` beats bare `#sound`, breaks positioning.
- Hero film: measure `#orb` relative to `#hero`, not viewport. Scrolling mid-film moves camera target otherwise.
- `docs/SUPPORT.md` "Works" and "Not yet" lists parsed by `apps/web/lib/repo.ts`: each item `- **Name.** One sentence.` on one line.
