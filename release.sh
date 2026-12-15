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
zsh ./scripts/bundle-helpers.sh "$APP"
codesign --force --deep --sign - "$APP"

rm -f "$ZIP" "$SHA" "$PKG"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd build && shasum -a 256 "MBoard-${TAG}.zip" > "MBoard-${TAG}.zip.sha256")
zsh ./scripts/build-pkg.sh "$TAG" "$APP"

echo "SHA-256:"
cat "$SHA"

if gh release view "$TAG" >/dev/null 2>&1; then
    echo "Uploading assets to existing release ${TAG}..."
    gh release upload "$TAG" "$PKG" "$ZIP" "$SHA" --clobber
else
    echo "Publishing GitHub Release ${TAG}..."
    gh release create "$TAG" "$PKG" "$ZIP" "$SHA" --title "MBoard ${TAG}" --generate-notes
fi

echo "Done! Published ${TAG} (.pkg installer + .zip + .sha256)."
