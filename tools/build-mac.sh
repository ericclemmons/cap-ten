#!/bin/bash
# Builds the Mac app with the compiler alone. Set CODESIGN_IDENTITY="Developer ID Application" for a release.
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/env.sh
OUT=build/mac; APP="$OUT/Cap Ten.app"; BIN="$APP/Contents/MacOS/CapTen"
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SDK=$(xcrun --sdk macosx --show-sdk-path)
for ARCH in arm64 x86_64; do
  M="$OUT/$ARCH"; T=$ARCH-apple-macos14.0; mkdir -p "$M"
  swiftc -sdk "$SDK" -target $T -O -parse-as-library -emit-library -static -emit-module -module-name CapCore \
    -emit-module-path "$M/CapCore.swiftmodule" -o "$M/libCapCore.a" Core/Sources/CapCore/*.swift
  swiftc -sdk "$SDK" -target $T -O -parse-as-library -swift-version 5 -I "$M" -L "$M" -lCapCore \
    -module-name CapTen -o "$M/CapTen" App/*.swift Shared/*.swift
done
lipo -create "$OUT/arm64/CapTen" "$OUT/x86_64/CapTen" -output "$BIN"
I="$OUT/icon.iconset"; mkdir -p "$I"
for S in 16 32 128 256 512; do
  sips -z $S $S App/Assets.xcassets/AppIcon.appiconset/icon.png --out "$I/icon_${S}x$S.png" >/dev/null
  sips -z $((S*2)) $((S*2)) App/Assets.xcassets/AppIcon.appiconset/icon.png --out "$I/icon_${S}x$S@2x.png" >/dev/null
done
iconutil -c icns "$I" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$CAPTEN_ID</string>
<key>CFBundleName</key><string>Cap Ten</string>
<key>CFBundleExecutable</key><string>CapTen</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$CAPTEN_VERSION</string>
<key>CFBundleVersion</key><string>$CAPTEN_VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Cap Ten uses Bluetooth to find your cap and run your 10-minute session.</string>
</dict></plist>
P
if [ -n "${CODESIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP"
else
  # A real signing identity keeps the Bluetooth permission across rebuilds.
  ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
  codesign --force --sign "${ID:--}" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $PWD/$APP"
