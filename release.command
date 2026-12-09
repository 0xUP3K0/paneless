#!/bin/bash
# Paneless – builds a universal (Apple Silicon + Intel) release and packages it as a
# drag-to-Applications disk image (dist/Paneless-<version>.dmg) for GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
VOL="Paneless"
source tools/sparkle.sh
if [ -z "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' Info.plist 2>/dev/null)" ]; then
  echo "No update key in Info.plist yet – double-click tools/sparkle-keys.command once first."
  exit 1
fi
RELEASE=1 ./build.command

echo "==> Packaging disk image …"
STAGE="build/dmg"
# Built outside your home folder: Finder stores the image's path in the window layout
# (.DS_Store), and a path under /Users/<name> would reveal your account name.
WORK="$(mktemp -d /tmp/paneless-dmg.XXXXXX)"
RW="$WORK/Paneless-rw.dmg"
DMG="dist/Paneless-$VERSION.dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE/.background" dist
cp -R "build/Paneless.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
tiffutil -cathidpicheck Assets/dmg-background.png Assets/dmg-background@2x.png \
  -out "$STAGE/.background/background.tiff" >/dev/null

hdiutil detach "/Volumes/$VOL" -quiet 2>/dev/null || true
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
sleep 1

# Window layout: background, icon positions, no toolbar. Needs "Terminal → control Finder" once.
if ! osascript <<EOF
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 520}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Paneless.app" of container window to {170, 208}
    set position of item "Applications" of container window to {490, 208}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
then
  echo "WARNING: couldn't style the disk image window (allow Terminal to control Finder in"
  echo "         System Settings → Privacy & Security → Automation). The DMG still works."
fi

sync
hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet
rm -f "$DMG"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
rm -rf "$WORK"

echo "==> Checking the disk image for personal paths …"
CHECK="$(mktemp -d /tmp/paneless-check.XXXXXX)"
hdiutil attach -readonly -nobrowse -noverify -mountpoint "$CHECK/mnt" "$DMG" -quiet
LEAKS="$(grep -r -a -l -F -e "$HOME" -e ":Users:$USER:" "$CHECK/mnt" 2>/dev/null || true)"
hdiutil detach "$CHECK/mnt" -quiet || hdiutil detach "$CHECK/mnt" -force -quiet
rm -rf "$CHECK"
if [ -n "$LEAKS" ]; then
  echo "RELEASE FAILED: the disk image contains your home folder path in:"
  echo "$LEAKS" | sed "s#$CHECK/mnt#  (dmg)#"
  rm -f "$DMG"
  exit 1
fi
echo "No personal paths found."
shasum -a 256 "$DMG" | tee "$DMG.sha256"

echo "==> Signing the update and adding it to appcast.xml …"
SIGNATURE="$("$SPARKLE_DIR/bin/sign_update" -p "$DMG")"
LENGTH="$(stat -f%z "$DMG")"
URL="https://github.com/0xUP3K0/paneless/releases/download/v$VERSION/Paneless-$VERSION.dmg"
python3 tools/appcast.py "$VERSION" "$BUILD_NUMBER" "$MIN_OS" "$URL" "$LENGTH" "$SIGNATURE"

echo
echo "RELEASE OK → $DMG"
echo "Next: create release v$VERSION on GitHub with this DMG, THEN run push.command –"
echo "pushing appcast.xml is what makes the update appear in everyone's Paneless."
open dist
