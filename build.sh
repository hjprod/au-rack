#!/bin/bash
# Build AU Rack (standalone Audio Unit host) — usage: ./build.sh [install]
set -euo pipefail
cd "$(dirname "$0")"

APP="build/AU Rack.app"
# Universal binary (Apple Silicon + Intel) by default; ARCHS="arm64" ./build.sh for a single slice.
ARCHS="${ARCHS:-arm64 x86_64}"

echo "→ Compiling ($ARCHS)…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
TMP="$(mktemp -d)"
SLICES=()
for A in $ARCHS; do
  # Intel slice targets macOS 12.3: recent Command Line Tools no longer ship the x86_64
  # Swift back-deployment library needed below 12.3 (Swift 5.6 runtime).
  # From 12.3 the OS already has that runtime, so the compatibility library is switched off.
  if [[ "$A" == "x86_64" ]]; then MIN=12.3; EXTRA=(-runtime-compatibility-version none); else MIN=12.0; EXTRA=(); fi
  echo "  · $A (macOS $MIN+)"
  if swiftc -O -swift-version 5 \
    -target "$A-apple-macos$MIN" ${EXTRA[@]+"${EXTRA[@]}"} \
    Sources/*.swift \
    -o "$TMP/AURack-$A" \
    -framework AppKit -framework AVFoundation -framework AudioToolbox \
    -framework CoreAudio -framework CoreAudioKit -framework CoreMIDI \
    -framework UniformTypeIdentifiers; then
    SLICES+=("$TMP/AURack-$A")
  elif [[ "$A" == "x86_64" && "${ARCHS_STRICT:-0}" != "1" ]]; then
    # Apple keeps removing Intel support from its tools: never let the Intel slice block the build.
    echo "  ⚠︎ Intel (x86_64) slice failed — building for Apple Silicon only (ARCHS_STRICT=1 to stop here)."
  else
    exit 1
  fi
done
[[ ${#SLICES[@]} -gt 0 ]] || { echo "No architecture built."; exit 1; }
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/AURack"
rm -rf "$TMP"
echo "  → $(lipo -archs "$APP/Contents/MacOS/AURack")"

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
