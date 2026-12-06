#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

TAG="${1:-v0.5.1}"
VERSION="${TAG#v}"
APP_SRC="${2:-build/Build/Products/Release/MBoard.app}"
OUT_PKG="build/MBoard-${TAG}.pkg"
REGISTER_SRC="tools/mboard-register.swift"
REGISTER_BIN="build/mboard-register"

if [ ! -d "$APP_SRC" ]; then
    echo "Error: $APP_SRC not found. Build MBoard.app first."
    exit 1
fi

if [ ! -f "$REGISTER_SRC" ]; then
    echo "Error: $REGISTER_SRC not found."
    exit 1
fi

echo "Compiling mboard-register helper..."
mkdir -p build
swiftc -O -framework Carbon "$REGISTER_SRC" -o "$REGISTER_BIN"
chmod +x "$REGISTER_BIN"

STAGE_DIR="$(mktemp -d /tmp/mboard-pkg-XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

mkdir -p "$STAGE_DIR/payload/tmp/MBoard-Install" "$STAGE_DIR/scripts"
cp -R "$APP_SRC" "$STAGE_DIR/payload/tmp/MBoard-Install/MBoard.app"
cp "$REGISTER_BIN" "$STAGE_DIR/payload/tmp/MBoard-Install/mboard-register"
chmod 755 "$STAGE_DIR/payload/tmp/MBoard-Install/mboard-register"

cat > "$STAGE_DIR/scripts/postinstall" << 'POSTINSTALL'
#!/bin/zsh
set -euo pipefail

LOG="/tmp/mboard-install.log"
exec > >(tee -a "$LOG") 2>&1
echo "---- mboard postinstall $(date '+%Y-%m-%d %H:%M:%S %z') ----"

CONSOLE_USER="$(stat -f %Su /dev/console || echo "${USER:-}")"
if [ -z "$CONSOLE_USER" ] || [ "$CONSOLE_USER" = "root" ]; then
    USER_HOME="$HOME"
else
    USER_HOME="$(dscl . -read "/Users/$CONSOLE_USER" NFSHomeDirectory | awk '{print $2}')"
fi

SRC_APP="/tmp/MBoard-Install/MBoard.app"
REGISTER_BIN="/tmp/MBoard-Install/mboard-register"
DEST_DIR="$USER_HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/MBoard.app"

mkdir -p "$DEST_DIR"
killall MBoard 2>/dev/null || true
rm -rf "$DEST_APP"
cp -R "$SRC_APP" "$DEST_APP"

if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
    # Brace CONSOLE_USER: bare $VAR:staff is a zsh modifier parse error ("bad substitution").
    chown -R "${CONSOLE_USER}:staff" "$DEST_APP" || true
fi

xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
codesign --force --deep --sign - "$DEST_APP" 2>/dev/null || true

# Launch once so IMK/TIS see a live server before Enable.
if [ "$(id -u)" -eq 0 ] && [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
    sudo -u "$CONSOLE_USER" open "$DEST_APP" || true
else
    open "$DEST_APP" || true
fi
sleep 1

run_register() {
    if [ ! -x "$REGISTER_BIN" ]; then
        echo "error: missing register helper at $REGISTER_BIN"
        return 1
    fi
    if [ "$(id -u)" -eq 0 ] && [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
        sudo -u "$CONSOLE_USER" "$REGISTER_BIN" "$DEST_APP"
    else
        "$REGISTER_BIN" "$DEST_APP"
    fi
}

# Do not hide register errors — surface them in the install log.
if ! run_register; then
    echo "warning: mboard-register reported a failure (see above); continuing cleanup"
fi

if [ "$(id -u)" -eq 0 ] && [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
    sudo -u "$CONSOLE_USER" killall TextInputMenuAgent 2>/dev/null || true
else
    killall TextInputMenuAgent 2>/dev/null || true
fi

rm -rf "/tmp/MBoard-Install"
echo "Installed to: $DEST_APP"
exit 0
POSTINSTALL
chmod +x "$STAGE_DIR/scripts/postinstall"

mkdir -p build
rm -f "$OUT_PKG"

pkgbuild \
    --root "$STAGE_DIR/payload" \
    --scripts "$STAGE_DIR/scripts" \
    --identifier "com.jeffreythaw.inputmethod.MBoard.pkg" \
    --version "$VERSION" \
    --install-location "/" \
    "$OUT_PKG"

echo "Built installer package: $OUT_PKG"
ls -lh "$OUT_PKG"
