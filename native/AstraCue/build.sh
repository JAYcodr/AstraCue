#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
src=native/AstraCue
bank=${1:-"$PWD/../delivery-phase2/bank/pinned"}
app=${2:-"$PWD/../AstraCue.app"}
tmp=$(mktemp -d)
mac="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$mac" "$res/bank" "$tmp/AstraCue.iconset"
cp "$src/Info.plist" "$app/Contents/"
cp "$bank"/{unified_bank.json,shared_detector.bin} "$res/bank/"
cp "$src"/{Michroma-Regular.ttf,OFL.txt,TodoCue-LICENSE} internal/fingerprint/*LICENSE LICENSE THIRD_PARTY_NOTICES "$res/"
go build -trimpath -ldflags="-s -w" -o "$mac/astra-check" ./cmd/astra-check
install -m 644 "$(go env GOROOT)/LICENSE" "$res/Go-LICENSE"
for lib in match gjson pretty; do
 install -m 644 "$(go list -f '{{.Dir}}' github.com/tidwall/$lib)/LICENSE" "$res/$lib-LICENSE"
done
swift=(xcrun swiftc -swift-version 6 -module-cache-path "$tmp/modules" -target arm64-apple-macos14.0)
"${swift[@]}" -parse-as-library "$src/tests/Icon.swift" -o "$tmp/icon"
"$tmp/icon" "$tmp/AstraCue.iconset"
iconutil --convert icns "$tmp/AstraCue.iconset" --output "$res/AstraCue.icns"
"${swift[@]}" -O "$src"/{Dial,DotScorer,Views,Model,main}.swift -o "$mac/AstraCue"
codesign --force --sign - "$mac/astra-check"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
