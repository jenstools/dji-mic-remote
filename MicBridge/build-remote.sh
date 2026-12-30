#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
swift build --disable-sandbox -c release --product MicRemote
out=$(swift build --disable-sandbox -c release --show-bin-path)
app="${MIC_REMOTE_APP:-/Applications/Mic Remote.app}"
if [[ -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != local.micremote.desktop ]]; then
    echo "Different application already uses this name." >&2
    exit 1
fi
root="$app/Contents"
mkdir -p "$root/MacOS" "$root/Resources" "$out/AppIcon.iconset"
cp "$out/MicRemote" "$root/MacOS/"
cp Resources/MicRemote/Info.plist "$root/"
cp Resources/MicRemote/Guide.html "$root/Resources/"
# Use a sparse checkout of the pinned upstream tree alongside MicBridge.
tiny="${TINYASR_DIR:-$PWD/../TinyASR}"
if [[ ! -f "$tiny/Cargo.toml" ]]; then
    echo "Missing TinyASR checkout. See Resources/MicRemote/TinyASR.txt" >&2
    exit 1
fi
cargo build --manifest-path "$tiny/Cargo.toml" --target-dir "$tiny/target" --release --offline --features c-api
clang -Wall -O3 -fobjc-arc -framework Foundation -framework Accelerate -I "$tiny/include" \
    Resources/MicRemote/TinyDictate.m "$tiny/target/release/libtinyasr.a" -o "$root/MacOS/TinyDictate"
codesign --force --sign - --identifier local.micremote.tiny "$root/MacOS/TinyDictate"
gzip -dc "$tiny/models/fr-de.tzf.gz" > "$root/Resources/fr-de.tzf"
gzip -dc "$tiny/models/silero_vad.onnx.gz" > "$root/Resources/silero_vad.onnx"
cp "$tiny/LICENSE" "$root/Resources/TinyASR-LICENSE.txt"
cp Resources/MicRemote/{Silero-LICENSE.txt,TinyASR.txt} "$root/Resources/"
cp LICENSE "$root/Resources/MicBridge-LICENSE.txt"
cp Vendor/liblc3/LICENSE "$root/Resources/liblc3-LICENSE.txt"
if [[ ! -s "$root/Resources/AppIcon.icns" ]]; then
    swift Resources/MicRemote/icon.swift "$out/AppIcon.iconset"
    iconutil -c icns "$out/AppIcon.iconset" -o "$root/Resources/AppIcon.icns"
fi
zip -q -r "$root/Resources/MicRemote-source.zip" Package.swift Sources Tests Resources Vendor/liblc3 LICENSE build-remote.sh check-remote.sh -x '*.DS_Store' 
plutil -lint "$root/Info.plist"
codesign --force --sign - --identifier local.micremote.desktop "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$app"
