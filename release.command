#!/bin/bash
# Paneless – creates a universal (Apple Silicon + Intel) release zip in ./dist for GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
RELEASE=1 ./build.command

mkdir -p dist
ZIP="dist/Paneless-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "build/Paneless.app" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"

echo
echo "RELEASE OK → $ZIP"
echo "Upload it on GitHub: Releases → Draft a new release → tag v$VERSION → attach the zip."
open dist
