#!/usr/bin/env bash
# Package shell and browser binaries into a local macOS app bundle (out/Bloodscape.app).
set -euo pipefail

SHELL_BIN="out/bloodscape"
BROWSER_BIN="out/blood-browser"
RTC_LIB="out/libdatachannel.dylib"
OUT_APP="out/Bloodscape.app"
BUNDLE_ID="org.bloodscape.Bloodscape"
BUNDLE_NAME="Bloodscape"
VERSION="0.1"
SIGN_ID="${BLOODSCAPE_SIGN_ID:-}"
PGO=""

usage() {
    cat <<EOF
usage: $0 [--pgo] [--shell PATH] [--browser PATH] [--rtc-lib PATH] [--out PATH] [--version VER] [--sign IDENTITY]

Packages the native shell (default: out/bloodscape) and browser engine (default: out/blood-browser)
into a signed macOS application bundle (default: out/Bloodscape.app). With the WebRTC library that
pkg/webrtc/build_lib.py makes (default: out/libdatachannel.dylib) pages can make calls; without it they can't.
--pgo is for releases: it first makes the fastest build of both programs (bench/pgo/build.sh) in out/pgo and packages
those. It needs Node, "bench/js/run.py --fetch" once and, for a new profile, four builds instead of two. The profiles,
out/pgo/*.profdata, are used again while they are there: delete them after large changes.
The lists of Shields come from resources/blocklists; fetch_blocklists.sh gets them when they are missing or old.

Signing identity resolution:
  1. --sign IDENTITY
  2. BLOODSCAPE_SIGN_ID environment variable
  3. First valid "Developer ID Application: ..." identity in Keychain
  4. Ad-hoc "-" fallback (only when no Developer ID Application identity is installed)
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --pgo) PGO=1; SHELL_BIN="out/pgo/bloodscape"; BROWSER_BIN="out/pgo/blood-browser"; shift ;;
        --shell) SHELL_BIN="$2"; shift 2 ;;
        --browser) BROWSER_BIN="$2"; shift 2 ;;
        --rtc-lib) RTC_LIB="$2"; shift 2 ;;
        --out) OUT_APP="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        --sign) SIGN_ID="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "bundle_macos.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [ -n "$PGO" ]; then
    PGO_BUILD="$(dirname "$0")/../bench/pgo/build.sh"
    PGO_DIR="$PWD/out/pgo"
    fastest() { # NAME [--shell]
        if [ -f "$PGO_DIR/$1.profdata" ]; then set -- "$@" "$PGO_DIR/$1" "$PGO_DIR/$1.profdata"; else set -- "$@" "$PGO_DIR/$1"; fi
        shift
        "$PGO_BUILD" "$@"
    }
    fastest blood-browser
    BROWSER="$PGO_DIR/blood-browser" fastest bloodscape --shell
fi

if [ ! -f "$SHELL_BIN" ]; then
    echo "bundle_macos.sh: missing shell binary: $SHELL_BIN" >&2
    exit 1
fi
if [ ! -f "$BROWSER_BIN" ]; then
    echo "bundle_macos.sh: missing browser binary: $BROWSER_BIN" >&2
    exit 1
fi

CONTENTS="$OUT_APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

install -m 0755 "$SHELL_BIN" "$MACOS_DIR/$BUNDLE_NAME"
install -m 0755 "$BROWSER_BIN" "$MACOS_DIR/blood-browser"
if [ -f "$RTC_LIB" ]; then
    mkdir -p "$FRAMEWORKS_DIR"
    install -m 0755 "$RTC_LIB" "$FRAMEWORKS_DIR/libdatachannel.dylib"
    RTC_TEXTS="$(dirname "$RTC_LIB")/libdatachannel-licenses.txt"
    if [ -f "$RTC_TEXTS" ]; then install -m 0644 "$RTC_TEXTS" "$RESOURCES_DIR/libdatachannel-licenses.txt"; fi
else
    echo "bundle_macos.sh: note: no $RTC_LIB; this app has no WebRTC" >&2
fi

# EasyList and EasyPrivacy: files of their own, with their own licence.
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
LISTS_SRC="$SCRIPTS_DIR/../resources/blocklists"
"$SCRIPTS_DIR/fetch_blocklists.sh"
mkdir -p "$RESOURCES_DIR/blocklists"
for list in easylist.txt easyprivacy.txt LICENSE.easylist.txt; do
    install -m 0644 "$LISTS_SRC/$list" "$RESOURCES_DIR/blocklists/$list"
done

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
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>Web site URL</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>http</string>
                <string>https</string>
            </array>
        </dict>
    </array>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSEnvironment</key>
    <dict>
        <!-- Else macOS keeps large blocks that the window freed, such as the pixels of pages: 80 MB after a resize. It is read as the program starts. -->
        <key>MallocLargeCache</key>
        <string>0</string>
    </dict>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSCameraUsageDescription</key>
    <string>Sites that you allow can use the camera, for example in a video call.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Sites that you allow can use the microphone, for example in a call.</string>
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

if ! command -v codesign >/dev/null 2>&1; then
    echo "bundle_macos.sh: codesign not found" >&2
    exit 1
fi

if [ -z "$SIGN_ID" ]; then
    if command -v security >/dev/null 2>&1; then
        SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null \
            | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' \
            | head -n 1 || true)"
    fi
    if [ -z "$SIGN_ID" ]; then
        SIGN_ID="-"
        echo "bundle_macos.sh: note: no 'Developer ID Application' identity found; falling back to ad-hoc signing (-)" >&2
    fi
fi

# With the hardened runtime macOS gives the devices only to a program that is signed for them. The browser process
# isn't: only the window opens them. An ad-hoc signature has no team, so there the library needs an exception too.
ENTITLEMENTS="$(mktemp -t bloodscape-entitlements)"
{
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0"><dict>'
    echo '<key>com.apple.security.device.camera</key><true/>'
    echo '<key>com.apple.security.device.audio-input</key><true/>'
    if [ "$SIGN_ID" = "-" ]; then echo '<key>com.apple.security.cs.disable-library-validation</key><true/>'; fi
    echo '</dict></plist>'
} > "$ENTITLEMENTS"

sign_item() {
    local target="$1"
    local ident="$2"
    local entitlements="${3:-}"
    local -a opts=(--force --options runtime --sign "$SIGN_ID")
    if [ -n "$ident" ]; then
        opts+=(--identifier "$ident")
    fi
    if [ -n "$entitlements" ]; then
        opts+=(--entitlements "$entitlements")
    fi
    if [ "$SIGN_ID" != "-" ]; then
        if ! codesign "${opts[@]}" --timestamp "$target" 2>/dev/null; then
            echo "bundle_macos.sh: note: timestamp server unavailable for $target; signing without --timestamp" >&2
            codesign "${opts[@]}" --timestamp=none "$target"
        fi
    else
        codesign "${opts[@]}" "$target"
    fi
}

if [ -f "$FRAMEWORKS_DIR/libdatachannel.dylib" ]; then
    sign_item "$FRAMEWORKS_DIR/libdatachannel.dylib" "${BUNDLE_ID}.libdatachannel"
fi
sign_item "$MACOS_DIR/blood-browser" "${BUNDLE_ID}.browser"
sign_item "$MACOS_DIR/$BUNDLE_NAME" "${BUNDLE_ID}" "$ENTITLEMENTS"
sign_item "$OUT_APP" "${BUNDLE_ID}" "$ENTITLEMENTS"

codesign --verify --deep --strict "$OUT_APP"

echo "Bundled $OUT_APP ($BUNDLE_ID $VERSION), signed with: $SIGN_ID"
