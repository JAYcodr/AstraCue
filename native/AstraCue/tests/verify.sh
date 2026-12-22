#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
bank=${1:-"$PWD/data"}
app=${2:-"$PWD/AstraCue.app"}
out=${3:-$(mktemp -d)}
mkdir -p "$out/Contents/MacOS"
xcrun swiftc -swift-version 6 -module-cache-path "$out/swift" -target arm64-apple-macos14.0 \
    native/AstraCue/{DotScorer,tests/DotScorerTests}.swift -o "$out/DotScorerTests"
"$out/DotScorerTests"
cp "$app/Contents/Info.plist" "$out/Contents/"
cp "$app/Contents/MacOS/astra-check" "$out/Contents/MacOS/"
cp -R "$app/Contents/Resources" "$out/Contents/"
xcrun swiftc -swift-version 6 -module-cache-path "$out/swift" -target arm64-apple-macos14.0 -parse-as-library native/AstraCue/{Dial,Arcade,Timeline,Pulse,Observatory,DotScorer,Model,Views,Orbit,RiskNotch,HoverHelp,tests/Smoke}.swift -o "$out/Contents/MacOS/Smoke"
python3 native/AstraCue/tests/smoke.py "$out/Contents/MacOS/Smoke" "$bank" "$out"
echo "$out"
