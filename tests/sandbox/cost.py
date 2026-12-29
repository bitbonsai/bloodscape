"""What the sandbox costs: start time and memory of page processes in two builds, taken in turns.

    python3 tests/sandbox/cost.py BEFORE AFTER [ROUNDS]
"""
import ctypes
import json
import os
import pathlib
import statistics
import subprocess
import sys
import tempfile
import time

from client import Browser, Client

ROOT = pathlib.Path(__file__).resolve().parents[2]
BINS = {"before": sys.argv[1], "after": sys.argv[2]}
ROUNDS = int(sys.argv[3]) if len(sys.argv) > 3 else 30
DIR = pathlib.Path(tempfile.mkdtemp(prefix="sandbox-cost-", dir=ROOT / "out")).resolve()
LIBC = ctypes.CDLL(None)
PAGE = DIR / "page.html"
PAGE.write_text("<!doctype html><title>t</title><h1>Hello</h1>" + "<p>Some words <b>here</b>.</p>" * 50)
found = {}


def footprint(pid):
    """Physical footprint in MB, as Activity Monitor shows it (rusage_info_v0.ri_phys_footprint)."""
    info = (ctypes.c_uint64 * 64)()
    assert LIBC.proc_pid_rusage(pid, 0, ctypes.byref(info)) == 0
    return info[9] / 1e6


def note(what, which, value):
    found.setdefault(what, {}).setdefault(which, []).append(value)


def timed(args, env):
    t = time.perf_counter()
    r = subprocess.run(args, env=env, capture_output=True)
    ms = (time.perf_counter() - t) * 1000
    assert r.returncode == 0, r
    return ms


envs = {}
for which, exe in BINS.items():
    for i in range(5):
        cache = DIR / f"{which}-cold-{i}"
        cache.mkdir()
        envs[which] = {**os.environ, "XDG_CACHE_HOME": str(cache)}
        note("screenshot, no font index yet (ms)", which, timed([exe, "screenshot", f"file://{PAGE}"], envs[which]))
for _ in range(ROUNDS):
    for which, exe in BINS.items():
        for command in ("markdown", "screenshot"):
            note(f"{command} on the command line (ms)", which, timed([exe, command, f"file://{PAGE}"], envs[which]))
for round_ in range(3):
    for which, exe in BINS.items():
        t = time.perf_counter()
        with Browser(exe, envs[which], DIR) as b:
            note("browser ready (ms)", which, (time.perf_counter() - t) * 1000)
            c = Client(b.port)
            for i in range(ROUNDS // 2):
                t = time.perf_counter()
                target, s = c.page(f"data:text/html,<title>{i}</title><p>x")
                while c.value(s, "document.title") != str(i):
                    if time.perf_counter() - t > 10:
                        raise TimeoutError("page did not become ready")
                note("new page ready (ms)", which, (time.perf_counter() - t) * 1000)
                kids = b.children()
                if i == 0:
                    networks = b.network_processes()
                    note("memory of a page process (MB)", which, max(footprint(k) for k in kids if k not in networks))
                    if networks:
                        note("memory of a network process (MB)", which, footprint(networks[0]))
                    note("memory of the browser process (MB)", which, footprint(b.p.pid))
                c.send("Target.closeTarget", targetId=target)
for what, by in found.items():
    if len(by) < len(BINS):  # Only one of the builds has it.
        for w, values in by.items():
            print(f"{what:44} {w} only: {statistics.median(values):.1f}")
        continue
    a, b = (statistics.median(by[w]) for w in BINS)
    spread = "; ".join(f"{w} {min(by[w]):.1f}-{max(by[w]):.1f}" for w in BINS)
    print(f"{what:44} {a:8.1f} -> {b:8.1f}   ({spread}, n={len(by['before'])})")
print(f"files are in {DIR}")
