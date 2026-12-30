// node bench/load.mjs BROWSER [--fresh] [CHROME]: how long pages of the live web take to load, against Chrome, without a window.
// Both browsers are driven over DevTools by this one client and take turns, with the cache off. A browser stays open for all
// loads, so it may use its connections again. --fresh starts a new one for each load.
// Prints the median of the runs for each page, from the navigation to the load event. Results: docs/benchmarks/bench5.md
import { spawn } from 'node:child_process'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import net from 'node:net';
const fresh = process.argv.includes('--fresh'), RUNS = 7;
const [ours, chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'] = process.argv.slice(2).filter((a) => a !== '--fresh');
if (!ours) { console.error('usage: node bench/load.mjs BROWSER [--fresh] [CHROME]'); process.exit(2); }
const SITES = ['https://mauriciowolff.com/', 'https://mauriciowolff.com/blog', 'https://example.com/', 'https://en.wikipedia.org/wiki/Web_browser',
  'https://news.ycombinator.com/', 'https://developer.mozilla.org/en-US/docs/Web/HTML', 'https://github.com/bitbonsai/bloodscape', 'https://www.bbc.com/news'];
const median = (a) => [...a].sort((x, y) => x - y)[a.length >> 1], sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const freePort = () => new Promise((r) => { const s = net.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); });

async function start(bin, args) {
  const port = await freePort(), home = fs.mkdtempSync(path.join(os.tmpdir(), 'bloodscape-load-'));
  const p = spawn(bin, args(port, home), { stdio: 'ignore', env: bin === chrome ? process.env : { ...process.env, HOME: home, TMPDIR: home } });
  for (let i = 0; i < 1000; i++) { try { await fetch(`http://127.0.0.1:${port}/json/version`); break; } catch { await sleep(10); } }
  return { port, stop: () => p.kill() };
}

async function load({ port }, url) {
  const t = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
  const ws = new WebSocket(t.webSocketDebuggerUrl); await new Promise((ok, no) => { ws.onopen = ok; ws.onerror = no; });
  let id = 0, loaded; const waiting = new Map(), done = new Promise((r) => { loaded = r; });
  let armed = false;
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id) { waiting.get(m.id)?.(m); } else if (armed && m.method === 'Page.loadEventFired') loaded(performance.now()); };
  const send = (method, params = {}) => new Promise((r) => { waiting.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
  await send('Page.enable'); await send('Network.enable'); await send('Network.setCacheDisabled', { cacheDisabled: true });
  await send('Emulation.setDeviceMetricsOverride', { width: 1200, height: 800, deviceScaleFactor: 2, mobile: false });
  await sleep(300); armed = true;
  const from = performance.now(); send('Page.navigate', { url });
  const at = await Promise.race([done, sleep(30000).then(() => NaN)]);
  const r = await send('Runtime.evaluate', { expression: 'document.title + "|" + document.body.innerText.length', returnByValue: true });
  ws.close(); await fetch(`http://127.0.0.1:${port}/json/close/${t.id}`);
  return { ms: at - from, saw: r.result?.result?.value };
}

const starts = { Bloodscape: () => start(ours, (port) => ['serve', '--cdp', '--port', String(port)]),
  Chrome: () => start(chrome, (port, home) => ['--headless=new', '--no-first-run', '--user-data-dir=' + home, '--remote-debugging-port=' + port, 'about:blank']) };
const pair = fresh ? {} : { Bloodscape: await starts.Bloodscape(), Chrome: await starts.Chrome() };
for (const url of SITES) {
  const got = { Bloodscape: [], Chrome: [] }, saw = {};
  for (let i = 0; i <= RUNS; i++) for (const who of i % 2 ? ['Chrome', 'Bloodscape'] : ['Bloodscape', 'Chrome']) {
    const b = pair[who] ?? await starts[who](); if (fresh) await sleep(1500);
    const r = await load(b, url); if (fresh) b.stop(); saw[who] = r.saw; if (i) got[who].push(Math.round(r.ms)); // the first round warms DNS
    await sleep(400);
  }
  console.log(url); for (const who in got) console.log(`  ${who.padEnd(10)} ${median(got[who])} ms  runs ${got[who].join(' ')}  saw ${saw[who]}`);
}
for (const b of Object.values(pair)) b.stop();
process.exit(0);
