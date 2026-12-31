"""Bloodscape against Chrome on this Mac. Only `shown` puts windows on the screen. Results: docs/benchmarks/bench5.md

    python3 bench/mac.py --probe PATH --browser PATH [--chrome PATH] [--only shots,ready,headless,window,launch,tabs,scroll]
    python3 bench/mac.py --probe PATH --browser PATH --only shown [--app /Applications/Bloodscape.app]

PROBE is `blood build shell.probe.main`, BROWSER is `blood build app.main`. Memory is the physical footprint of every
process (/usr/bin/footprint). Every number printed is the median, followed by its runs. The first run of a timing
warms the profiles and isn't counted. Each run waits until the processor is at least 80% idle, except for `shown`.
"""
import argparse, functools, http.server, json, os, re, socket, statistics, subprocess, tempfile, threading, time, urllib.request

a = argparse.ArgumentParser()
a.add_argument('--probe', required=True)
a.add_argument('--browser', required=True)
a.add_argument('--chrome', default='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
a.add_argument('--app', default='/Applications/Bloodscape.app')
a.add_argument('--only', default='shots,ready,headless,window,launch,tabs,scroll')
a = a.parse_args()
probe, browser, parts = os.path.abspath(a.probe), os.path.abspath(a.browser), a.only.split(',')
tmp = tempfile.mkdtemp(prefix='bloodscape-bench-')
quiet = dict(stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
SITES = ['https://mauriciowolff.com/', 'https://mauriciowolff.com/blog', 'https://example.com/',
         'https://en.wikipedia.org/wiki/Web_browser', 'https://news.ycombinator.com/']


def fresh(): return tempfile.mkdtemp(dir=tmp)


home, profile = fresh(), fresh()
ours = dict(os.environ, HOME=home, TMPDIR=home)


def pages():
    """Two pages without scripts, served from this machine."""
    d = fresh()
    rows = ''.join(f'<tr><td>{i}<td>Item {i}<td>{i * 1.37:.2f}<td><a href="#{i}">Open</a>' for i in range(1500))
    open(d + '/small.html', 'w').write('<!doctype html><title>s</title><h1>Hello</h1><p>One paragraph.')
    open(d + '/table.html', 'w').write('<!doctype html><title>t</title><style>body{font:15px sans-serif}td{border:1px solid #ccc;'
                                       'padding:6px}tr:nth-child(even){background:#f4f4f4}</style><h1>Orders</h1><table>' + rows + '</table>')

    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *_): pass
    s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Quiet, directory=d))
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return f'http://127.0.0.1:{s.server_port}/'


def tree(root):
    t = {}
    for line in subprocess.run(['ps', '-axo', 'pid=,ppid=,stat=,time='], capture_output=True, text=True).stdout.splitlines():
        pid, parent, state, used = line.split(None, 3)
        if 'Z' not in state: t[int(pid)] = int(parent), used  # Chrome's updater ends and stays listed
    out = [root]
    for x in out: out += [k for k, v in t.items() if v[0] == x]
    return {x: t[x] for x in out if x in t}


def seconds(text): return functools.reduce(lambda n, x: n * 60 + float(x), text.replace('-', ':').split(':'), 0.0)


def settle():
    """Wait for a quiet machine: other work slows both browsers down, and not by the same amount."""
    for _ in range(120):
        top = subprocess.run(['top', '-l', '2', '-n', '0', '-s', '2'], capture_output=True, text=True).stdout
        if float(re.findall(r'([\d.]+)% idle', top)[-1]) >= 80: return
        time.sleep(3)
    raise SystemExit('This Mac stayed busy for ten minutes. Nothing more was measured.')


def look(root, tries=3):
    before, at = tree(root), time.time()
    time.sleep(10)
    now, took = tree(root), time.time() - at
    out = subprocess.run(['/usr/bin/footprint'] + [x for p in now for x in ('-p', str(p))], capture_output=True, text=True).stdout
    sizes = re.findall(r'phys_footprint: ([\d.]+) (KB|MB|GB)', out)
    if len(sizes) != len(now):  # one ended in between
        assert tries, 'footprint could not read every process'
        return look(root, tries - 1)
    return dict(processes=len(now), mib=round(sum(float(n) * {'KB': 1 / 1024, 'MB': 1, 'GB': 1024}[u] for n, u in sizes)),
                cpu=round(sum(seconds(now[p][1]) - seconds(before[p][1]) for p in now if p in before) / took * 100, 2))


def stop(p):
    p.terminate()
    try: p.wait(10)
    except subprocess.TimeoutExpired: p.kill(); p.wait()


def say(name, rows): print(name, {k: statistics.median(r[k] for r in rows) for k in rows[0]}, 'runs', rows, flush=True)


def pair(name, runs, one, skip=0):
    got = {'Bloodscape': [], 'Chrome': []}
    for i in range(runs + skip):
        for who in got:
            settle()
            r = one(who)
            if i >= skip: got[who].append(r)
    for who, rows in got.items(): say(f'{name} | {who}', rows)


def chrome(*args, data=None): return [a.chrome, '--headless=new', '--no-first-run', '--user-data-dir=' + (data or profile), *args]


def shot(url, who):
    out = f'{tmp}/{who}.png'
    if os.path.exists(out): os.truncate(out, 0)
    at = time.time()
    if who == 'Chrome': subprocess.run(chrome('--window-size=1200,800', '--hide-scrollbars', '--screenshot=' + out, url), **quiet)
    else: subprocess.run([browser, 'screenshot', url, '-o', out, '--viewport', '1200x800'], env=ours, **quiet)
    took = time.time() - at
    assert os.path.getsize(out) > 1000, who + ' saved no picture'
    return dict(ms=round(took * 1000))


def get(url, method='GET'): return json.loads(urllib.request.urlopen(urllib.request.Request(url, method=method), timeout=5).read())


def serve(who):
    with socket.socket() as s: s.bind(('127.0.0.1', 0)); port = s.getsockname()[1]
    at = time.time()
    p = subprocess.Popen(chrome(f'--remote-debugging-port={port}', 'about:blank'), **quiet) if who == 'Chrome' else \
        subprocess.Popen([browser, 'serve', '--cdp', '--port', str(port)], env=ours, **quiet)
    while time.time() - at < 15:
        try: get(f'http://127.0.0.1:{port}/json/version'); break
        except OSError: time.sleep(.002)
    return p, port, round((time.time() - at) * 1000)


def ready(who):
    p, _, ms = serve(who)
    stop(p)
    return dict(ms=ms)


def headless(count, who):
    p, port, _ = serve(who)
    try:
        for url in SITES[:count]: get(f'http://127.0.0.1:{port}/json/new?{url}', 'PUT')
        time.sleep(30)
        r = look(p.pid)
        loaded = [t for t in get(f'http://127.0.0.1:{port}/json') if t.get('title') and t['url'].startswith('https')]
        assert len(loaded) >= count, f'{who} loaded {len(loaded)} of {count} pages'
        return r
    finally: stop(p)


def window(who, steps=(), wait=30):
    d = fresh()
    p = subprocess.Popen(chrome('--window-size=1200,864', SITES[0], data=d), **quiet) if who == 'Chrome' else subprocess.Popen(
        [probe, '--browser', browser, SITES[0], d + '/x.png', *steps, 'wait', '90000'],
        env=dict(os.environ, HOME=d, TMPDIR=d, BLOODSCAPE_TABS='none', BLOODSCAPE_SIDEBAR='1'), **quiet)
    time.sleep(wait)
    r = look(p.pid)
    stop(p)
    return r


def shown(who):
    """One tab in a real window, opened behind the others and with an empty profile. macOS opens both apps, as from the Dock."""
    d, app = fresh(), a.chrome.split('/Contents/')[0] if who == 'Chrome' else os.path.realpath(a.app)
    def running(): return {int(x) for x in subprocess.run(['pgrep', '-f', '^' + re.escape(app) + '/Contents/MacOS/(Google Chrome|Bloodscape)( |$)'], capture_output=True, text=True).stdout.split()}
    before = running()
    # Chrome drops the pixels of a window that others cover. Bloodscape keeps them, so Chrome has to as well.
    subprocess.run(['open', '-g', '-n', app] + (['--args', '--no-first-run', '--no-default-browser-check', '--use-mock-keychain',
        '--disable-backgrounding-occluded-windows', '--user-data-dir=' + d, '--window-size=1200,864', SITES[0]] if who == 'Chrome' else
        ['--env', 'BLOODSCAPE_DATA_DIR=' + d, '--args', SITES[0]]), check=True)
    time.sleep(2)
    pid, = running() - before
    time.sleep(38)
    try: return look(pid)
    finally:
        os.kill(pid, 15)
        for _ in range(50):
            if pid not in running(): break
            time.sleep(.2)


def drive(url, *steps, data=None):
    """Runs the window's code and returns what it said, each line with the milliseconds since the start."""
    d = data or fresh()
    at = time.time()
    p = subprocess.Popen([probe, '--browser', browser, url, d + '/x.png', *steps], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                         text=True, env=dict(os.environ, HOME=d, TMPDIR=d, BLOODSCAPE_TABS='none', BLOODSCAPE_SIDEBAR='1'))
    said = [((time.time() - at) * 1000, line) for line in p.stderr]
    p.wait()
    return said


def launched(url):
    settle()
    return dict(ms=round(next(ms for ms, line in drive(url, data=home) if line.startswith('launch:'))))


def numbers(said, pattern): return [float(x) for _, line in said for x in re.findall(pattern, line)]


print('load', os.getloadavg(), flush=True)
if 'shots' in parts:
    base = pages()
    for name in 'small.html', 'table.html': pair('screenshot ' + name, 7, functools.partial(shot, base + name), skip=1)
if 'ready' in parts: pair('ready for DevTools', 7, ready, skip=1)
if 'headless' in parts:
    for count in 1, 5: pair(f'no window, {count} loaded', 3, functools.partial(headless, count))
if 'window' in parts:
    pair('window, 1 tab in front', 5, window)
    tabs = ['wait', '3000'] + [x for url in SITES[1:] for x in ('newtab', url, 'wait', '2500')] + ['tab', '1', 'wait', '1500']
    say('window, 5 tabs loaded | Bloodscape', [settle() or window('Bloodscape', tabs, 45) for _ in range(3)])
    say('window, 5 tabs, 4 asleep | Bloodscape', [settle() or window('Bloodscape', tabs + ['sleep', '700'], 45) for _ in range(3)])
if 'shown' in parts:
    rows = {who: [] for who in ('Bloodscape', 'Chrome')}
    for _ in range(3):
        for who in rows: rows[who].append(shown(who)); print(who, rows[who][-1], flush=True)
    for who in rows: say('window on the screen, 1 tab | ' + who, rows[who])
if 'launch' in parts:
    for name, url in ('a page on this Mac', pages() + 'small.html'), (SITES[0], SITES[0]):
        launched(url)
        say(f'launch until {name} shows | Bloodscape', [launched(url) for _ in range(7)])
if 'tabs' in parts:
    rows = []
    for _ in range(5):
        settle()
        said = drive(SITES[0], 'wait', '3000', 'newtab', SITES[1], 'wait', '3000', *['tab', '1', 'wait', '700', 'tab', '2', 'wait', '700'] * 3,
                     'tab', '1', 'wait', '700', 'sleep', '700', 'tab', '2', 'wait', '1500')
        ms = numbers(said, r'showed after ([\d.]+) ms')
        assert len(ms) == 8, ms
        rows.append(dict(home=statistics.median(ms[0:6:2]), blog=statistics.median(ms[1:6:2]), asleep=ms[7]))
    say('switch to a tab (ms) | Bloodscape', rows)
if 'scroll' in parts:
    rows = []
    for url in SITES[1], SITES[3]:
        for _ in range(3):
            settle()
            said = drive(url, 'wait', '3000', 'stream', '120', '2000', '-12')
            rows.append(dict(fps=numbers(said, r'fps=([\d.]+) scroll')[0], wheel_p50=numbers(said, r'wheel_to_upload_ms: n=\d+ p50=([\d.]+)')[0],
                             wheel_p95=numbers(said, r'wheel_to_upload_ms: .* p95=([\d.]+)')[0]))
        say('scroll ' + url + ' | Bloodscape', rows)
        rows = []
