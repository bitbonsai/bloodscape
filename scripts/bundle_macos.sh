#!/usr/bin/env bash
# Package out/navita and out/blood-browser into a local macOS app bundle (out/Bloodscape.app).
set -euo pipefail

NAVITA_BIN="out/navita"
BROWSER_BIN="out/blood-browser"
OUT_APP="out/Bloodscape.app"
BUNDLE_ID="org.bloodscape.Bloodscape"
BUNDLE_NAME="Bloodscape"
VERSION="0.1"

usage() {
    cat <<EOF
usage: $0 [--navita PATH] [--browser PATH] [--out PATH] [--version VER]

Packages the native shell (default: out/navita) and browser engine (default: out/blood-browser)
into a macOS application bundle (default: out/Bloodscape.app).
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --navita) NAVITA_BIN="$2"; shift 2 ;;
        --browser) BROWSER_BIN="$2"; shift 2 ;;
        --out) OUT_APP="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "bundle_macos.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [ ! -f "$NAVITA_BIN" ]; then
    echo "bundle_macos.sh: missing shell binary: $NAVITA_BIN" >&2
    exit 1
fi
if [ ! -f "$BROWSER_BIN" ]; then
    echo "bundle_macos.sh: missing browser binary: $BROWSER_BIN" >&2
    exit 1
fi

CONTENTS="$OUT_APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

install -m 0755 "$NAVITA_BIN" "$MACOS_DIR/$BUNDLE_NAME"
install -m 0755 "$BROWSER_BIN" "$MACOS_DIR/blood-browser"

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${BUNDLE_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${BUNDLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${BUNDLE_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# Generate a minimal valid macOS .icns placeholder (256x256 PNG wrapped in an ic08 chunk)
# so Finder and LaunchServices recognize the bundle icon cleanly.
python3 - "$RESOURCES_DIR/AppIcon.icns" <<'PY'
import struct, sys, zlib

out_path = sys.argv[1]
w = h = 256
# Deep crimson rounded-badge placeholder icon
rows = []
for y in range(h):
    row = bytearray([0])
    for x in range(w):
        dx = x - 127.5
        dy = y - 127.5
        r2 = dx * dx + dy * dy
        if r2 <= 108 * 108:
            # Crimson disc with subtle vertical gradient
            r = max(110, min(200, int(185 - y * 0.25)))
            g = 24
            b = 36
            a = 255
        else:
            r = g = b = a = 0
        row.extend((r, g, b, a))
    rows.append(bytes(row))

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
idat = zlib.compress(b"".join(rows), level=6)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")

ic08 = b"ic08" + struct.pack(">I", 8 + len(png)) + png
icns = b"icns" + struct.pack(">I", 8 + len(ic08)) + ic08
with open(out_path, "wb") as f:
    f.write(icns)
PY

if command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - --identifier "${BUNDLE_ID}.browser" "$MACOS_DIR/blood-browser" >/dev/null 2>&1 || true
    codesign --force --sign - --identifier "${BUNDLE_ID}" "$OUT_APP" >/dev/null 2>&1 || true
fi

echo "Bundled $OUT_APP ($BUNDLE_ID $VERSION)"
