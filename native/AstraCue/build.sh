#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
src=native/AstraCue
bank=${1:-"$PWD/data"}
app=${2:-"$PWD/AstraCue.app"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swift=(xcrun swiftc -swift-version 6 -module-cache-path "$tmp/modules" -target arm64-apple-macos14.0)
if [[ ${1:-} == --swift-only || ${1:-} == --with-helper ]]; then
    app=${2:-"$PWD/AstraCue.app"}
    mac="$app/Contents/MacOS"
    for file in "$mac/astra-check" "$app/Contents/Resources/bank"/{unified_bank.json,shared_detector.bin}; do
        [[ -s "$file" ]] || { echo "Missing $file" >&2; exit 1; }
    done
    [[ -x "$mac/astra-check" ]] || exit 1
    "${swift[@]}" -O "$src"/{Dial,Arcade,Timeline,Pulse,Observatory,DotScorer,Views,Model,Orbit,RiskNotch,HoverHelp,AppUpdate,main}.swift -o "$tmp/AstraCue"
    if [[ ${1:-} == --with-helper ]]; then
        go build -trimpath -ldflags="-s -w" -o "$tmp/astra-check" ./cmd/astra-check
        codesign --force --sign - "$tmp/astra-check"
        install -m 755 "$tmp/astra-check" "$mac/astra-check"
    fi
    install -m 755 "$tmp/AstraCue" "$mac/AstraCue"
    codesign --force --sign - "$app"
    codesign --verify --deep --strict "$app"
    exit 0
fi
mac="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$mac" "$res/bank" "$tmp/AstraCue.iconset"
cp "$src/Info.plist" "$app/Contents/"
digest=$(shasum -a 256 "$bank/unified_bank.json" | cut -c1-12)
plutil -insert AstraCueBank -string "$digest" "$app/Contents/Info.plist"
cp "$bank"/{unified_bank.json,shared_detector.bin} "$res/bank/"
cp "$src"/{Michroma-Regular.ttf,OFL.txt,TodoCue-LICENSE} "$res/"
install -m 644 cmd/astra-check/internal/fingerprint/LICENSE "$res/Magpie-LICENSE"
install -m 644 vendor/github.com/Ikaleio/dubias/sdk/go/LICENSE "$res/Dubias-LICENSE"
install -m 644 vendor/github.com/klauspost/compress/LICENSE "$res/Compress-LICENSE"
install -m 644 vendor/github.com/tetratelabs/wazero/LICENSE "$res/Wazero-LICENSE"
go build -trimpath -ldflags="-s -w" -o "$mac/astra-check" ./cmd/astra-check
goroot=$(go env GOROOT)
go_license="$goroot/LICENSE"
if [[ ! -f "$go_license" ]]; then go_license="$goroot/../LICENSE"; fi
install -m 644 "$go_license" "$res/Go-LICENSE"
for lib in match gjson pretty; do
 install -m 644 "$(go list -f '{{.Dir}}' github.com/tidwall/$lib)/LICENSE" "$res/$lib-LICENSE"
done
"${swift[@]}" -parse-as-library "$src/tests/Icon.swift" -o "$tmp/icon"
"$tmp/icon" "$tmp/AstraCue.iconset"
iconutil --convert icns "$tmp/AstraCue.iconset" --output "$res/AstraCue.icns"
"${swift[@]}" -O "$src"/{Dial,Arcade,Timeline,Pulse,Observatory,DotScorer,Views,Model,Orbit,RiskNotch,HoverHelp,AppUpdate,main}.swift -o "$mac/AstraCue"
codesign --force --sign - "$mac/astra-check"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
