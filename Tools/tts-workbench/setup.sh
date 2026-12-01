#!/bin/bash
# Builds fluidaudiocli for the TTS workbench, outside uttr's Xcode project.
# Usage: Tools/tts-workbench/setup.sh [FluidAudio tag, default v0.18.5]
set -euo pipefail

TAG="${1:-v0.18.5}"
DIR="$(cd "$(dirname "$0")" && pwd)/.fluidaudio"
SRC="$DIR/FluidAudio"

mkdir -p "$DIR"
if [ -d "$SRC/.git" ]; then
    git -C "$SRC" fetch --depth 1 origin tag "$TAG"
    git -C "$SRC" checkout -q "$TAG"
else
    git clone --depth 1 --branch "$TAG" https://github.com/FluidInference/FluidAudio.git "$SRC"
fi

# FluidAudio pulls a public binary artifact from GitHub; skip the keychain so
# SwiftPM never asks for stored github.com credentials it does not need.
swift build -c release --disable-keychain --package-path "$SRC" --product fluidaudiocli
echo "Built $SRC/.build/release/fluidaudiocli ($TAG)"
echo "Start the workbench: python3 $(dirname "$0")/server.py"
