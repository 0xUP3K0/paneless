#!/bin/bash
# Paneless – builds the app from source, installs it to ~/Applications and launches it.
# Double-click in Finder, or run ./build.command in Terminal.
#   RELEASE=1 ./build.command   → universal build (Apple Silicon + Intel), no install (used by release.command)
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1
trap 'echo "BUILD FAILED"' ERR

APP_NAME="Paneless"
APP="$APP_NAME.app"
EXEC="Paneless"
BUNDLE_ID="io.github.up3k0.paneless"
DEST="$HOME/Applications"
IDENTITY="Paneless Code Signing"
# A small keychain used only for signing this app. It has its own fixed password, so building
# never asks for your login/keychain password. It contains nothing but this self-made certificate.
SIGN_KC="$HOME/Library/Keychains/paneless-signing.keychain-db"
SIGN_KC_PASS="paneless-build"
RELEASE="${RELEASE:-0}"
MIN_MACOS="14.0"

echo "macOS $(sw_vers -productVersion) · $(swiftc --version 2>&1 | head -1 || true)"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc missing – install the Xcode Command Line Tools first:  xcode-select --install"
  exit 1
fi

source tools/sparkle.sh
fetch_sparkle
FRAMEWORKS=(-framework Cocoa -framework Carbon -framework ServiceManagement -framework SwiftUI -framework ScreenCaptureKit
            -F "$SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)

echo "==> Compiling …"
rm -rf build
mkdir -p "build/$APP/Contents/MacOS" "build/$APP/Contents/Resources" "build/$APP/Contents/Frameworks"
if [ "$RELEASE" = 1 ]; then
  for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$ARCH-apple-macos$MIN_MACOS" "${FRAMEWORKS[@]}" \
      -o "build/$EXEC-$ARCH" Sources/*.swift
  done
  lipo -create -output "build/$APP/Contents/MacOS/$EXEC" "build/$EXEC-arm64" "build/$EXEC-x86_64"
else
  swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos$MIN_MACOS" "${FRAMEWORKS[@]}" \
    -o "build/$APP/Contents/MacOS/$EXEC" Sources/*.swift
fi
cp Info.plist "build/$APP/Contents/Info.plist"
# Sparkle stays as shipped, with its own signature (ditto keeps the framework's symlinks intact).
ditto "$SPARKLE_DIR/Sparkle.framework" "build/$APP/Contents/Frameworks/Sparkle.framework"
iconutil -c icns AppIcon.iconset -o "build/$APP/Contents/Resources/AppIcon.icns"

# --- Stable signature: macOS ties permissions to it, so they survive rebuilds/updates ---
kc_has_identity() { security find-certificate -c "$IDENTITY" "$SIGN_KC" >/dev/null 2>&1; }

if [ ! -f "$SIGN_KC" ] || ! kc_has_identity; then
  echo "==> Creating a local signing certificate in its own keychain (one-time, no password needed) …"
  [ -f "$SIGN_KC" ] && security delete-keychain "$SIGN_KC" 2>/dev/null || true
  security create-keychain -p "$SIGN_KC_PASS" "$SIGN_KC"
  security set-keychain-settings "$SIGN_KC"          # never auto-lock
  security unlock-keychain -p "$SIGN_KC_PASS" "$SIGN_KC"
  TMPD="$(mktemp -d)"
  cat > "$TMPD/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $IDENTITY
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMPD/cert.cnf" \
    -keyout "$TMPD/key.pem" -out "$TMPD/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$TMPD/key.pem" -in "$TMPD/cert.pem" -name "$IDENTITY" \
    -out "$TMPD/id.p12" -passout pass:paneless
  security import "$TMPD/id.p12" -k "$SIGN_KC" -P paneless -T /usr/bin/codesign
  # Allow codesign to use the key without any prompt.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$SIGN_KC_PASS" "$SIGN_KC" >/dev/null
  rm -rf "$TMPD"
fi

# codesign only looks in keychains on the user's search list – make sure ours is on it.
if ! security list-keychains -d user 2>/dev/null | grep "paneless-signing" >/dev/null; then
  KCS=()
  while IFS= read -r line; do
    line="${line//\"/}"; line="$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [ -n "$line" ] && KCS+=("$line")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s ${KCS[@]+"${KCS[@]}"} "$SIGN_KC"
fi
security unlock-keychain -p "$SIGN_KC_PASS" "$SIGN_KC"

echo "==> Signing with \"$IDENTITY\" …"
SIGNED=0
if codesign --force --keychain "$SIGN_KC" --identifier "$BUNDLE_ID" --sign "$IDENTITY" "build/$APP" 2>build/sign.err; then
  SIGNED=1
else
  cat build/sign.err
  echo "--- diagnostics ---"
  security list-keychains -d user || true
  security find-identity -p codesigning "$SIGN_KC" || true
fi
LEAF=""
if [ "$SIGNED" = 1 ]; then
  LEAF="$(codesign -dr - "build/$APP" 2>&1 | sed -n 's/.*certificate leaf = H"\([0-9a-f]*\)".*/\1/p')"
  echo "SIGNING: stable (certificate $LEAF)"
else
  echo "SIGNING: WARNING – fell back to ad-hoc; permissions will reset on every build."
  codesign --force --sign - "build/$APP"
fi

if [ "$RELEASE" = 1 ]; then
  echo "BUILD OK (release build in ./build)"
  exit 0
fi

echo "==> Installing to $DEST …"
# Quit a running copy and replace it.
pkill -x "$EXEC" 2>/dev/null || true
sleep 0.5
mkdir -p "$DEST"
rm -rf "$DEST/$APP"
cp -R "build/$APP" "$DEST/"
touch "$DEST/$APP"   # refresh Finder/Dock icon

# When the signing certificate changes, clear stale permission entries once,
# so macOS asks fresh and then remembers it for all future builds.
STATE_FILE=".signing-state"
if [ "$SIGNED" = 1 ] && [ "$(cat "$STATE_FILE" 2>/dev/null)" != "$LEAF" ]; then
  echo "==> Signature changed – clearing old permission entries (one-time) …"
  tccutil reset Accessibility "$BUNDLE_ID" || true
  tccutil reset ScreenCapture "$BUNDLE_ID" || true
  echo "$LEAF" > "$STATE_FILE"
fi

echo "==> Launching …"
open "$DEST/$APP"
echo "BUILD OK"
