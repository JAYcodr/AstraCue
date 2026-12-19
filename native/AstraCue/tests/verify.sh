#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
bank=${1:-"$PWD/../delivery-phase2/bank/pinned"}
app=${2:-"$PWD/../AstraCue.app"}
out=${3:-$(mktemp -d)}
mkdir -p "$out/Contents/MacOS"
cp "$app/Contents/MacOS/astra-check" "$out/Contents/MacOS/"
cp -R "$app/Contents/Resources" "$out/Contents/"
xcrun swiftc -swift-version 6 -module-cache-path "$out/swift" -target arm64-apple-macos14.0 -parse-as-library native/AstraCue/{Dial,DotScorer,Model,Views,tests/Smoke}.swift -o "$out/Contents/MacOS/Smoke"
python3 native/AstraCue/tests/smoke.py "$out/Contents/MacOS/Smoke" "$bank" "$out"
echo "$out"
