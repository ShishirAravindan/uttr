#!/bin/bash
# Builds fluidaudiocli and the warm helper for the TTS workbench, outside
# uttr's Xcode project.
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

# The warm helper links the same checkout. It needs macOS 15 (Chatterbox Nano);
# on older systems the workbench runs without it.
HELPER="$(cd "$(dirname "$0")" && pwd)/helper"
if swift build -c release --disable-keychain --package-path "$HELPER"; then
    echo "Built $HELPER/.build/release/tts-helper"
else
    echo "The warm helper didn't build; Benchmark's warm runner stays unavailable." >&2
fi
echo "Start the workbench: uv run $(dirname "$0")/server.py"
