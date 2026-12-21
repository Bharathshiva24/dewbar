#!/bin/bash
# Dewbar for macOS. Builds the app on your Mac and starts it.
# Run:  curl -fsSL https://raw.githubusercontent.com/Bharathshiva24/dewbar/main/install.sh | bash
#
# No password, nothing system-wide. It writes ~/Applications/Dewbar.app and opens it.

set -euo pipefail

BRANCH="${DEWBAR_BRANCH:-main}"      # set DEWBAR_BRANCH to try a version before it is released
RAW="https://raw.githubusercontent.com/Bharathshiva24/dewbar/$BRANCH"
APP="$HOME/Applications/Dewbar.app"

if [ "$(uname)" != "Darwin" ]; then echo "Dewbar only runs on macOS."; exit 1; fi
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 13 ]; then echo "Dewbar needs macOS 13 or later."; exit 1; fi

echo ""
echo "  Dewbar"
echo ""

# The Swift compiler comes with Apple's free command line tools.
# xcode-select is asked first, because xcrun opens a dialog when they are missing.
has_swift() { xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1; }
if ! has_swift; then
  echo "  Your Mac needs Apple's free command line tools first."
  echo "  Click Install in the window that opens. This continues by itself afterwards."
  echo "  (Press Control-C to stop.)"
  xcode-select --install || true
  until has_swift; do sleep 5; done
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Use the source next to this script if there is one, otherwise download it.
SELF="${BASH_SOURCE[0]:-}"
if [ -n "$SELF" ] && [ -f "$(dirname "$SELF")/main.swift" ]; then
  cp "$(dirname "$SELF")/main.swift" "$(dirname "$SELF")/icon.png" "$TMP/"
else
  curl -fsSL "$RAW/main.swift" -o "$TMP/main.swift"
  curl -fsSL "$RAW/icon.png" -o "$TMP/icon.png"
fi

echo "  Building (about a minute)..."
NEW="$TMP/Dewbar.app"
mkdir -p "$NEW/Contents/MacOS"
if ! xcrun swiftc -O -swift-version 5 "$TMP/main.swift" -o "$NEW/Contents/MacOS/Dewbar" >"$TMP/build.log" 2>&1; then
  cp "$TMP/build.log" "$HOME/dewbar-build.log"
  echo ""
  echo "  The build failed. Please share these lines:"
  grep "error:" "$TMP/build.log" | head -15 | sed 's/^/    /' || true
  echo "  Full log: ~/dewbar-build.log"
  exit 1
fi

# App icon, in the sizes macOS wants.
mkdir -p "$NEW/Contents/Resources" "$TMP/Dewbar.iconset"
for S in 16 32 128 256 512; do
  sips -z $S $S "$TMP/icon.png" --out "$TMP/Dewbar.iconset/icon_${S}x${S}.png" >/dev/null
  sips -z $((S * 2)) $((S * 2)) "$TMP/icon.png" --out "$TMP/Dewbar.iconset/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/Dewbar.iconset" -o "$NEW/Contents/Resources/Dewbar.icns"

cat > "$NEW/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Dewbar</string>
  <key>CFBundleDisplayName</key><string>Dewbar</string>
  <key>CFBundleIdentifier</key><string>app.dewbar</string>
  <key>CFBundleIconFile</key><string>Dewbar</string>
  <key>CFBundleExecutable</key><string>Dewbar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.3</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Dewbar shows the song or video you are playing. In a browser it only looks for tabs on music and video sites.</string>
  <key>NSCalendarsUsageDescription</key><string>Dewbar shows your next event when you hover the clock. It stays on your Mac.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Dewbar shows your next event when you hover the clock. It stays on your Mac.</string>
  <key>NSLocationUsageDescription</key><string>Dewbar shows the name of your Wi-Fi network and the local weather. Only your rough area is sent, to the weather service Open-Meteo.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Dewbar shows the name of your Wi-Fi network and the local weather. Only your rough area is sent, to the weather service Open-Meteo.</string>
</dict>
</plist>
PLIST
# Local signature, so macOS can remember the permissions you give it.
codesign --force --sign - "$NEW"

# Replace an older copy, then start.
pkill -x Dewbar || true
sleep 1
mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$NEW" "$APP"
open "$APP"
sleep 2

if pgrep -x Dewbar >/dev/null; then
  echo "  Done. Dewbar is running."
  echo "  Its window is open. Allow Dewbar under Accessibility, then hover the Wi-Fi,"
  echo "  battery, play or clock icon in your menu bar. If Dewbar is already in that list,"
  echo "  switch it off and on again."
  echo ""
else
  echo "  Dewbar was built but did not stay open. To see why, run:"
  echo "    \"$APP/Contents/MacOS/Dewbar\""
  exit 1
fi
