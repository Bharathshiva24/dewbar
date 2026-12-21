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
LOG="$HOME/Library/Logs/Dewbar-build.log"
mkdir -p "$HOME/Library/Logs"
OLDER=""
build() { xcrun swiftc -O -swift-version 5 "$1" -o "$NEW/Contents/MacOS/Dewbar" >"$2" 2>&1; }
if ! build "$TMP/main.swift" "$LOG"; then
  echo ""
  echo "  Version 1.3 did not build on this Mac:"
  grep "error:" "$LOG" | head -8 | sed 's/^/    /' || true
  echo "  (Everything is in ~/Library/Logs/Dewbar-build.log)"
  echo ""
  echo "  Installing version 1.2 instead..."
  OLDER="1.2"
  curl -fsSL "https://raw.githubusercontent.com/Bharathshiva24/dewbar/3890bc83a35fdd1bf19ea867483dfadd9434b625/main.swift" -o "$TMP/older.swift"
  if ! build "$TMP/older.swift" "$TMP/older.log"; then
    echo "  That did not build either. Please share the file above."
    exit 1
  fi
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
if [ -n "$OLDER" ]; then plutil -replace CFBundleShortVersionString -string "$OLDER" "$NEW/Contents/Info.plist"; fi

# Local signature, so macOS can remember the permissions you give it.
codesign --force --sign - "$NEW"

# Replace an older copy, then start.
pkill -x Dewbar || true
sleep 1
mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$NEW" "$APP"
# macOS ties the Accessibility permission to one exact build. Clear Dewbar's old entry, so you
# are asked again instead of seeing a switch that is on but does nothing. This only removes access.
tccutil reset Accessibility app.dewbar >/dev/null || true
open "$APP"
sleep 2

if pgrep -x Dewbar >/dev/null; then
  if [ -n "$OLDER" ]; then
    echo "  Done. Dewbar $OLDER is running."
  else
    echo "  Done. Dewbar 1.3 is running and its window is open."
  fi
  echo "  Last step: switch Dewbar on under Accessibility in System Settings."
  echo "  Then hover the Wi-Fi, battery, play or clock icon in your menu bar."
  echo ""
else
  echo "  Dewbar was built but did not stay open. To see why, run:"
  echo "    \"$APP/Contents/MacOS/Dewbar\""
  exit 1
fi
