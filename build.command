#!/bin/bash
# Keep the signed app in /Applications untouched, even during a restore.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin:$PATH"
if [[ "$(uname -m)" != arm64 ]]; then
    echo "Für diesen Build ist ein Apple-Silicon-Mac im ARM-Modus erforderlich." >&2
    exit 1
fi
if [[ ! -x "$DEVELOPER_DIR/usr/bin/swift" ]] || ! command -v cargo >/dev/null; then
    echo "Installiere die Apple Command Line Tools und Rust mit Cargo. Hinweise stehen in README.md." >&2
    exit 1
fi
mkdir -p dist
out=$(mktemp -d "$PWD/dist/restore.XXXXXXXX")
export MIC_REMOTE_APP="$out/Mic Remote.app"
export TINYASR_DIR="$PWD/TinyASR"
mkdir -p "$MIC_REMOTE_APP/Contents/Resources"
cp MicBridge/Resources/MicRemote/Info.plist "$MIC_REMOTE_APP/Contents/"
cp assets/AppIcon.icns "$MIC_REMOTE_APP/Contents/Resources/"
./MicBridge/build-remote.sh
codesign --verify --deep --strict "$MIC_REMOTE_APP"
echo "Fertig. Die App liegt unter $MIC_REMOTE_APP"
