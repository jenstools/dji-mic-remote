#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
swift build --disable-sandbox --product MicRemote
out=$(swift build --disable-sandbox --show-bin-path)
grep -v 'MicRemote.build/main.swift.o' "$out/MicRemote.product/Objects.LinkFileList" > "$out/RemoteTests.objects"
swiftc -parse-as-library -target arm64-apple-macosx13.0 -I "$out/Modules" -I Vendor/liblc3/include -I "$out/CBridgeAudio.build" -Xcc -ISources/CBridgeAudio/include -framework IOBluetooth -framework CoreAudio -framework AppKit -framework AudioToolbox -o "$out/check-remote" Tests/MicRemoteTests/RemoteTests.swift -Xlinker -filelist -Xlinker "$out/RemoteTests.objects"
"$out/check-remote"
