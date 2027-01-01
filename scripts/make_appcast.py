#!/usr/bin/env python3
"""Write a signed appcast.xml for one release of Bloodscape.

    scripts/make_appcast.py out/Bloodscape-0.1.1-arm64.zip --key-file ~/keys/update.pem --out appcast.xml

The private Ed25519 key comes from --key-file, from the file in BLOODSCAPE_UPDATE_KEY_FILE, or from BLOODSCAPE_UPDATE_KEY
itself, which suits a secrets manager. It is a PKCS#8 PEM, as "openssl genpkey -algorithm ed25519" writes it, or its 32
bytes in Base64 or hex. It is never printed, and a key file inside this repository is refused.

The public key goes to stderr. It has to be UPDATE_ED25519_PUBKEY_HEX in pkg/shell/updater.blood of the apps that are to
take the update. --public-key prints only that.
"""
import argparse
import base64
import email.utils
import hashlib
import os
import plistlib
import re
import sys
import zipfile
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

REPO = Path(__file__).resolve().parent.parent
MAX_ARCHIVE = 150 * 1024 * 1024
DOWNLOADS = "https://github.com/bitbonsai/bloodscape/releases/download"
PKCS8 = bytes.fromhex("302e020100300506032b657004220420")

# Ed25519 after RFC 8032, section 6. Python has none of its own. It isn't constant-time, which is fine for a
# release that is signed on one's own machine.
P = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
D = -121665 * pow(121666, -1, P) % P


def add(a, b):
    e = (a[1] - a[0]) * (b[1] - b[0]) % P
    f = (a[1] + a[0]) * (b[1] + b[0]) % P
    g = 2 * a[3] * b[3] * D % P
    h = 2 * a[2] * b[2] % P
    w, x, y, z = f - e, h - g, h + g, f + e
    return w * x % P, y * z % P, x * y % P, w * z % P


def times(n, point):
    out = (0, 1, 1, 0)
    while n:
        if n & 1:
            out = add(out, point)
        point = add(point, point)
        n >>= 1
    return out


def x_of(y, odd):
    x2 = (y * y - 1) * pow(D * y * y + 1, -1, P) % P
    x = pow(x2, (P + 3) // 8, P)
    if (x * x - x2) % P:
        x = x * pow(2, (P - 1) // 4, P) % P
    if (x * x - x2) % P:
        raise ValueError("not a point")
    return P - x if x & 1 != odd else x


BASE_Y = 4 * pow(5, -1, P) % P
BASE_X = x_of(BASE_Y, 0)
BASE = (BASE_X, BASE_Y, 1, BASE_X * BASE_Y % P)


def pack(point):
    inverse = pow(point[2], -1, P)
    x, y = point[0] * inverse % P, point[1] * inverse % P
    return (y | (x & 1) << 255).to_bytes(32, "little")


def unpack(data):
    n = int.from_bytes(data, "little")
    y = n & (1 << 255) - 1
    x = x_of(y, n >> 255)
    return x, y, 1, x * y % P


def hash_int(*parts):
    h = hashlib.sha512()
    for part in parts:
        h.update(part)
    return int.from_bytes(h.digest(), "little") % L


def halves(seed):
    h = hashlib.sha512(seed).digest()
    return int.from_bytes(h[:32], "little") & (1 << 254) - 8 | 1 << 254, h[32:]


def public_key(seed):
    return pack(times(halves(seed)[0], BASE))


def sign(seed, message):
    a, prefix = halves(seed)
    public = pack(times(a, BASE))
    r = hash_int(prefix, message)
    point = pack(times(r, BASE))
    return point + ((r + hash_int(point, public, message) * a) % L).to_bytes(32, "little")


def verify(public, message, signature):
    left = times(int.from_bytes(signature[32:], "little"), BASE)
    right = add(unpack(signature[:32]), times(hash_int(signature[:32], public, message), unpack(public)))
    return pack(left) == pack(right)


def fail(why):
    sys.exit(f"make_appcast.py: {why}")


def read_seed(path):
    path = path or os.environ.get("BLOODSCAPE_UPDATE_KEY_FILE")
    if path:
        file = Path(path).expanduser().resolve()
        if file.is_relative_to(REPO):
            fail("the private key is inside the repository. Move it out, so that it can't be committed")
        try:
            text = file.read_text()
        except (OSError, UnicodeDecodeError) as e:
            fail(f"can't read the key file: {type(e).__name__}")
    else:
        text = os.environ.get("BLOODSCAPE_UPDATE_KEY", "")
    if not text.strip():
        fail("no private key: use --key-file, BLOODSCAPE_UPDATE_KEY_FILE or BLOODSCAPE_UPDATE_KEY")
    text = "".join(line.strip() for line in text.splitlines() if not line.startswith("-----"))
    try:
        data = bytes.fromhex(text) if re.fullmatch(r"[0-9a-fA-F]{64}", text) else base64.b64decode(text, validate=True)
    except ValueError:
        fail("the private key is neither PEM, Base64 nor hex")
    if data.startswith(PKCS8):
        data = data[len(PKCS8):]
    if len(data) != 32:
        fail("the private key isn't an Ed25519 key")
    return data


def numbers(version):
    if not re.fullmatch(r"\d{1,9}(\.\d{1,9}){0,2}", version):
        fail(f"{version!r} isn't a version such as 1.2.3")
    return ([int(n) for n in version.split(".")] + [0, 0])[:3]


def zip_version(archive):
    """The version of the app in a zip. The updater refuses an app that says another one than the appcast."""
    try:
        with zipfile.ZipFile(archive) as z:
            return plistlib.loads(z.read("Bloodscape.app/Contents/Info.plist"))["CFBundleShortVersionString"]
    except (zipfile.BadZipFile, KeyError, plistlib.InvalidFileException):
        fail(f"there is no Bloodscape.app with a version in {archive}")


def appcast(version, url, data, signature, notes):
    about = f"\n      <description>{escape(notes)}</description>" if notes else ""
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:bloodscape="https://bloodscape.org/appcast">
  <channel>
    <title>Bloodscape</title>
    <link>https://bloodscape.org/appcast.xml</link>
    <item>
      <title>Bloodscape {version}</title>
      <pubDate>{email.utils.formatdate()}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>{about}
      <enclosure url={quoteattr(url)} length="{len(data)}" type="application/octet-stream"
        sparkle:os="macos" sparkle:arch="arm64"
        sparkle:edSignature="{base64.b64encode(signature).decode()}"
        bloodscape:sha256="{hashlib.sha256(data).hexdigest()}"/>
    </item>
  </channel>
</rss>
"""


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("archive", nargs="?", type=Path, help="the release, a .zip or .dmg")
    p.add_argument("--key-file", help="the private key")
    p.add_argument("--version", help="for a .zip it is read from the app in it")
    p.add_argument("--url", help=f"where the archive can be had, by default {DOWNLOADS}/vVERSION/NAME")
    p.add_argument("--notes", default="", help="a line about the release")
    p.add_argument("--out", type=Path, default=Path("appcast.xml"))
    p.add_argument("--public-key", action="store_true", help="only print the public key")
    args = p.parse_args()
    seed = read_seed(args.key_file)
    public = public_key(seed)
    if args.public_key:
        print(public.hex())
        return
    if not args.archive or not args.archive.is_file():
        fail("no archive")
    kind = args.archive.suffix
    if kind not in (".zip", ".dmg"):
        fail("the archive has to be a .zip or a .dmg")
    version = args.version or (zip_version(args.archive) if kind == ".zip" else fail("a .dmg needs --version"))
    if kind == ".zip" and numbers(version) != numbers(zip_version(args.archive)):
        fail(f"the app in the archive is {zip_version(args.archive)}, not {version}")
    if kind == ".dmg":
        print("make_appcast.py: note: Bloodscape's own updater only installs a .zip and skips this release", file=sys.stderr)
    numbers(version)
    data = args.archive.read_bytes()
    if not 0 < len(data) <= MAX_ARCHIVE:
        fail("the archive is empty or larger than 150 MiB, which the updater refuses")
    url = args.url or f"{DOWNLOADS}/v{version}/{args.archive.name}"
    if not url.startswith("https://"):
        fail("the address has to be https")
    signature = sign(seed, data)
    if not verify(public, data, signature):
        fail("the signature doesn't verify")
    args.out.write_text(appcast(version, url, data, signature, args.notes))
    print(f"Wrote {args.out} for {version}. Public key: {public.hex()}", file=sys.stderr)


if __name__ == "__main__":
    main()
