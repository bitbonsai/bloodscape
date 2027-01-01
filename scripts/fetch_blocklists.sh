#!/usr/bin/env bash
# Fetch EasyList and EasyPrivacy into resources/blocklists, from where bundle_macos.sh puts them into the app.
# They have a licence of their own (LICENSE.easylist.txt there) and stay out of git and of the binaries.
# A list younger than four days is left alone. When one can't be fetched, an older copy will do.
set -euo pipefail

DIR="${1:-$(cd "$(dirname "$0")/.." && pwd)/resources/blocklists}"
mkdir -p "$DIR"

python3 -I - "$DIR" <<'PY'
import os, pathlib, sys, time, urllib.request

LIMIT = 8 << 20
folder = pathlib.Path(sys.argv[1])
failed = False
for name in ("easylist.txt", "easyprivacy.txt"):
    path = folder / name
    had = path.is_file()
    if had and 0 <= time.time() - path.stat().st_mtime < 4 * 86400:
        continue
    try:
        ask = urllib.request.Request("https://easylist.to/easylist/" + name, headers={"User-Agent": "blocklist-fetch"})
        with urllib.request.urlopen(ask, timeout=60) as answer:
            if not answer.url.startswith("https://easylist.to/"):
                raise ValueError(f"redirected to {answer.url}")
            data = answer.read(LIMIT + 1)
        if len(data) > LIMIT or not data.startswith(b"[Adblock") or b"\n! Version:" not in data[:2048]:
            raise ValueError("that isn't a filter list")
        data.decode()
        fresh = folder / (name + ".new")
        fresh.write_bytes(data)
        os.replace(fresh, path)
        print(f"Fetched {path} ({len(data)} bytes)")
    except (OSError, ValueError) as e:
        print(f"fetch_blocklists.sh: {name}: {e}" + ("; keeping the copy from before" if had else ""), file=sys.stderr)
        failed = failed or not had
sys.exit(1 if failed else 0)
PY
