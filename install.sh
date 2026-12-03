#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

APP_BUNDLE="build/Build/Products/Release/MBoard.app"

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
        MBoard/*.swift MBoard/Core/*.swift \
        -o "$APP_BUNDLE/Contents/MacOS/MBoard"
    sed -e 's/\$(EXECUTABLE_NAME)/MBoard/g' \
        -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.eimg.inputmethod.MBoard/g' \
        -e 's/\$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' \
        MBoard/Info.plist > "$APP_BUNDLE/Contents/Info.plist"
    cp -R MBoard/Resources/* "$APP_BUNDLE/Contents/Resources/"
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/MBoard.app"

mkdir -p "$DEST_DIR"
killall MBoard 2>/dev/null || true
rm -rf "$DEST_APP"
cp -R "$APP_BUNDLE" "$DEST_APP"
# Remove the build staging bundle so LaunchServices only tracks ~/Library/Input Methods/MBoard.app.
rm -rf "$APP_BUNDLE"
codesign --force --deep --sign - "$DEST_APP"

# Launch once so IMK/TIS see a live server before Enable (otherwise Enable can no-op
# until System Settings “Allow … to enable MBoard?” is answered).
open "$DEST_APP" 2>/dev/null || true
sleep 1

swift -framework Carbon - "$DEST_APP" << 'SWIFT'
import Carbon
import Foundation

let appPath = CommandLine.arguments[1]
let appURL = URL(fileURLWithPath: appPath) as CFURL
let regStatus = TISRegisterInputSource(appURL)
print("TISRegisterInputSource status: \(regStatus)")

func sourceID(_ src: TISInputSource) -> String? {
    guard let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}

/// Enabled-only list count for this id. Re-Enable while any copy is already enabled
/// creates phantom duplicate “English (MBoard)” rows in the Input menu.
func enabledCount(for id: String) -> Int {
    let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    return enabled.filter { sourceID($0) == id }.count
}

func firstSource(id: String) -> TISInputSource? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    return list.first
}

// Parent IM + per-mode sources (icons M / E live on the modes).
// Enable at most once per id, gated on the enabled-only list (not list.first IsEnabled).
let ids = [
    "com.eimg.inputmethod.MBoard",
    "com.eimg.inputmethod.MBoard.Burmese",
    "com.eimg.inputmethod.MBoard.English",
]
var burmeseMode: TISInputSource?
for id in ids {
    let already = enabledCount(for: id)
    if already > 0 {
        print("TISEnableInputSource(\(id)) already enabled (count=\(already)) — skipped")
        if id.hasSuffix(".Burmese"), let src = firstSource(id: id) { burmeseMode = src }
        continue
    }
    guard let source = firstSource(id: id) else {
        print("TISEnableInputSource(\(id)) — source not found yet")
        continue
    }
    let st = TISEnableInputSource(source)
    print("TISEnableInputSource(\(id)) status: \(st) (enabledNow=\(enabledCount(for: id)))")
    if id.hasSuffix(".Burmese") { burmeseMode = source }
}

// Collapse accidental multi-enables: keep first enabled instance, disable extras.
for id in ids where id.hasSuffix(".Burmese") || id.hasSuffix(".English") {
    let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    let matches = enabled.filter { sourceID($0) == id }
    if matches.count > 1 {
        for extra in matches.dropFirst() {
            let st = TISDisableInputSource(extra)
            print("TISDisableInputSource(extra \(id)) status: \(st)")
        }
        print("deduped \(id) → enabledCount=\(enabledCount(for: id))")
    }
}

// Select a *mode*, not the parent — parent selection leaves TextInputMenuAgent on the M fallback.
if let burmeseMode {
    let st = TISSelectInputSource(burmeseMode)
    print("TISSelectInputSource(Burmese) status: \(st)")
}

// Prefer icon-only system Input menu (mode icons M/E); hide source name text.
let textInput = UserDefaults(suiteName: "com.apple.menuextra.textinput") ?? .standard
textInput.set(false, forKey: "ModeNameVisible")
textInput.synchronize()
let kill = Process()
kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
kill.arguments = ["TextInputMenuAgent"]
try? kill.run()
SWIFT

echo "Installed to: $DEST_APP"
