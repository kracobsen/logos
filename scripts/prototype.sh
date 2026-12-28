#!/bin/bash
# PROTOTYPE, throwaway: builds the card screen prototype and launches it in the iPhone Simulator, signed in to the
# offline fixture Library with made-up Books on the cards. Nothing is written or sent.
# Usage: scripts/prototype.sh [A|B|C|D]
set -euo pipefail

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DEVICE="${DEVICE:-iPhone 18 Pro}"
DERIVED_DATA="${DERIVED_DATA:-.build/DerivedData}"
BUNDLE_ID=no.kracobsen.logos

xcodebuild build -project Logos.xcodeproj -scheme Logos -configuration Debug \
    -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath "$DERIVED_DATA" \
    -disableAutomaticPackageResolution -quiet

UDID="$(xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys
name = sys.argv[1]
found = [d for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["name"] == name]
found.sort(key=lambda d: d["state"] != "Booted")
print(found[0]["udid"])' "$DEVICE")"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
open -a Simulator 2>/dev/null || open "$DEVELOPER_DIR/../Applications/DeviceHub.app" 2>/dev/null || true
xcrun simctl install "$UDID" "$DERIVED_DATA/Build/Products/Debug-iphonesimulator/Logos.app"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
SIMCTL_CHILD_LOGOS_TEST_LAUNCH=library940 SIMCTL_CHILD_PROTOTYPE_VARIANT="${1:-D}" \
    xcrun simctl launch "$UDID" "$BUNDLE_ID"
