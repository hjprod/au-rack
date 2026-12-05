#!/bin/bash
# Build AU Rack (standalone Audio Unit host) — usage: ./build.sh [install]
set -euo pipefail
cd "$(dirname "$0")"

ARCH="$(uname -m)"
APP="build/AU Rack.app"

echo "→ Compiling ($ARCH)…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 \
  -target "$ARCH-apple-macos12.0" \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/AURack" \
  -framework AppKit -framework AVFoundation -framework AudioToolbox \
  -framework CoreAudio -framework CoreAudioKit -framework CoreMIDI \
  -framework UniformTypeIdentifiers

cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# Icon: generated with Apple's tools from the 1024 px PNG
if [[ -f Resources/icon_1024.png ]] && command -v iconutil >/dev/null; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2)); sips -z $d $d Resources/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
else
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

echo "→ Ad-hoc signing…"
codesign --force --deep --sign - "$APP"

if [[ "${1:-}" == "install" ]]; then
  echo "→ Installing into /Applications…"
  rm -rf "/Applications/AU Rack.app"
  cp -R "$APP" "/Applications/"
  touch "/Applications/AU Rack.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/AU Rack.app" || true
  qlmanage -r >/dev/null 2>&1 || true; qlmanage -r cache >/dev/null 2>&1 || true   # forget old session previews
  echo "✓ /Applications/AU Rack.app"
else
  echo "✓ $APP  (run: open \"$APP\")"
fi
