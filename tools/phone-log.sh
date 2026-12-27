#!/bin/bash
# Prints the cap log from a plugged-in phone. Usage: tools/phone-log.sh <udid>
. "$(dirname "$0")/env.sh"
D=$(mktemp -d); xcrun devicectl device copy from --device "$1" --domain-type appDataContainer --domain-identifier "$CAPTEN_ID" \
  --source "Library/Application Support/CapTen/cap.log" --destination "$D/cap.log" >"$D/out" 2>&1 && cat "$D/cap.log" || cat "$D/out"
