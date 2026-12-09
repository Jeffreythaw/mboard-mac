#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

TAG="${1:-}"
if [ -z "$TAG" ]; then
    echo "Usage: zsh ./release.sh v0.5.3"
    exit 1
fi
VERSION="${TAG#v}"

APP="build/Build/Products/Release/MBoard.app"
ZIP="build/MBoard-${TAG}.zip"
SHA="${ZIP}.sha256"
PKG="build/MBoard-${TAG}.pkg"

echo "Building MBoard.app ${TAG} (Release)..."
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild \
        -project MBoard.xcodeproj \
        -scheme MBoard \
        -configuration Release \
        -derivedDataPath build \
        MARKETING_VERSION="$VERSION" \
        build -quiet
else
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/en.lproj"
    swiftc -O \
        -target arm64-apple-macosx14.0 \
        -framework AppKit -framework Carbon -framework InputMethodKit -framework CoreText -framework CryptoKit \
        MBoard/*.swift MBoard/Core/*.swift \
        -o "$APP/Contents/MacOS/MBoard"
    sed -e 's/\$(EXECUTABLE_NAME)/MBoard/g' \
        -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.jeffreythaw.inputmethod.MBoard/g' \
        -e 's/\$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' \
        MBoard/Info.plist > "$APP/Contents/Info.plist"
    cp -R MBoard/Resources/* "$APP/Contents/Resources/"
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"

rm -f "$ZIP" "$SHA" "$PKG" "${ZIP}.sig"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd build && shasum -a 256 "MBoard-${TAG}.zip" > "MBoard-${TAG}.zip.sha256")

# Ed25519 update signature (see docs/update-signing.md). Once Info.plist ships a public key,
# installed apps refuse unsigned updates, so a missing private key is a hard error.
SIG="${ZIP}.sig"
rm -f "$SIG"
PUBKEY="$(/usr/libexec/PlistBuddy -c 'Print :MBoardUpdatePublicKey' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [ -n "${MBOARD_UPDATE_PRIVATE_KEY:-}" ]; then
    swift scripts/update-signing.swift sign "$ZIP"
    if [ -n "$PUBKEY" ]; then
        swift scripts/update-signing.swift verify "$ZIP" "$PUBKEY"
    fi
elif [ -n "$PUBKEY" ]; then
    echo "Error: MBoardUpdatePublicKey is set but MBOARD_UPDATE_PRIVATE_KEY is not. Installed apps would reject this update."
    exit 1
fi
zsh ./scripts/build-pkg.sh "$TAG" "$APP"

echo "SHA-256:"
cat "$SHA"

ASSETS=("$PKG" "$ZIP" "$SHA")
[ -f "$SIG" ] && ASSETS+=("$SIG")

if gh release view "$TAG" >/dev/null 2>&1; then
    echo "Uploading assets to existing release ${TAG}..."
    gh release upload "$TAG" "${ASSETS[@]}" --clobber
else
    echo "Publishing GitHub Release ${TAG}..."
    gh release create "$TAG" "${ASSETS[@]}" --title "MBoard ${TAG}" --generate-notes
fi

echo "Done! Published ${TAG} (.pkg installer + .zip + .sha256)."
