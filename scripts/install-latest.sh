#!/bin/zsh
set -euo pipefail

REPO="Jeffreythaw/mboard-mac"
API_URL="https://api.github.com/repos/${REPO}/releases/latest"

echo "Checking latest MBoard release on github.com/${REPO}..."
JSON="$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: MBoard-Installer" "$API_URL")"

ZIP_URL="$(printf '%s' "$JSON" | /usr/bin/python3 -c '
import json, sys
data = json.load(sys.stdin)
for a in data.get("assets", []):
    if a.get("name", "").lower().endswith(".zip"):
        print(a.get("browser_download_url", ""))
        break
')"

SHA_URL="$(printf '%s' "$JSON" | /usr/bin/python3 -c '
import json, sys
data = json.load(sys.stdin)
for a in data.get("assets", []):
    n = a.get("name", "").lower()
    if n.endswith(".sha256") or n.endswith(".sha256.txt"):
        print(a.get("browser_download_url", ""))
        break
')"

TAG="$(printf '%s' "$JSON" | /usr/bin/python3 -c 'import json, sys; print(json.load(sys.stdin).get("tag_name", "latest"))')"

if [ -z "$ZIP_URL" ] || [ -z "$SHA_URL" ]; then
    echo "Error: Could not find verified .zip + .sha256 assets in latest release."
    exit 1
fi

TMP_DIR="$(mktemp -d /tmp/mboard-install-XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading MBoard ${TAG}..."
curl -fsSL "$ZIP_URL" -o "$TMP_DIR/MBoard.zip"
curl -fsSL "$SHA_URL" -o "$TMP_DIR/MBoard.zip.sha256"

EXPECTED_SHA="$(awk '{print tolower($1)}' "$TMP_DIR/MBoard.zip.sha256" | tr -d '\r\n')"
ACTUAL_SHA="$(shasum -a 256 "$TMP_DIR/MBoard.zip" | awk '{print tolower($1)}')"

if [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
    echo "Error: SHA-256 verification failed! Expected $EXPECTED_SHA, got $ACTUAL_SHA."
    exit 1
fi
echo "SHA-256 verified: ${ACTUAL_SHA}"

ditto -xk "$TMP_DIR/MBoard.zip" "$TMP_DIR/extracted"
NEW_APP="$(find "$TMP_DIR/extracted" -maxdepth 3 -name "MBoard.app" -type d | head -n 1)"
if [ -z "$NEW_APP" ]; then
    echo "Error: MBoard.app not found inside archive."
    exit 1
fi

DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/MBoard.app"
BURMESE_ID="com.jeffreythaw.inputmethod.MBoard.Burmese"
mkdir -p "$DEST_DIR"
killall MBoard 2>/dev/null || true
rm -rf "$DEST_APP"
cp -R "$NEW_APP" "$DEST_APP"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
codesign --force --deep --sign - "$DEST_APP" 2>/dev/null || true

# Prefer the compiled helper when present next to this script (dev tree / pkg payload).
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REGISTER_BIN=""
for candidate in \
    "$SCRIPT_DIR/../build/mboard-register" \
    "/tmp/MBoard-Install/mboard-register"
do
    if [ -x "$candidate" ]; then
        REGISTER_BIN="$candidate"
        break
    fi
done

open "$DEST_APP" 2>/dev/null || true

probe_burmese() {
    if [ -n "$REGISTER_BIN" ]; then
        "$REGISTER_BIN" --probe "$BURMESE_ID" >/dev/null 2>&1
        return $?
    fi
    # Zip installs without the helper: brief Swift stdin probe (needs Developer Tools).
    swift -framework Carbon - "$BURMESE_ID" <<'PROBE' >/dev/null 2>&1
import Carbon
let id = CommandLine.arguments[1]
let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
exit(list.isEmpty ? 1 : 0)
PROBE
}

echo "Waiting for $BURMESE_ID (up to ~10s)…"
FOUND=0
deadline=$((SECONDS + 10))
while (( SECONDS < deadline )); do
    if probe_burmese; then
        FOUND=1
        break
    fi
    sleep 0.5
done
if (( FOUND == 0 )); then
    echo "Timed out waiting for $BURMESE_ID after ~10s — continuing register/enable anyway."
else
    echo "Found $BURMESE_ID."
fi

if [ -n "$REGISTER_BIN" ]; then
    "$REGISTER_BIN" "$DEST_APP"
else
    # Fallback for zip installs without the helper binary (needs Developer Tools).
    swift -framework Carbon - "$DEST_APP" << 'SWIFT'
import Carbon
import CoreFoundation

let appPath = CommandLine.arguments[1]
let appURL = CFURLCreateWithFileSystemPath(
    kCFAllocatorDefault,
    appPath as CFString,
    CFURLPathStyle.cfurlposixPathStyle,
    true
)!
_ = TISRegisterInputSource(appURL)
func sourceID(_ src: TISInputSource) -> String? {
    guard let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}
func enabledCount(for id: String) -> Int {
    let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    return enabled.filter { sourceID($0) == id }.count
}
var burmeseMode: TISInputSource?
for id in [
    "com.jeffreythaw.inputmethod.MBoard",
    "com.jeffreythaw.inputmethod.MBoard.Burmese",
    "com.jeffreythaw.inputmethod.MBoard.English",
] {
    if enabledCount(for: id) > 0 {
        if id.hasSuffix(".Burmese") {
            let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
            burmeseMode = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
        }
        continue
    }
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    if let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
       let src = list.first {
        _ = TISEnableInputSource(src)
        if id.hasSuffix(".Burmese") { burmeseMode = src }
    }
}
if let burmeseMode { _ = TISSelectInputSource(burmeseMode) }
SWIFT
fi

killall TextInputMenuAgent 2>/dev/null || true
echo ""
echo "MBoard ${TAG} installed to: $DEST_APP"
echo "Open System Settings > Keyboard > Input Sources > Edit… if MBoard is not yet visible, then press Shift+Space to switch MM / EN (system icon M ↔ E)."
echo "Tip: ModeNameVisible is not forced by install — toggle Show System Input Source Name from the MBoard menu if needed."
