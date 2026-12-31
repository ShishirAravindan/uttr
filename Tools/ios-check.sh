#!/bin/bash
# Runs the iPhone app in a simulated iPhone SE (3rd generation): the real speech model on a
# spoken sentence, then screenshots. The Simulator has no Neural Engine and no usable
# microphone, so this says nothing about speed, memory or recording on a phone.
#
# Usage: Tools/ios-check.sh APP OUTPUT_DIRECTORY
set -euo pipefail

APP=${1:?app}
OUT=${2:?output directory}
ID=io.github.Rakk301.uttr.ios
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd) # The app opens files here from its own working directory.

RUNTIME=$(xcrun simctl list runtimes -j | /usr/bin/python3 -c '
import json, sys
print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"][-1])')
DEVICE=$(xcrun simctl create uttr-check com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation "$RUNTIME")
trap 'xcrun simctl delete "$DEVICE"' EXIT
echo "$RUNTIME"
xcrun simctl boot "$DEVICE"
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl privacy "$DEVICE" grant microphone "$ID"

shot() {
    local name=$1; shift
    xcrun simctl launch --terminate-running-process "$DEVICE" "$ID" "$@" >/dev/null
    sleep 5
    xcrun simctl io "$DEVICE" screenshot "$OUT/$name.png" >/dev/null 2>&1
}

shot setup
for first in 0 2 4 5; do shot "keyboards-$first" -keyboards "$first"; done
xcrun simctl ui "$DEVICE" appearance dark
shot setup-dark
shot keyboards-dark -keyboards 1
xcrun simctl ui "$DEVICE" appearance light

# The Back Tap action, pressed twice. The Simulator doesn't enforce iOS's background rules.
xcrun simctl launch --terminate-running-process --console-pty "$DEVICE" "$ID" -dictate > "$OUT/dictate.log" 2>&1 &
sleep 20
xcrun simctl io "$DEVICE" screenshot "$OUT/back-tap.png" >/dev/null 2>&1
grep -A9 UTTR-CHECK "$OUT/dictate.log"

# The real keyboard in the real app. Without Full Access, which only a person can grant.
xcrun simctl spawn "$DEVICE" defaults write -g AppleKeyboards -array "$ID.keyboard" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl shutdown "$DEVICE"
xcrun simctl boot "$DEVICE"
xcrun simctl bootstatus "$DEVICE" >/dev/null
shot keyboard-live -try
sleep 5
xcrun simctl io "$DEVICE" screenshot "$OUT/keyboard-live.png" >/dev/null 2>&1

say -o "$OUT/spoken.wav" --data-format=LEI16@16000 "Let's move the review to Thursday, and I'll bring the numbers."
xcrun simctl launch --terminate-running-process --console-pty "$DEVICE" "$ID" -transcribe "$OUT/spoken.wav" \
    | tee "$OUT/transcription.log" | grep UTTR-CHECK
grep -qi "review to thursday" "$OUT/transcription.log"
