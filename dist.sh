#!/bin/bash
# Builds AU Rack and packages it as a drag-to-Applications disk image.
# Usage: ./dist.sh   →  build/AU-Rack.dmg (no version in the name: the release link
# releases/latest/download/AU-Rack.dmg then always gives the latest version)
# The window layout is written by dmgbuild (installed automatically with pip, user scope).
set -euo pipefail
cd "$(dirname "$0")"

bash ./build.sh

VER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
DMG="build/AU-Rack.dmg"

if ! python3 -c "import dmgbuild" 2>/dev/null; then
  echo "→ Installing dmgbuild (one time)…"
  python3 -m pip install --user --quiet --disable-pip-version-check dmgbuild
fi

echo "→ Building disk image…"
hdiutil detach "/Volumes/AU Rack" -quiet 2>/dev/null || true
rm -f "$DMG"
python3 - "$DMG" <<'PY'
import sys, dmgbuild
dmgbuild.build_dmg(sys.argv[1], "AU Rack",
                   settings_file="Resources/dmg_settings.py",
                   defines={"app": "build/AU Rack.app",
                            "background": "Resources/dmg_background.png"})
PY
echo "✓ $DMG (AU Rack $VER)"
