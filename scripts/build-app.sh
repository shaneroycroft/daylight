#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Daylight

APP="build/Daylight.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Daylight "$APP/Contents/MacOS/Daylight"
cp Info.plist "$APP/Contents/Info.plist"
if [[ -f resources/AppIcon.icns ]]; then
  cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - "$APP"
echo "Built $APP"
