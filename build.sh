#!/usr/bin/env bash
# Bygger Torpet.app. "./build.sh install" lägger den i ~/Applications och startar den.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/Torpet.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Torpet "$APP/Contents/MacOS/Torpet"

# Appikon: fotot av torpet med en väder-symbol, se Icon/make-icon.swift.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
swift Icon/make-icon.swift Icon/torpet.jpg build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>se.torpet.menubar</string>
  <key>CFBundleName</key><string>Torpet</string>
  <key>CFBundleDisplayName</key><string>Torpet</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Torpet</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>sv</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Byggde $APP"

if [ "${1:-}" = "install" ]; then
  mkdir -p "$HOME/Applications"
  pkill -x Torpet 2>/dev/null || true
  rm -rf "$HOME/Applications/Torpet.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Torpet.app"
  echo "Installerad i ~/Applications och startad"
fi
