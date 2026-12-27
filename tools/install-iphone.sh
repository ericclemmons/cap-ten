#!/bin/bash
# Builds Cap Ten and installs it on the one iPhone plugged into this Mac.
# Needs Xcode (signed in to an Apple account) and XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/env.sh
[ -n "$CAPTEN_TEAM" ] || { echo "No Apple team found. In Xcode > Settings > Accounts, sign in and create an Apple Development certificate, or set CAPTEN_TEAM."; exit 1; }
command -v xcodegen >/dev/null || { echo "Run: brew install xcodegen"; exit 1; }
J=$(mktemp); xcrun devicectl list devices --json-output "$J" >/dev/null
IDS=$(/usr/bin/python3 -I - "$J" <<'P'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    h, c = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if h.get("reality") != "simulated" and h.get("deviceType") == "iPhone" and c.get("transportType") == "wired":
        print(h["udid"])
P
)
[ "$(printf '%s' "$IDS" | grep -c .)" = 1 ] || { echo "Plug in exactly one iPhone, unlock it and tap Trust. Found: ${IDS:-none}"; exit 1; }
xcodegen generate -q
echo "Building $CAPTEN_ID for team $CAPTEN_TEAM"
xcodebuild -project CapTen.xcodeproj -scheme CapTen -destination "id=$IDS" -derivedDataPath build/dd \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build | grep -E "error:|BUILD"
xcrun devicectl device install app --device "$IDS" "build/dd/Build/Products/Debug-iphoneos/Cap Ten.app"
xcrun devicectl device process launch --device "$IDS" "$CAPTEN_ID" || echo "Installed. Open Cap Ten on the phone."
