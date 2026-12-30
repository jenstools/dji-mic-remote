#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
./MicBridge/check-remote.sh
gzip -t TinyASR/models/fr-de.tzf.gz TinyASR/models/silero_vad.onnx.gz
