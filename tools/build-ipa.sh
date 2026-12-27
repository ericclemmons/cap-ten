#!/bin/bash
# Builds an unsigned iPhone app for sideloading tools, which sign it with your own Apple account.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/env.sh
xcodegen generate -q
xcodebuild -project CapTen.xcodeproj -scheme CapTen -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/ipa CODE_SIGNING_ALLOWED=NO build | grep -E "error:|BUILD"
rm -rf build/Payload build/Cap-Ten-unsigned.ipa; mkdir build/Payload
cp -R "build/ipa/Build/Products/Release-iphoneos/Cap Ten.app" build/Payload/
(cd build && zip -qry Cap-Ten-unsigned.ipa Payload)
echo "Built $PWD/build/Cap-Ten-unsigned.ipa"
