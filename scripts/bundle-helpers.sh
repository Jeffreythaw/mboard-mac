#!/bin/zsh
# Builds (once, cached in build/helpers) and copies MBoard's offline engines into an app bundle:
#   Contents/Helpers/mboard-local-translator  English ↔ Myanmar (universal)
#   Contents/Helpers/mboard-local-rewriter    llama.cpp for Local Rewrite (Apple Silicon)
# plus their licence notices. Usage: zsh scripts/bundle-helpers.sh path/to/MBoard.app
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?Usage: bundle-helpers.sh path/to/MBoard.app}"
HELPERS_DIR="build/helpers"
mkdir -p "$HELPERS_DIR"
if ! command -v cmake >/dev/null 2>&1 && [ ! -x build/cmake-venv/bin/cmake ]; then
    echo "cmake not found — installing a private copy into build/cmake-venv..."
    python3 -m venv build/cmake-venv
    build/cmake-venv/bin/pip install --quiet cmake
fi
CMAKE_BIN="$(command -v cmake 2>/dev/null || echo "$PWD/build/cmake-venv/bin/cmake")"
# Rebuild when the cached translator isn't universal yet.
if [ ! -x "$HELPERS_DIR/mboard-local-translator" ] \
   || ! lipo -archs "$HELPERS_DIR/mboard-local-translator" | grep -q x86_64; then
    echo "Building local translator helper (universal)..."
    CMAKE="$CMAKE_BIN" tools/local-translation/build.sh "$PWD/$HELPERS_DIR/mboard-local-translator"
fi
if [ ! -x "$HELPERS_DIR/mboard-local-rewriter" ]; then
    echo "Building local rewrite helper (llama.cpp, Metal)..."
    CMAKE="$CMAKE_BIN" tools/local-rewrite/build.sh "$PWD/$HELPERS_DIR/mboard-local-rewriter"
fi
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/Licenses"
cp "$HELPERS_DIR/mboard-local-translator" "$HELPERS_DIR/mboard-local-rewriter" "$APP/Contents/Helpers/"
cp tools/local-translation/sentencepiece-LICENSE.txt tools/local-translation/upstream-mboard-license.txt \
   tools/local-rewrite/llama.cpp-LICENSE.txt tools/local-rewrite/nlohmann-json-LICENSE.txt \
   "$APP/Contents/Resources/Licenses/"
codesign --force --sign - "$APP/Contents/Helpers/mboard-local-translator"
codesign --force --sign - "$APP/Contents/Helpers/mboard-local-rewriter"
