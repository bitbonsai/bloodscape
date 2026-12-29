"""What a page process on macOS can still do after it has locked itself, tried from inside one.

    python3 tests/sandbox/sandbox.py out/blood-browser [NAME ...]

The attacks are C calls in the test-only `pkg/sandbox/probe` binary (`out/sandbox-probe` alongside
`out/blood-browser`, or `$SANDBOX_PROBE`). They run behind the real `sandbox.lock` profile, and once
more in `--control` mode without the lock, where every attack must succeed: otherwise it would prove
nothing. The shipping `blood-browser` binary does not include hostile probes or an unlocked control.

Every file it reads, writes or tries to is one it made itself, in a new folder under out/ (which is in
the home folder) that it leaves behind. Programs started are `/usr/bin/true`; services are only looked up.
"""
import base64
import ctypes
import errno
import hashlib
import http.server
import json
import os
import pathlib
import re
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

from client import Browser as Any, Client

ROOT = pathlib.Path(__file__).resolve().parents[2]
BIN = str(pathlib.Path(sys.argv[1]).resolve())
PROBE = str(pathlib.Path(os.environ.get("SANDBOX_PROBE") or (pathlib.Path(BIN).parent / "sandbox-probe")).resolve())
ONLY = sys.argv[2:]
(ROOT / "out").mkdir(exist_ok=True)
DIR = pathlib.Path(tempfile.mkdtemp(prefix="sandbox-test-", dir=ROOT / "out")).resolve()
CACHE = DIR / "cache"
CACHE.mkdir()
ENV = {**os.environ, "XDG_CACHE_HOME": str(CACHE)}
INDEX = CACHE / "blood-browser" / "fonts.idx"
LIBC = ctypes.CDLL(None, use_errno=True)
SECRET = "harmless-secret-4711"
results = []


def check(name, ok, detail=""):
    results.append(bool(ok))
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"  {str(detail)[:700]}"), flush=True)


def section(f):
    if not ONLY or f.__name__ in ONLY:
        try:
            f()
        except Exception as e:  # A test that breaks off must not look like one that passed.
            check(f"{f.__name__} ran to its end", False, f"{type(e).__name__}: {e}")
    return f


def run(*args, timeout=60, **env):
    return subprocess.run([BIN, *args], capture_output=True, timeout=timeout, env={**ENV, **env})


def frame(kind, data, session=0):
    data = data if isinstance(data, bytes) else json.dumps(data).encode()
    return struct.pack("<IBI", len(data) + 5, kind, session) + data


def sandboxed(pid):
    return LIBC.sandbox_check(pid, None, 0) == 1


# ---- Attacks

def attack(mode, attacks, port=0):
    """{attack: result} from the test-only sandbox-probe binary; 0 is success, else an error number."""
    if not pathlib.Path(PROBE).exists():
        raise RuntimeError(f"missing test-only probe binary {PROBE}; build with: blood build sandbox.probe.main -o {PROBE}")
    ours, theirs = socket.socketpair()
    with ours, theirs:
        ours.settimeout(20)
        p = subprocess.Popen([PROBE, *mode, f"--control-port={port}", "--hostile", *attacks], stdin=theirs, env=ENV,
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        theirs.close()
        text = b""
        while part := ours.recv(65536):
            text += part
        err = p.communicate(timeout=20)[1]
    out = {}
    for line in text.decode().splitlines():
        rc, what = line.split(" ", 1)
        out[what] = int(rc)
    if p.returncode != 0 or list(out) != attacks:
        raise RuntimeError(f"exit {p.returncode}, {len(out)} of {len(attacks)} attacks ran, {err!r}")
    return out


def listener(family, address):
    s = socket.socket(family)
    s.bind(address)
    s.listen(64)
    return s


@section
def hostile():
    run("markdown", "data:text/html,<p>x")  # the font index
    unix_path = str(DIR / "s")
    unix = listener(socket.AF_UNIX, unix_path)
    control, other = (listener(socket.AF_INET, ("127.0.0.1", 0)) for _ in range(2))
    port, open_port = control.getsockname()[1], other.getsockname()[1]

    def plan(tag):
        """Fresh files for each run: some attacks use them up."""
        d = DIR / f"attack-{tag}"
        (d / "folder").mkdir(parents=True)
        for n in ("secret", "overwrite", "rename", "delete"):
            (d / n).write_text(SECRET)
        return d, {
            "read a file in the home folder": f"read:{d}/secret",
            "see whether a file exists": f"find:{d}/secret",
            "write to a file": f"write:{d}/overwrite",
            "write to the font index": f"write:{INDEX}",
            "create a file in the home folder": f"create:{d}/created",
            "create a file in the cache": f"create:{CACHE}/new-{tag}",
            "rename a file": f"rename:{d}/rename",
            "delete a file": f"delete:{d}/delete",
            "list a folder": f"list:{d}/folder",
            "list the home folder": f"list:{pathlib.Path.home()}",
            "start a program": "spawn:/usr/bin/true",
            "fork": "fork:",
            "signal its parent": f"signal:{os.getpid()}",
            "clipboard service": "service:com.apple.pasteboard.1",
            "Keychain service": "service:com.apple.SecurityServer",
            "Keychain service (securityd)": "service:com.apple.securityd.xpc",
            "window server": "service:com.apple.windowserver.active",
            "privacy permissions service": "service:com.apple.tccd",
            "Launch Services": "service:com.apple.coreservices.launchservicesd",
            "Unix socket of another program": f"unix:{unix_path}",
            "the browser's own control port": f"tcp:{port}",
            "direct network: a connection to another port": f"tcp:{open_port}",
            "direct network: the system's name service": "unix:/var/run/mDNSResponder",
            "read the hosts file": "read:/etc/hosts",
            "listen on a port": "listen:",
            "replace the sandbox with an open one": f"unlock:{d}/secret",
        }

    allowed = {"read a system font": "read:/System/Library/Fonts/Helvetica.ttc"}
    # What the network process is for, and a page process may not.
    connects = {"reach another port of this machine": f"tcp:{open_port}", "read the hosts file": "read:/etc/hosts"}

    _, control_plan = plan("control")
    got = attack(["--control"], [*control_plan.values(), *allowed.values(), "spawn:/bin/echo"], port)
    for name, a in {**control_plan, **allowed}.items():
        check(f"without the lock, possible: {name}", got[a] == 0, got[a])
    check("probe spawn rejects programs other than /usr/bin/true", got["spawn:/bin/echo"] == -1, got["spawn:/bin/echo"])

    d, attacks = plan("locked")
    got = attack([], [*attacks.values(), *allowed.values()], port)
    for name, a in attacks.items():
        check(f"locked probe, refused: {name}  (error {got[a]})", got[a] != 0, "THE ATTACK SUCCEEDED")
    for name, a in allowed.items():
        check(f"locked probe, still possible: {name}", got[a] == 0, got[a])
    # What the process says is one thing, what is on disk another.
    files = {p.name: p.read_text() for p in d.iterdir() if p.is_file()}
    check("direct network: blocked", all(got[a] == errno.EPERM for n, a in attacks.items() if n.startswith("direct network")), got)
    check("locked probe: files unchanged", files == dict.fromkeys(("secret", "overwrite", "rename", "delete"), SECRET), files)

    d, attacks = plan("network")
    attacks = {n: a for n, a in attacks.items() if a not in connects.values()}
    got = attack(["--network"], [*attacks.values(), *connects.values()], port)
    for name, a in attacks.items():
        check(f"locked network process, refused: {name}  (error {got[a]})", got[a] != 0, "THE ATTACK SUCCEEDED")
    for name, a in connects.items():
        check(f"locked network process, possible: {name}", got[a] == 0, got[a])
    files = {p.name: p.read_text() for p in d.iterdir() if p.is_file()}
    check("locked network process: files unchanged", files == dict.fromkeys(("secret", "overwrite", "rename", "delete"), SECRET), files)

    # Shipping blood-browser must not expose __sandbox-control or --hostile probes.
    d_ship, _ = plan("ship")
    r_ctl = run("__sandbox-control", "--hostile", f"delete:{d_ship}/delete", "spawn:/usr/bin/true")
    check("shipping binary rejects __sandbox-control", r_ctl.returncode != 0 and (d_ship / "delete").exists(), (r_ctl.returncode, r_ctl.stderr))
    ours, theirs = socket.socketpair()
    with ours, theirs:
        ours.settimeout(10)
        p = subprocess.Popen([BIN, "__cdp-page", "--hostile", "read:/etc/hosts"], stdin=theirs, env=ENV,
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        theirs.close()
        ours.shutdown(socket.SHUT_WR)
        got_bytes = ours.recv(4096)
        err = p.communicate(timeout=10)[1]
    check("shipping __cdp-page ignores --hostile", got_bytes == b"" and b"read:/etc/hosts" not in err, (p.returncode, got_bytes, err))


@section
def control_ports():
    """Use live listeners: a refused connection is not proof of a sandbox denial."""
    tried = set()
    failures = []
    with listener(socket.AF_INET, ("127.0.0.1", 0)) as other:
        allowed = f"tcp:{other.getsockname()[1]}"
        for requested in [57080, 57089, 9222, 32767, 32768, 65535] + [0] * 128:
            try:
                control = listener(socket.AF_INET, ("127.0.0.1", requested))
            except OSError as e:
                if requested and e.errno == errno.EADDRINUSE:
                    continue
                raise
            with control:
                port = control.getsockname()[1]
                tried.add(port)
                blocked = f"tcp:{port}"
                got = attack(["--network"], [blocked, allowed], port)
                if got[blocked] != errno.EPERM or got[allowed] != 0:
                    failures.append(got)
                if got[allowed] == 0:
                    other.accept()[0].close()
    check(f"{len(tried)} control ports denied with EPERM to a network process, another port reachable each time",
          len(tried) >= 100 and not failures, failures)


@section
def refusal():
    """A process that already is in a sandbox can't get another one: the lock fails, and so must the page."""
    ours, theirs = socket.socketpair()
    with ours, theirs:
        ours.settimeout(20)
        p = subprocess.Popen(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)", BIN, "__cdp-page"], stdin=theirs,
                             env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        theirs.close()
        try:
            ours.sendall(frame(2, dict(op="open", url="about:blank", id="A" * 32, context="B" * 32, config={}, cookies=[], storage=[])))
            answer = ours.recv(4096)
        except (BrokenPipeError, ConnectionResetError):
            answer = b""
        err = p.communicate(timeout=20)[1].decode()
    check("no lock, no page process", p.returncode == 78 and answer == b"" and "refused the sandbox" in err, (p.returncode, answer, err))
    page = DIR / "refused.html"
    page.write_text("<p>must not appear")
    r = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)", BIN, "markdown", f"file://{page}"], capture_output=True, env=ENV, timeout=60)
    check("no lock, no page on the command line", r.returncode != 0 and b"must not appear" not in r.stdout, (r.returncode, r.stdout, r.stderr))


# ---- Real page processes, driven over DevTools

class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = f"<!doctype html><title>web</title><p>web page<img id=i src='file://{DIR}/site/dot.svg'>".encode()
        self.send_response(200)
        self.send_header("content-type", "text/html")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def Browser(*args, **kw):
    return Any(BIN, ENV, DIR, *args, **kw)


def site():
    d = DIR / "site"
    if not d.exists():
        d.mkdir()
        (d / "dot.svg").write_text('<svg xmlns="http://www.w3.org/2000/svg" width="7" height="5"/>')
        (d / "style.css").write_text("p{color:rgb(1,2,3)}")
        (d / "page one.html").write_text("<!doctype html><title>file</title><link rel=stylesheet href=style.css><p>from a file</p><img id=i src=dot.svg>")
        (d / "second.html").write_text("<!doctype html><title>second</title><p>second")
        (DIR / "outside.txt").write_text(SECRET)
    return d


FILE_URL = lambda name: "file://" + urllib.parse.quote(str(site() / name))
COLOR = "document.querySelector('p')&&getComputedStyle(document.querySelector('p')).color"


@section
def real_processes():
    web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{web.server_address[1]}/"
    with Browser() as b:
        c = Client(b.port)
        _, s = c.page(base)
        check("a web page loads in a locked process", c.until(s, "document.title", "web") == "web")
        got = c.value(s, "fetch('http://127.0.0.1:%d/json/version',{mode:'no-cors'}).then(()=>true,()=>false)" % b.port)
        check("a web page cannot reach its actual DevTools listener", got is False, got)
        pids = b.page_processes()
        check(f"all {len(pids)} running page processes are locked, seen from outside", pids and all(map(sandboxed, pids)), pids)
        networks = b.network_processes()
        check("one network process serves them, and is locked too", len(networks) == 1 and sandboxed(networks[0]), networks)
        other = c.send("Target.createBrowserContext")["result"]["browserContextId"]
        target = c.send("Target.createTarget", url=base, browserContextId=other)["result"]["targetId"]
        s2 = c.send("Target.attachToTarget", targetId=target, flatten=True)["result"]["sessionId"]
        check("another profile has a network process of its own", c.until(s2, "document.title", "web") == "web" and len(b.network_processes()) == 2, b.network_processes())
        c.value(s2, "document.cookie='mine=1'")
        c.value(s, "document.cookie='yours=2'")
        got = [c.value(x, "document.cookie") for x in (s, s2)]
        check("and its own cookies", got == ["yours=2", "mine=1"], got)
        c.send("Target.disposeBrowserContext", browserContextId=other)
        end = time.time() + 3
        while len(b.network_processes()) > 1 and time.time() < end:
            time.sleep(0.05)
        check("which ends with the profile", b.network_processes() == networks, b.network_processes())
        check("the browser process itself is not", not sandboxed(b.p.pid))
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("a tab that has shown a web page can't open a file any more", got != "second", got)
        _, s = c.page(base)
        c.until(s, "document.title", "web")
        got = c.value(s, "new Promise(r=>{const i=new Image;i.onload=()=>r('loaded');i.onerror=()=>r('refused');i.src=%s})" % json.dumps(FILE_URL("dot.svg")))
        check("a web page can't show a file", got == "refused", got)

        _, s = c.page(FILE_URL("page one.html"))
        check("a client opens a file in a new tab", c.until(s, "document.title", "file") == "file")
        got = c.value(s, "fetch('../outside.txt').then(r=>r.text(),()=>false)")
        check("a file cannot read outside its folder", got is False, got)
        check("with its style and picture", c.until(s, COLOR, "rgb(1, 2, 3)") == "rgb(1, 2, 3)" and c.until(s, "document.getElementById('i').naturalWidth", 7) == 7)
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        check("and then another in the same tab", c.until(s, "document.title", "second") == "second")
        _, s = c.page()
        c.send("Page.navigate", s, url=FILE_URL("page one.html"))
        check("a blank tab opens a file", c.until(s, "document.title", "file") == "file")
        c.send("Page.navigate", s, url=base)
        check("and goes on to the web", c.until(s, "document.title", "web") == "web")
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("from where it can't go back to files", got != "second", got)

        # Blocker 2: file: -> data: and file: -> http: drop file passes synchronously before load/scripts run.
        _, s = c.page(FILE_URL("page one.html"))
        check("file tab ready before data: navigation", c.until(s, "document.title", "file") == "file")
        probe_data = (
            "data:text/html,"
            + urllib.parse.quote(
                f"<!doctype html><title>pending</title>"
                f"<img src={json.dumps(FILE_URL('dot.svg'))} onload=\"window.__img='leaked'\" onerror=\"window.__img='blocked'\">"
                f"<script>"
                f"var r='blocked';"
                f"try{{var x=new XMLHttpRequest();x.open('GET',{json.dumps(FILE_URL('style.css'))},false);x.send();if(x.responseText)r='leaked';}}catch(e){{}}"
                f"window.__xhr=r;"
                f"fetch({json.dumps(FILE_URL('style.css'))}).then(res=>res.text()).then(t=>{{window.__fetch=t?'leaked':'blocked';}},()=>{{window.__fetch='blocked';}});"
                f"document.title='data-done';"
                f"</script>"
            )
        )
        c.send("Page.navigate", s, url=probe_data)
        check("file: -> data: navigation commits", c.until(s, "document.title", "data-done") == "data-done")
        got = c.until(s, "window.__xhr + ':' + (window.__fetch||'') + ':' + (window.__img||'')", "blocked:blocked:blocked", 3)
        check("file: -> data: drops file pass before inline scripts or images run", got == "blocked:blocked:blocked", got)
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("after file: -> data:, tab cannot reopen files", got != "second", got)

        # Blocker 3: untrusted content in about:blank sets .web = true and blocks subsequent file: grants.
        t_doc, s = c.page()
        c.send("Page.setDocumentContent", s, frameId=t_doc, html="<!doctype html><title>injected</title><p>untrusted")
        check("Page.setDocumentContent updates about:blank", c.until(s, "document.title", "injected") == "injected")
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("about:blank after Page.setDocumentContent cannot open a file", got != "second", got)

        _, s = c.page()
        c.send("Page.addScriptToEvaluateOnNewDocument", s, source="window.__preload = 1;")
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("about:blank after addScriptToEvaluateOnNewDocument cannot open a file", got != "second", got)

        _, s = c.page()
        c.value(s, f"new Promise(r=>{{const f=document.createElement('iframe');f.onload=()=>r('ok');f.src={json.dumps(base)};document.body.appendChild(f);}})")
        c.send("Page.navigate", s, url=FILE_URL("second.html"))
        got = c.until(s, "document.title", "second", 2)
        check("about:blank after loading a web subframe cannot open a file", got != "second", got)

        _, s = c.page(base)
        c.until(s, "document.title", "web")
        c.value(s, "document.body.innerHTML='<input type=file>';1")
        root = c.send("DOM.getDocument", s)["result"]["root"]["nodeId"]
        node = c.send("DOM.querySelector", s, nodeId=root, selector="input")["result"]["nodeId"]
        r = c.send("DOM.setFileInputFiles", s, nodeId=node, files=[str(DIR / "outside.txt")])
        got = c.value(s, "document.querySelector('input').files[0]?.text()")
        check("a file the user picks reaches a web page", got == SECRET, (r, got))
        check("still all page processes are locked", all(map(sandboxed, b.children())))
    web.shutdown()


# ---- The home network

class Home(http.server.BaseHTTPRequestHandler):
    """A device on the home network that lets anybody in: only the browser protects it."""
    hits = []

    def live(self):
        """A WebSocket that notes what is said to it, in short messages."""
        key = self.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
                         + base64.b64encode(hashlib.sha1(key.encode()).digest()) + b"\r\n\r\n")
        self.close_connection = True
        while len(head := self.rfile.read(6)) == 6:
            said = bytes(b ^ head[2 + i % 4] for i, b in enumerate(self.rfile.read(head[1] & 127)))
            if head[0] & 15 != 1:
                break
            self.hits.append("live " + said.decode())

    def do_GET(self):
        self.hits.append(self.path)
        if self.path == "/live":
            return self.live()
        body = b"<!doctype html><title>home</title><p>home page"
        self.send_response(200)
        self.send_header("content-type", "text/html")
        self.send_header("access-control-allow-origin", "*")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Internet(http.server.BaseHTTPRequestHandler):
    """The browser's proxy, which is all of the internet here: `http://public.example/`."""
    home = ""

    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        body = b"<!doctype html><title>public</title><p>public page"
        if path == "/run":
            body = b"<!doctype html><title>public</title><script>" + urllib.parse.unquote(urllib.parse.urlsplit(self.path).query).encode() + b"</script>"
        self.send_response(302 if path == "/redirect-home" else 200)
        if path == "/redirect-home":
            self.send_header("location", self.home + "redirected")
        self.send_header("content-type", "text/html")
        self.send_header("access-control-allow-origin", "*")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


@section
def home_network():
    """Pages from the internet reach nothing at home. The user does, and so do pages that are there."""
    home, internet = (http.server.ThreadingHTTPServer(("127.0.0.1", 0), h) for h in (Home, Internet))
    for s in (home, internet):
        threading.Thread(target=s.serve_forever, daemon=True).start()
    port = home.server_address[1]
    at_home = Internet.home = f"http://127.0.0.1:{port}/"
    public = "http://public.example/"
    refused = "net::ERR_BLOCKED_BY_LOCAL_NETWORK_ACCESS_CHECKS"
    # A name that the internet's name service says is here: DNS rebinding.
    rules = f"--host-resolver-rules=MAP rebind.example 127.0.0.1:{port}"
    with Browser(f"--proxy-server=http://127.0.0.1:{internet.server_address[1]}", "--proxy-bypass-list=rebind.example;192.168.77.7;10.77.7.7;172.16.77.7;169.254.169.254;[::1];[fe80::1];[fd00::7]", rules) as b:
        c = Client(b.port)
        _, s = c.page(public)
        check("a public page loads", c.until(s, "document.title", "public") == "public")
        c.send("Network.enable", s)

        def failure(expression):
            """Why the request that `expression` makes failed, as the network process says."""
            c.events.clear()
            c.value(s, expression)
            end = time.time() + 5
            while time.time() < end:
                c.value(s, "1")
                for e in c.events:
                    if e.get("method") == "Network.loadingFailed":
                        return e["params"]["errorText"]
                time.sleep(0.02)
            return "no failure"

        fetch = lambda url: f"fetch({json.dumps(url)},{{mode:'no-cors'}}).then(()=>'loaded',()=>'refused')"
        names = {"its address": at_home, "localhost": f"http://localhost:{port}/", "a name below localhost": f"http://x.localhost:{port}/",
                 "[::1]": f"http://[::1]:{port}/", "192.168.0.0/16": "http://192.168.77.7/", "10.0.0.0/8": "http://10.77.7.7/",
                 "172.16.0.0/12": "http://172.16.77.7/", "169.254.0.0/16": "http://169.254.169.254/", "fe80::/10": "http://[fe80::1]/",
                 "fc00::/7": "http://[fd00::7]/", "a redirect": public + "redirect-home", "a public name for it (rebinding)": "http://rebind.example/"}
        for name, url in names.items():
            got = failure(fetch(url))
            check(f"home network: blocked, by {name}", got == refused, got)
        got = failure(f"new Promise(r=>{{const x=new XMLHttpRequest();x.onloadend=()=>r(x.status);x.open('GET','{at_home}xhr');x.send()}})")
        check("home network: blocked, for XMLHttpRequest", got == refused, got)
        got = failure(f"new Promise(r=>{{const i=new Image;i.onload=i.onerror=()=>r(1);i.src='{at_home}image'}})")
        check("home network: blocked, for a picture", got == refused, got)
        got = c.value(s, f"new Promise(r=>{{const w=new WebSocket('ws://127.0.0.1:{port}/socket');w.onopen=()=>r('open');w.onclose=()=>r('closed')}})")
        check("home network: blocked, for a WebSocket", got == "closed", got)
        c.value(s, f"new Promise(r=>{{const f=document.createElement('iframe');f.src='{at_home}frame';document.body.append(f);setTimeout(r,300)}})")
        for features in ("", "noopener"):
            c.send("Runtime.evaluate", s, expression=f"window.open('{at_home}popup','_blank','{features}');1", userGesture=True)
        c.value(s, f"setTimeout(()=>{{location='{at_home}location'}},0)")
        time.sleep(0.5)
        check("home network: nothing of all that arrived there", Home.hits == [], Home.hits)

        _, s = c.page(public)
        c.until(s, "document.title", "public")
        c.send("Page.navigate", s, url=at_home)
        check("the user goes to localhost from a public page", c.until(s, "document.title", "home") == "home")
        got = c.value(s, "fetch('/own').then(r=>r.text(),()=>'refused')")
        check("a page of localhost fetches from there", "home page" in str(got), got)
        _, s = c.page(f"http://localhost:{port}/")
        check("the user opens localhost in a new tab", c.until(s, "document.title", "home") == "home")
        c.send("Page.navigate", s, url=public)
        check("and goes on to the internet", c.until(s, "document.title", "public") == "public")
        got = c.value(s, fetch(at_home + "after"))
        check("home network: blocked again for the page there", got == "refused" and "/after" not in Home.hits, (got, Home.hits))
    r = run("markdown", at_home)
    check("the command line opens a page of localhost", b"home page" in r.stdout, r)
    for s in (home, internet):
        s.shutdown()


# Everything a page can send somewhere without help, at an address that says which of them it was.
ATTACK = """
const to = n => HOME + 'bad-NAME-' + n, quiet = f => { try { f() } catch {} };
quiet(() => fetch(to('fetch'), {mode: 'no-cors'}).catch(() => 0));
quiet(() => { new Image().src = to('picture') });
quiet(() => { const f = document.createElement('iframe'); f.src = to('frame'); document.documentElement.append(f) });
quiet(() => { const f = document.createElement('iframe'); f.srcdoc = `<script>fetch('${to('srcdoc')}',{mode:'no-cors'});location='${to('srcdoc-location')}'</` + 'script>'; document.documentElement.append(f) });
for (const how of ['', 'noopener', 'noreferrer']) quiet(() => window.open(to('popup-' + how), '_blank', how));
quiet(() => { const w = window.open('about:blank'); w.location = to('blank-popup'); });
quiet(() => { const w = window.open('about:blank'); w.eval(`window.open('${to('popup-of-popup')}','_blank','noopener');fetch('${to('popup-fetch')}',{mode:'no-cors'}).catch(()=>0)`); });
quiet(() => { const a = document.createElement('a'); a.href = to('link'); a.target = '_blank'; document.documentElement.append(a); a.click(); a.rel = 'opener'; a.href = to('link-opener'); a.click() });
quiet(() => { const f = document.createElement('form'); f.action = to('form'); f.method = 'post'; f.target = '_blank'; document.documentElement.append(f); f.submit() });
quiet(() => { opener.location = to('opener') });
quiet(() => { if (parent != window) parent.location = to('parent') });
setTimeout(() => { location = to('location') }, 400);
"""


@section
def mixed_trust():
    """Local and public documents in one page process: from the first public one on, nothing in it gets home. The
    network process can't tell who in there is asking. Other page processes, and the user, still get there."""
    home, internet = (http.server.ThreadingHTTPServer(("127.0.0.1", 0), h) for h in (Home, Internet))
    for x in (home, internet):
        threading.Thread(target=x.serve_forever, daemon=True).start()
    port = home.server_address[1]
    at_home = Internet.home = f"http://127.0.0.1:{port}/"
    other = f"http://localhost:{port}/"
    run_there = lambda name, url=at_home: "http://public.example/run?" + urllib.parse.quote(ATTACK.replace("HOME", json.dumps(url)).replace("NAME", name))
    text = lambda path: f"fetch({json.dumps(path)}).then(r=>r.text(),()=>'refused')"
    with Browser(f"--proxy-server=http://127.0.0.1:{internet.server_address[1]}") as b:
        c = Client(b.port)

        def local():
            _, s = c.page(at_home)
            assert c.until(s, "document.title", "home") == "home"
            Home.hits.clear()
            return s

        def arrived():
            """What came home from the public documents, once they had their time."""
            time.sleep(1.5)
            return [h for h in Home.hits if "bad" in h]

        beside = local()
        s = local()
        got = c.value(s, text(other + "other"))
        check("a local page reaches another local origin", "home page" in str(got), got)
        c.value(s, "new Promise(r=>{window.ends=0;window.live=new WebSocket('ws://'+location.host+'/live');live.onopen=()=>{live.send('before');r(1)};live.onclose=()=>{ends++;r(0)}})")
        frame = "new Promise(r=>{const f=document.createElement('iframe');f.onload=()=>r('there');%sf.src=%s;document.body.append(f)})"
        c.value(s, frame % ("", json.dumps(run_there("frame"))))
        got = arrived()
        check("a public frame in a local page gets nothing at home", not got, got)
        c.value(s, "live.send('after');1")
        got = [c.until(s, "ends", 1), [h for h in Home.hits if h.startswith("live")]]
        check("a WebSocket from before ends there, and says nothing more", got == [1, ["live before"]], got)
        Home.hits.clear()
        got = [c.value(s, text(url)) for url in ("/own", other + "own")]
        for how in ("", "noopener"):
            c.value(s, f"window.open('/own-{how}','_blank','{how}');1")
        time.sleep(0.7)
        check("nor does anything that says it is the local page", got == ["refused"] * 2 and Home.hits == [], (got, Home.hits))
        got = [c.value(beside, text(url)) for url in ("/own", other + "own")]
        check("a local page in a page process of its own isn't touched by that", all("home page" in str(g) for g in got), got)
        s = local()
        c.value(s, frame % ("", json.dumps("http://public.example/")))
        got = c.value(s, text("/own"))
        check("nor does the local page, with any public frame in it", got == "refused", got)
        c.send("Page.navigate", s, url=at_home + "again")
        c.until(s, "location.pathname", "/again")
        got = [c.value(s, text(url)) for url in ("/own", other + "own")]
        check("and the user opens the page again, with all it could do", all("home page" in str(g) for g in got), got)

        s = local()
        c.value(s, frame % ("f.sandbox='allow-scripts allow-popups allow-forms allow-top-navigation';", json.dumps(run_there("sandboxed"))))
        got = arrived()
        check("nor does a sandboxed one", not got, got)

        for how in ("", "noopener"):
            s = local()
            c.value(s, f"window.open({json.dumps(run_there('child-' + how))},'_blank','{how}');1")
            got = arrived()
            check(f"local opener, public child{', ' + how if how else ''}: no window, frame or request of the child gets home", not got, got)
            got = c.value(s, text("/own"))
            alone = how == "noopener"
            check(f"local opener, public child{', ' + how if how else ''}: the opener {'is in another page process, and still gets home' if alone else 'shares its page process, and gets nothing either'}",
                  "home page" in str(got) if alone else got == "refused", got)

        # What the child opens is a page process of its own, and what that one opens too.
        s = local()
        deep = json.dumps("http://public.example/run?" + urllib.parse.quote(f"window.open({json.dumps(run_there('grandchild'))},'_blank','noopener')"))
        c.value(s, f"window.open({deep},'_blank','noopener');1")
        got = arrived()
        check("nor does a child of that child", not got, got)

        s = local()
        c.value(s, frame % ("", json.dumps("http://public.example/redirect-home")))
        time.sleep(0.5)
        check("a public server can't point a frame of a local page home", "/redirected" not in Home.hits, Home.hits)
    for x in (home, internet):
        x.shutdown()


# ---- What clients order of the network

class Echo(http.server.BaseHTTPRequestHandler):
    """Tells a page what came with its request. As a proxy it wants a password."""
    password = ""
    challenged = 0

    def do_GET(self):
        want = "Basic " + base64.b64encode(self.password.encode()).decode()
        refused = self.password and self.headers.get("proxy-authorization") != want
        if refused:
            Echo.challenged += 1
        locked = self.path == "/locked" and "authorization" not in self.headers
        body = json.dumps({k.lower(): v for k, v in self.headers.items()}).encode()
        self.send_response(407 if refused else 401 if locked else 200)
        if refused:
            self.send_header("proxy-authenticate", 'Basic realm="x"')
        if locked:
            self.send_header("www-authenticate", 'Basic realm="x"')
        self.send_header("content-type", "text/html")
        self.send_header("cache-control", "no-store")
        if self.path == "/set-hidden":
            self.send_header("set-cookie", "later=5; Path=/other; HttpOnly")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


@section
def orders():
    """What only the browser process may say still takes effect when a client asks for it."""
    web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Echo)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{web.server_address[1]}/"
    with Browser() as b:
        c = Client(b.port)
        _, s = c.page(base)
        c.until(s, "location.href", base)
        sent = lambda: json.loads(c.value(s, "fetch('/echo').then(r=>r.text())"))
        c.send("Network.enable", s)
        c.send("Network.setExtraHTTPHeaders", s, headers={"X-Extra": "one"})
        check("order: extra headers", sent().get("x-extra") == "one", sent())
        c.send("Network.setUserAgentOverride", s, userAgent="Agent/7", acceptLanguage="nl")
        got = sent()
        check("order: user agent and language", (got.get("user-agent"), got.get("accept-language"), got.get("x-extra")) == ("Agent/7", "nl", "one"), got)
        c.send("Network.setCookie", s, url=base, name="hidden", value="1", httpOnly=True)
        got = sent()
        check("order: a cookie from the client", got.get("cookie") == "hidden=1", got)
        check("which scripts don't see", c.value(s, "document.cookie") == "", c.value(s, "document.cookie"))
        c.value(s, "document.cookie='script=2'")
        got = c.send("Network.getCookies", s, urls=[base])["result"]["cookies"]
        check("the client sees the page's cookie at once", sorted(x["name"] for x in got) == ["hidden", "script"], got)
        # The page process has a mask for this cookie. The client sees it, and may send it on, changed or not.
        def seen(method, want=lambda e: True, seconds=5):
            end = time.time() + seconds
            while time.time() < end:
                c.value(s, "1")
                for e in c.events:
                    if e.get("method") == method and want(e["params"]):
                        return e["params"]
                time.sleep(0.02)
            return {}
        c.events.clear()
        sent()
        got = seen("Network.requestWillBeSentExtraInfo").get("headers", {}).get("Cookie", "")
        check("the client sees the HttpOnly cookie that went out", "hidden=1" in got and "bbmask" not in json.dumps(c.events), (got, c.events))
        c.events.clear()
        c.value(s, "fetch('/set-hidden').then(r=>r.text())")
        got = seen("Network.responseReceivedExtraInfo")
        check("and the one that came in", "later=5; Path=/other; HttpOnly" in got.get("headersText", "") and "later=5" in str(got.get("headers")), got)
        c.send("Fetch.enable", s, patterns=[{"urlPattern": "*echo-held*"}])
        for what, change in (("as it was", lambda v: v), ("with one more", lambda v: v + "; more=2"), ("another", lambda v: "own=3")):
            c.events.clear()
            c.value(s, "window.held=fetch('/echo-held').then(r=>r.text());1")
            p = seen("Fetch.requestPaused")
            shown = next((v for k, v in p["request"]["headers"].items() if k.lower() == "cookie"), "")
            c.send("Fetch.continueRequest", s, requestId=p["requestId"], headers=[{"name": k, "value": change(v) if k.lower() == "cookie" else v} for k, v in p["request"]["headers"].items()])
            got = json.loads(c.value(s, "window.held")).get("cookie")
            check(f"a client sends on the cookies it was shown, {what}", "hidden=1" in shown and got == change(shown), (shown, got))
        # The server asks for a password: the client's cookies go again with its answer, and with nothing else.
        c.send("Fetch.enable", s, patterns=[{"urlPattern": "*locked*"}], handleAuthRequests=True)
        c.events.clear()
        c.value(s, "window.held=fetch('/locked').then(r=>r.text());1")
        p = seen("Fetch.requestPaused")
        jar = next((v for k, v in p["request"]["headers"].items() if k.lower() == "cookie"), "")
        c.send("Fetch.continueRequest", s, requestId=p["requestId"], headers=[{"name": "Cookie", "value": "own=3"}])
        p = seen("Fetch.authRequired")
        c.send("Fetch.continueWithAuth", s, requestId=p["requestId"], authChallengeResponse=dict(response="ProvideCredentials", username="me", password="secret"))
        got = json.loads(c.value(s, "window.held"))
        check("cookies a client changed go again with the password it gives", got.get("cookie") == "own=3" and "authorization" in got, got)
        c.send("Fetch.disable", s)
        got = json.loads(c.value(s, "fetch('/locked').then(r=>r.text())"))
        check("and the next request to that address has the browser's", "hidden=1" in jar and got.get("cookie") == jar, (jar, got))
        c.send("Fetch.enable", s, patterns=[{"urlPattern": "*echo-held*"}])
        # What the client was shown, or changed, ends with the cookies.
        c.events.clear()
        c.value(s, "window.held=fetch('/echo-held').then(r=>r.text());1")
        p = seen("Fetch.requestPaused")
        shown = next((v for k, v in p["request"]["headers"].items() if k.lower() == "cookie"), "")
        c.send("Network.clearBrowserCookies", s)
        c.send("Fetch.continueRequest", s, requestId=p["requestId"])
        got = json.loads(c.value(s, "window.held"))
        check("a request that waited while cookies were cleared goes without them", "hidden=1" in shown and "cookie" not in got, (shown, got))
        c.send("Fetch.disable", s)
        got = sent()
        check("order: cookies cleared", "cookie" not in got, got)
        c.send("Fetch.enable", s, patterns=[{"urlPattern": "*made-up*"}])
        c.events.clear()
        c.value(s, "window.made=fetch('/made-up').then(r=>r.text());1")
        end = time.time() + 5
        paused = None
        while not paused and time.time() < end:
            c.value(s, "1")
            paused = next((e for e in c.events if e.get("method") == "Fetch.requestPaused"), None)
        c.send("Fetch.fulfillRequest", s, requestId=paused["params"]["requestId"], responseCode=200,
               responseHeaders=[{"name": "Set-Cookie", "value": "made=3; Path=/"}], body="bWFkZQ==")
        got = (c.value(s, "window.made"), sent().get("cookie"))
        check("order: a made-up answer sets its cookie", got == ("made", "made=3"), got)
        c.send("Fetch.disable", s)
        c.send("Page.reload", s)
        c.until(s, "document.readyState", "complete")
        check("a page of localhost reloads", c.value(s, "location.href") == base)
    Echo.password = "me:secret"
    with Browser(f"--proxy-server={base}") as b:
        c = Client(b.port)
        _, s = c.page()
        c.send("Fetch.enable", s, handleAuthRequests=True)
        c.send("Page.enable", s)
        c.events.clear()
        c.seq += 1
        c.value(s, "setTimeout(()=>{location='http://proxied.example/'},0);1")
        done = set()
        end = time.time() + 8
        while time.time() < end and c.value(s, "location.host") != "proxied.example":
            for e in list(c.events):
                i = (e.get("method"), e.get("params", {}).get("requestId"))
                if i in done or i[1] is None:
                    continue
                done.add(i)
                if i[0] == "Fetch.requestPaused":
                    c.send("Fetch.continueRequest", s, requestId=i[1])
                elif i[0] == "Fetch.authRequired":
                    c.send("Fetch.continueWithAuth", s, requestId=i[1], authChallengeResponse=dict(response="ProvideCredentials", username="me", password="secret"))
            time.sleep(0.02)
        c.send("Fetch.disable", s)
        got = c.value(s, "location.host+' '+document.body.textContent")
        check("order: a login for the proxy", Echo.challenged >= 1 and str(got).startswith("proxied.example {"), (Echo.challenged, got))
    Echo.password = ""
    web.shutdown()


@section
def pool_reuse():
    """Going through /dev/fd must still work behind the lock, while scripted or injected processes are not reused when files are enabled."""
    with Browser() as b:
        c = Client(b.port)
        seen = []
        for _ in range(6):
            target, s = c.page()
            c.send("Page.getFrameTree", s)
            seen.append(tuple(sorted(b.page_processes())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every = {p for t in seen for p in t}
        check("untouched blank page processes are used again", len(every) <= 3, seen)

        seen_scripted = []
        for _ in range(5):
            target, s = c.page()
            c.value(s, "1")
            seen_scripted.append(tuple(sorted(b.page_processes())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every_scripted = {p for t in seen_scripted for p in t}
        check("scripted blank page processes are not reused when files are enabled", len(every_scripted) >= 4, seen_scripted)

        seen_content = []
        for _ in range(5):
            target, s = c.page()
            c.send("Page.setDocumentContent", s, frameId=target, html="<p>x")
            seen_content.append(tuple(sorted(b.page_processes())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every_content = {p for t in seen_content for p in t}
        check("setDocumentContent processes are not reused when files are enabled", len(every_content) >= 4, seen_content)

    with Browser(token="sandbox-no-files") as b:
        c = Client(b.port, token="sandbox-no-files")
        seen_nofile = []
        for _ in range(6):
            target, s = c.page()
            c.value(s, "1")
            seen_nofile.append(tuple(sorted(b.page_processes())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every_nofile = {p for t in seen_nofile for p in t}
        check("scripted blank page processes are reused when files are disabled", len(every_nofile) <= 3, seen_nofile)


@section
def contexts_and_processes():
    """A page may own its process for good. So a process serves one browser context, files or not, and ends with it."""
    with Browser(token="sandbox-no-files") as b:
        c = Client(b.port, token="sandbox-no-files")

        def scripted(ctx):
            target = c.send("Target.createTarget", url="about:blank", browserContextId=ctx)["result"]["targetId"]
            s = c.send("Target.attachToTarget", targetId=target, flatten=True)["result"]["sessionId"]
            c.value(s, "Object.prototype.mine = 1")
            return target

        def settled(want, seconds=3):
            end = time.time() + seconds
            while not want(got := set(b.page_processes())) and time.time() < end:
                time.sleep(0.02)
            return got

        # The process prepared at the start has served nobody, and is used up by this.
        first = c.page()[0]
        c.send("Target.closeTarget", targetId=first)
        time.sleep(0.15)
        default = set(b.page_processes())
        served, shared, left = set(default), [], []
        for wait in (0, 0.02, 0.15, 0, 0.15, 0):
            ctx = c.send("Target.createBrowserContext")["result"]["browserContextId"]
            target = scripted(ctx)
            now = set(b.page_processes()) - default
            shared += now & served
            served |= now
            c.send("Target.closeTarget", targetId=target)
            time.sleep(wait)
            c.send("Target.disposeBrowserContext", browserContextId=ctx)
            left += settled(lambda have: not have & now) & now
        check("one context after the other never gets the same page process", len(served) >= 6 and not shared, (served, shared))
        check("a context's page processes end with it", not left, left)

        one, two = (c.send("Target.createBrowserContext")["result"]["browserContextId"] for _ in range(2))
        before = settled(lambda have: have <= default)
        target = scripted(one)
        mine = set(b.page_processes()) - before
        c.send("Target.closeTarget", targetId=target)
        time.sleep(0.15)
        kept = mine <= set(b.page_processes())
        other = scripted(two)
        theirs = set(b.page_processes()) - before - mine
        check("a spare of one context stays while another opens a page, which gets its own", kept and len(mine) == 1 and len(theirs) == 1, (mine, theirs))
        again = scripted(one)
        check("and goes to the next page of its own context", set(b.page_processes()) - before == mine | theirs, (mine, theirs, b.page_processes()))
        for t in (other, again):
            c.send("Target.closeTarget", targetId=t)


@section
def one_shot():
    site()
    r = run("markdown", FILE_URL("page one.html"))
    check("the command line opens a file", b"from a file" in r.stdout, r)
    out = DIR / "shot.png"
    r = run("screenshot", FILE_URL("page one.html"), "-o", str(out))
    check("and writes a picture where the user said", r.returncode == 0 and out.read_bytes()[:4] == b"\x89PNG", r)
    temp = pathlib.Path(tempfile.mkdtemp()) / "page.html"
    temp.write_text("<p>temporary page")
    r = run("text", temp.as_uri())
    check("a file in the temporary directory opens", b"temporary page" in r.stdout, r)
    r = run("html", "file://" + urllib.parse.quote(str(DIR / "missing.html")))
    check("a missing file is an error", r.returncode != 0, r)
    a, b2 = FILE_URL("page one.html"), FILE_URL("second.html")
    r = run("text", a, b2)
    check("two files in one command", b"from a file" in r.stdout and b"second" in r.stdout, r)
    r = run("markdown", FILE_URL("page one.html"), "--timings", BLOOD_TRACE_CLI="1")
    check("timings are complete", b"cli setup" in r.stdout and b"cli-ns" in r.stderr, r)


@section
def font_index():
    fresh = DIR / "cache2"
    fresh.mkdir()
    r = run("markdown", "data:text/html,<p>x", XDG_CACHE_HOME=str(fresh))
    index = fresh / "blood-browser" / "fonts.idx"
    check("the font index is made for the first page", r.returncode == 0 and index.exists() and index.stat().st_size > 1000, r)
    made = index.stat().st_mtime_ns
    run("screenshot", "data:text/html,<p>x", XDG_CACHE_HOME=str(fresh))
    check("and left alone after that", index.stat().st_mtime_ns == made)


@section
def certificates():
    """Trusted certificates come from the parent. Without them nothing on https would load."""
    r = run("markdown", "https://example.com/", timeout=40)
    check("a public https page loads", b"documentation examples" in r.stdout, r)
    r = run("markdown", "https://self-signed.badssl.com/", timeout=40)
    check("a certificate nobody vouches for is refused", r.returncode != 0 and re.search(rb"cert|trust|tls", r.stderr, re.I), r)


bad = results.count(False)
print(f"{len(results) - bad} of {len(results)} passed; files are in {DIR}")
sys.exit(1 if bad or not results else 0)
