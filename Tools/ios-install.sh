#!/bin/bash
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: Tools/ios-install.sh [--team TEAM_ID] [--device NAME_OR_UDID]

Builds uttr for iPhone and installs it on the phone connected to this Mac.

  --team TEAM_ID   Sign with this Apple team. Default: the project's.
  --device ID      The phone's name or identifier. Default: the only one connected.

Needs Xcode signed in to an Apple account (Settings → Apple Accounts), and
Developer Mode on the phone (Settings → Privacy & Security).
USAGE
}

TEAM=()
DEVICE=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --team) TEAM=("DEVELOPMENT_TEAM=${2:?--team needs a team ID}"); shift 2 ;;
        --device) DEVICE=${2:?--device needs a name or identifier}; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

cd "$(dirname "$0")/.."
WORK=$(mktemp -d "${TMPDIR:-/tmp}/uttr-ios.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

if [ -z "$DEVICE" ]; then
    xcrun devicectl list devices --json-output "$WORK/devices.json" >/dev/null
    FOUND=$(/usr/bin/python3 - "$WORK/devices.json" <<'PYTHON'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    if d.get("hardwareProperties", {}).get("deviceType") == "iPhone" \
       and d.get("connectionProperties", {}).get("tunnelState") != "unavailable":
        print(d["identifier"] + "\t" + d["deviceProperties"]["name"])
PYTHON
)
    case $(printf '%s' "$FOUND" | grep -c . || true) in
        0) echo "No iPhone found. Connect it by USB, unlock it, and tap Trust." >&2; exit 1 ;;
        1) DEVICE=${FOUND%%$'\t'*}; echo "Installing on ${FOUND#*$'\t'}" ;;
        *) echo "More than one iPhone. Choose with --device:" >&2; echo "$FOUND" >&2; exit 1 ;;
    esac
fi

# Release: a Debug build runs the speech decoder many times slower.
DERIVED="${UTTR_IOS_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/uttr-ios}"
LOG="$WORK/build.log"
echo "Building (the first build also fetches packages)"
if ! xcodebuild -project uttr.xcodeproj -scheme "uttr iOS" -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates ${TEAM[@]+"${TEAM[@]}"} build >"$LOG" 2>&1; then
    grep -E "error:" "$LOG" | sort -u | head -20 >&2 || tail -20 "$LOG" >&2
    exit 1
fi

xcrun devicectl device install app --device "$DEVICE" "$DERIVED/Build/Products/Release-iphoneos/uttr iOS.app" >/dev/null
echo "Installed. Open uttr on the phone and follow the steps there."
