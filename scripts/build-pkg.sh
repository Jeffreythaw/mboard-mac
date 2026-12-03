#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

TAG="${1:-v0.2.2}"
VERSION="${TAG#v}"
APP_SRC="${2:-build/Build/Products/Release/MBoard.app}"
OUT_PKG="build/MBoard-${TAG}.pkg"

if [ ! -d "$APP_SRC" ]; then
    echo "Error: $APP_SRC not found. Build MBoard.app first."
    exit 1
fi

STAGE_DIR="$(mktemp -d /tmp/mboard-pkg-XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

mkdir -p "$STAGE_DIR/payload/tmp/MBoard-Install" "$STAGE_DIR/scripts"
cp -R "$APP_SRC" "$STAGE_DIR/payload/tmp/MBoard-Install/MBoard.app"

cat > "$STAGE_DIR/scripts/postinstall" << 'POSTINSTALL'
#!/bin/zsh
set -euo pipefail

CONSOLE_USER="$(stat -f %Su /dev/console || echo "${USER:-}")"
if [ -z "$CONSOLE_USER" ] || [ "$CONSOLE_USER" = "root" ]; then
    USER_HOME="$HOME"
else
    USER_HOME="$(dscl . -read "/Users/$CONSOLE_USER" NFSHomeDirectory | awk '{print $2}')"
fi

SRC_APP="/tmp/MBoard-Install/MBoard.app"
DEST_DIR="$USER_HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/MBoard.app"

mkdir -p "$DEST_DIR"
killall MBoard 2>/dev/null || true
rm -rf "$DEST_APP"
cp -R "$SRC_APP" "$DEST_APP"
rm -rf "/tmp/MBoard-Install"

if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
    chown -R "$CONSOLE_USER:staff" "$DEST_APP" 2>/dev/null || true
fi

xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
codesign --force --deep --sign - "$DEST_APP" 2>/dev/null || true

# Register and enable MBoard for the logged-in user
REG_CMD=$(cat << 'SWIFT'
import Carbon
import Foundation
let appURL = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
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
    "com.eimg.inputmethod.MBoard",
    "com.eimg.inputmethod.MBoard.Burmese",
    "com.eimg.inputmethod.MBoard.English",
] {
    if enabledCount(for: id) > 0 { continue }
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    if let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
       let src = list.first {
        _ = TISEnableInputSource(src)
        if id.hasSuffix(".Burmese") { burmeseMode = src }
    }
}
if let burmeseMode { _ = TISSelectInputSource(burmeseMode) }
let textInput = UserDefaults(suiteName: "com.apple.menuextra.textinput") ?? .standard
textInput.set(false, forKey: "ModeNameVisible")
textInput.synchronize()
SWIFT
)

if [ "$(id -u)" -eq 0 ] && [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
    sudo -u "$CONSOLE_USER" swift -framework Carbon -e "$REG_CMD" "$DEST_APP" 2>/dev/null || true
    sudo -u "$CONSOLE_USER" killall TextInputMenuAgent 2>/dev/null || true
else
    swift -framework Carbon -e "$REG_CMD" "$DEST_APP" 2>/dev/null || true
    killall TextInputMenuAgent 2>/dev/null || true
fi

exit 0
POSTINSTALL
chmod +x "$STAGE_DIR/scripts/postinstall"

mkdir -p build
rm -f "$OUT_PKG"

pkgbuild \
    --root "$STAGE_DIR/payload" \
    --scripts "$STAGE_DIR/scripts" \
    --identifier "com.eimg.inputmethod.MBoard.pkg" \
    --version "$VERSION" \
    --install-location "/" \
    "$OUT_PKG"

echo "Built installer package: $OUT_PKG"
ls -lh "$OUT_PKG"
