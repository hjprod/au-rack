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
ICONSET_ROOT=""
trap 'rm -rf "$TMP" ${ICONSET_ROOT:+"$ICONSET_ROOT"}' EXIT   # temp files removed even if a step fails
SLICES=()
for A in $ARCHS; do
  # Minimum macOS: 11.0 by default (MIN_MACOS=12.0 ./build.sh to change it).
  # Below 12.3 the Intel slice needs Apple's Swift back-deployment library, shipped with Xcode
  # but not with the bare Command Line Tools. Without it, the Intel slice falls back to 12.3.
  MIN="${MIN_MACOS:-11.0}"; EXTRA=()
  if [[ "$A" == "x86_64" ]] && ! ls "$(dirname "$(xcrun -f swiftc)")"/../lib/swift*/macosx/libswiftCompatibility56.a >/dev/null 2>&1; then
    MIN=12.3; EXTRA=(-runtime-compatibility-version none)
    echo "  ⚠︎ No Swift back-deployment library (install Xcode): Intel slice limited to macOS 12.3+."
  fi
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
  ICONSET_ROOT="$(mktemp -d)"; ICONSET="$ICONSET_ROOT/AppIcon.iconset"; mkdir -p "$ICONSET"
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
