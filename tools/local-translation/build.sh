#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:?Provide absolute output path}"
[[ "$out" = /* ]] || { echo "Output must be absolute"; exit 2; }
work="$(mktemp -d "${TMPDIR:-/tmp}/mboard-translator.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work"
curl --fail --silent --show-error --location --proto '=https' https://codeload.github.com/google/sentencepiece/tar.gz/refs/tags/v0.2.1 -o sentencepiece.tar.gz
printf '%s\n' 'c1a59e9259c9653ad0ade653dadff074cd31f0a6ff2a11316f67bee4189a8f1b  sentencepiece.tar.gz' | shasum -c -
tar -xzf sentencepiece.tar.gz
"${CMAKE:-cmake}" -S sentencepiece-0.2.1 -B sp-build -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_BUILD_TYPE=Release -DSPM_ENABLE_SHARED=OFF -DSPM_ENABLE_TCMALLOC=OFF -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 "-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64"
"${CMAKE:-cmake}" --build sp-build --target sentencepiece-static --parallel 6
clang++ -std=c++17 -O3 -mmacosx-version-min=14.0 -arch arm64 -arch x86_64 -fobjc-arc -fblocks -I sentencepiece-0.2.1/src "$here/EnglishTranslator.mm" "$here/main.mm" sp-build/src/libsentencepiece.a -framework Foundation -framework Accelerate -o "$out"
