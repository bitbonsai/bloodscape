#!/usr/bin/env python3
"""Automated full-restart integration test for persistent Profiles on disk (t025).

Runs two real browser launches (`out/probe` + `out/blood-browser`) against one local HTTP origin:
  1. Launch 1: logs Profile 1 (Personal) in as `alice` and Profile 2 (Work) in as `bob` in the
     same window, sets HTTP cookies + JS localStorage (including a >20,000-comma string to prove
     chunked base64 storage sync never hits `wire.blood` delimiter limits), switches profiles
     in-window, and exits cleanly.
  2. Inspects on-disk layout (`profiles.json`, `profiles/<id>/{spaces.json,profile.sqlite,cache}`)
     and verifies `cookies.value_enc` in SQLite contains no plaintext cookie values.
  3. Launch 2 (full restart): verifies inactive Profile 1 is NOT loaded (`loaded=false`,
     `db_open=false`, `ctx_live=false`) before switching, verifies Work has `cookie=bob|ls=bob-acct`
     and its 20,000-comma localStorage intact, then switches in-window to Personal and verifies
     Personal lazily loads `cookie=alice|ls=alice-acct` with zero cross-profile leakage.
"""
import argparse
import http.server
import json
import os
import pathlib
import socketserver
import sqlite3
import subprocess
import sys
import tempfile
import threading
import urllib.parse


class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True


class SiteHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        qs = urllib.parse.parse_qs(parsed.query)
        cookie_hdr = self.headers.get("Cookie", "")

        if parsed.path == "/login":
            u = qs.get("u", ["guest"])[0]
            bg = "#EFF6FF" if u == "alice" else "#FFF7ED"
            accent = "#2563EB" if u == "alice" else "#EA580C"
            role = "Personal Profile" if u == "alice" else "Work Profile"
            extra_js = (
                "localStorage.setItem('csv', ','.repeat(20000));" if u == "bob" else ""
            )
            body = f"""<!doctype html><html><head><title>{role} - {u}</title>
            <style>body{{font-family:-apple-system,sans-serif;background:{bg};margin:0;padding:48px;color:#111}}
            .card{{background:#fff;border:3px solid {accent};border-radius:16px;padding:36px;max-width:640px;box-shadow:0 8px 24px rgba(0,0,0,.08)}}
            h1{{color:{accent};margin:0 0 12px 0;font-size:36px}}
            .pill{{display:inline-block;background:{accent};color:#fff;padding:6px 14px;border-radius:999px;font-weight:600;font-size:15px}}
            p{{font-size:20px;line-height:1.5;color:#334155}}</style></head>
            <body><div class="card"><span class="pill">{role}</span><h1>Signed in as {u}</h1>
            <p>Cookie &amp; localStorage isolated to this Profile.</p></div>
            <script>localStorage.setItem('acct', '{u}-acct');{extra_js}</script></body></html>"""
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Set-Cookie", f"user={u}; Path=/; Max-Age=86400")
            self.end_headers()
            self.wfile.write(body.encode())
            return

        if parsed.path == "/whoami":
            user = "none"
            for part in cookie_hdr.split(";"):
                part = part.strip()
                if part.startswith("user="):
                    user = part[5:]
            body = f"""<!doctype html><html><head><title>whoami:{user}</title></head>
            <body><h1>cookie={user}</h1>
            <script>
            var c = (localStorage.getItem('csv') || '').length;
            document.title = 'cookie=' + '{user}' + '|ls=' + (localStorage.getItem('acct') || 'none') + '|csv=' + c;
            </script></body></html>"""
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(body.encode())
            return

        self.send_response(404)
        self.end_headers()


def run_probe(probe_bin, browser_bin, data_dir, url, png_path, extra_args):
    env = os.environ.copy()
    env["NAVITA_DATA_DIR"] = str(data_dir)
    cmd = [str(probe_bin), "--browser", str(browser_bin), url, str(png_path)] + extra_args
    res = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=60)
    if res.returncode != 0:
        print("PROBE FAILED:", " ".join(cmd), file=sys.stderr)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(1)
    return res.stderr


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probe", default="out/probe")
    ap.add_argument("--browser", default="out/blood-browser")
    ap.add_argument("--record-mp4", default="")
    args = ap.parse_args()

    srv = ReusableTCPServer(("127.0.0.1", 0), SiteHandler)
    port = srv.server_address[1]
    thread = threading.Thread(target=srv.serve_forever, daemon=True)
    thread.start()

    try:
        with tempfile.TemporaryDirectory(prefix="t025-restart-") as tmp:
            tmp_path = pathlib.Path(tmp)
            data_dir = tmp_path / "data"
            bgra_path = tmp_path / "profiles.bgra"

            # --- LAUNCH 1 ---
            run1_args = []
            if args.record_mp4:
                run1_args += ["record", str(bgra_path), "30"]
            run1_args += [
                "wait", "600",
                "newprofile", f"http://127.0.0.1:{port}/login?u=bob",
                "wait", "1100",
                "profile", "1",
                "wait", "900",
                "profile", "2",
                "wait", "900",
                "say", "0",
            ]
            out1 = run_probe(
                args.probe,
                args.browser,
                data_dir,
                f"http://127.0.0.1:{port}/login?u=alice",
                tmp_path / "run1.png",
                run1_args,
            )
            assert "title: Work Profile - bob" in out1, f"Launch 1 unexpected output:\n{out1}"
            assert "profile sync did not complete" not in out1, f"Launch 1 sync timeout:\n{out1}"

            # --- ON-DISK VERIFICATION ---
            reg_path = data_dir / "profiles.json"
            assert reg_path.exists(), "profiles.json missing"
            reg = json.loads(reg_path.read_text())
            entries = reg["index"]["profiles"]
            assert len(entries) == 2, f"expected 2 profiles in registry, got {entries}"
            p1_id, p2_id = entries[0]["profile_id"], entries[1]["profile_id"]
            for pid, secret in ((p1_id, b"alice"), (p2_id, b"bob")):
                pdir = data_dir / "profiles" / str(pid)
                sp = pdir / "spaces.json"
                db = pdir / "profile.sqlite"
                cache = pdir / "cache"
                assert sp.exists() and db.exists() and cache.is_dir(), f"missing files in {pdir}"
                sp_txt = sp.read_text()
                assert "user=alice" not in sp_txt and "user=bob" not in sp_txt
                # Verify encrypted cookie blob in SQLite does NOT contain plaintext cookie value.
                conn = sqlite3.connect(str(db))
                rows = conn.execute("SELECT name, value_enc FROM cookies").fetchall()
                conn.close()
                assert len(rows) >= 1, f"expected cookies in {db}"
                for cname, blob in rows:
                    assert secret not in blob, f"plaintext {secret!r} leaked in encrypted cookie {cname}"

            # --- LAUNCH 2 (FULL RESTART) ---
            out2 = run_probe(
                args.probe,
                args.browser,
                data_dir,
                f"http://127.0.0.1:{port}/whoami",
                tmp_path / "run2.png",
                [
                    "wait", "1000",
                    "profiles", "0",
                    "say", "0",
                    "profile", "1",
                    "wait", "500",
                    "profiles", "0",
                    "newtab", f"http://127.0.0.1:{port}/whoami",
                    "wait", "1400",
                    "say", "0",
                    "profile", "2",
                    "wait", "600",
                    "say", "0",
                ],
            )
            # Before switching: inactive Personal (p1_id) MUST be unloaded, DB unopened, context not live!
            before_switch_marker = f"profile {p1_id}: name=Personal active=false loaded=false db_open=false ctx_live=false"
            assert before_switch_marker in out2, f"Lazy startup invariant violated:\n{out2}"
            # Active Work profile restored its cookie + localStorage + 20,000-comma CSV!
            assert "title: cookie=bob|ls=bob-acct|csv=20000" in out2, f"Work restore failed:\n{out2}"
            # After switching to Personal: lazily loaded & decrypted alice's cookie + localStorage!
            after_switch_marker = f"profile {p1_id}: name=Personal active=true loaded=true db_open=true ctx_live=true"
            assert after_switch_marker in out2, f"Personal lazy switch failed:\n{out2}"
            assert "title: cookie=alice|ls=alice-acct|csv=0" in out2, f"Personal restore failed:\n{out2}"

            if args.record_mp4:
                subprocess.run(
                    [
                        "ffmpeg", "-y", "-f", "rawvideo", "-pix_fmt", "bgra",
                        "-s", "2400x1728", "-r", "30", "-i", str(bgra_path),
                        "-vf", "scale=1200:864:flags=lanczos",
                        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20",
                        args.record_mp4,
                    ],
                    check=True,
                    capture_output=True,
                )

            print("OK: full-restart integration test passed (2 launches, lazy startup, encrypted SQLite, 20k-comma chunked sync, zero cross-profile leak)")
    finally:
        srv.shutdown()
        srv.server_close()


if __name__ == "__main__":
    main()
