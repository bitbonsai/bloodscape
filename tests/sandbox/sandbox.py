"""What a page process on macOS can still do after it has locked itself, tried from inside one.

    python3 tests/sandbox/sandbox.py out/blood-browser [NAME ...]

The attacks are C calls in the test-only `pkg/sandbox/probe` binary (`out/sandbox-probe` alongside
`out/blood-browser`, or `$SANDBOX_PROBE`). They run behind the real `sandbox.lock` profile, and once
more in `--control` mode without the lock, where every attack must succeed: otherwise it would prove
nothing. The shipping `blood-browser` binary does not include hostile probes or an unlocked control.

Every file it reads, writes or tries to is one it made itself, in a new folder under out/ (which is in
the home folder) that it leaves behind. Programs started are `/usr/bin/true`; services are only looked up.
"""
import ctypes
import errno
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
            "listen on a port": "listen:",
            "replace the sandbox with an open one": f"unlock:{d}/secret",
        }

    allowed = {"read a system font": "read:/System/Library/Fonts/Helvetica.ttc", "read the hosts file": "read:/etc/hosts",
               "reach another port of this machine": f"tcp:{open_port}"}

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
    check("locked probe: files unchanged", files == dict.fromkeys(("secret", "overwrite", "rename", "delete"), SECRET), files)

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
                got = attack([], [blocked, allowed], port)
                if got[blocked] != errno.EPERM or got[allowed] != 0:
                    failures.append(got)
                if got[allowed] == 0:
                    other.accept()[0].close()
    check(f"{len(tried)} control ports denied with EPERM, another port reachable each time",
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
        pids = b.children()
        check(f"all {len(pids)} running page processes are locked, seen from outside", pids and all(map(sandboxed, pids)), pids)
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


@section
def pool_reuse():
    """Going through /dev/fd must still work behind the lock, while scripted or injected processes are not reused when files are enabled."""
    with Browser() as b:
        c = Client(b.port)
        seen = []
        for _ in range(6):
            target, s = c.page()
            c.send("Page.getFrameTree", s)
            seen.append(tuple(sorted(b.children())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every = {p for t in seen for p in t}
        check("untouched blank page processes are used again", len(every) <= 3, seen)

        seen_scripted = []
        for _ in range(5):
            target, s = c.page()
            c.value(s, "1")
            seen_scripted.append(tuple(sorted(b.children())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every_scripted = {p for t in seen_scripted for p in t}
        check("scripted blank page processes are not reused when files are enabled", len(every_scripted) >= 4, seen_scripted)

        seen_content = []
        for _ in range(5):
            target, s = c.page()
            c.send("Page.setDocumentContent", s, frameId=target, html="<p>x")
            seen_content.append(tuple(sorted(b.children())))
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
            seen_nofile.append(tuple(sorted(b.children())))
            c.send("Target.closeTarget", targetId=target)
            time.sleep(0.15)
        every_nofile = {p for t in seen_nofile for p in t}
        check("scripted blank page processes are reused when files are disabled", len(every_nofile) <= 3, seen_nofile)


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
