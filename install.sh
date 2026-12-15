#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

APP_BUNDLE="build/Build/Products/Release/MBoard.app"
REGISTER_SRC="tools/mboard-register.swift"
REGISTER_BIN="build/mboard-register"
BURMESE_ID="com.jeffreythaw.inputmethod.MBoard.Burmese"

if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    echo "Building MBoard.app (Release) with xcodebuild..."
    DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild \
        -project MBoard.xcodeproj \
        -scheme MBoard \
        -configuration Release \
        -derivedDataPath build \
        build -quiet
else
    echo "Building MBoard.app (Release) with swiftc..."
    mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/en.lproj"
    swiftc -O \
        -target arm64-apple-macosx14.0 \
        -framework AppKit -framework Carbon -framework InputMethodKit -framework CoreText -framework CryptoKit \
        -Xlinker -weak_framework -Xlinker FoundationModels \
        MBoard/*.swift MBoard/Core/*.swift \
        -o "$APP_BUNDLE/Contents/MacOS/MBoard"
    sed -e 's/\$(EXECUTABLE_NAME)/MBoard/g' \
        -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.jeffreythaw.inputmethod.MBoard/g' \
        -e 's/\$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' \
        MBoard/Info.plist > "$APP_BUNDLE/Contents/Info.plist"
    cp -R MBoard/Resources/* "$APP_BUNDLE/Contents/Resources/"
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "Compiling mboard-register helper..."
mkdir -p build
swiftc -O -framework Carbon "$REGISTER_SRC" -o "$REGISTER_BIN"
chmod +x "$REGISTER_BIN"

DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/MBoard.app"

mkdir -p "$DEST_DIR"
killall MBoard 2>/dev/null || true
rm -rf "$DEST_APP"
cp -R "$APP_BUNDLE" "$DEST_APP"
# Remove the build staging bundle so LaunchServices only tracks ~/Library/Input Methods/MBoard.app.
rm -rf "$APP_BUNDLE"
zsh scripts/bundle-helpers.sh "$DEST_APP"
codesign --force --deep --sign - "$DEST_APP"

# Launch once so IMK/TIS see a live server before Enable (otherwise Enable can no-op
# until System Settings “Allow … to enable MBoard?” is answered).
open "$DEST_APP" 2>/dev/null || true

# Poll until TIS sees the Burmese mode (registration can lag after first launch).
echo "Waiting for $BURMESE_ID (up to ~10s)…"
FOUND=0
deadline=$((SECONDS + 10))
while (( SECONDS < deadline )); do
    if "$REGISTER_BIN" --probe "$BURMESE_ID" >/dev/null 2>&1; then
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

"$REGISTER_BIN" "$DEST_APP"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist")"
INSTALLED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST_APP/Contents/Info.plist")"
echo "Installed MBoard ${INSTALLED_VERSION} (${INSTALLED_BUILD}) to: $DEST_APP"
echo "Tip: use the menu bar item → Show System Input Source Name to toggle ModeNameVisible (install no longer forces it off)."
