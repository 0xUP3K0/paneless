#!/bin/bash
# Paneless – one-time setup for signed updates (Sparkle).
# Creates the update signing key in your login keychain (or reuses an existing one) and writes
# the matching public key into Info.plist. The private key never leaves your keychain.
cd "$(dirname "$0")/.." || exit 1
set -o pipefail
source tools/sparkle.sh
{
  echo "==> Paneless update key setup"
  fetch_sparkle || { echo "SETUP FAILED"; exit 1; }
  BIN="$SPARKLE_DIR/bin"
  if ! PUB="$("$BIN/generate_keys" -p 2>/dev/null)" || [ -z "$PUB" ]; then
    echo "==> Creating a new signing key in your login keychain …"
    "$BIN/generate_keys" >/dev/null || { echo "SETUP FAILED: generate_keys"; exit 1; }
    PUB="$("$BIN/generate_keys" -p)"
  else
    echo "==> Using the existing signing key from your login keychain."
  fi
  /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $PUB" Info.plist 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $PUB" Info.plist
  echo "Public key (in Info.plist): $PUB"
  echo
  echo "IMPORTANT – back up the private key once (it can't be recovered):"
  echo "  $BIN/generate_keys -x ~/Desktop/paneless-update-key.txt"
  echo "  → put the file's content into your password manager, then delete the file."
  echo "SETUP OK"
} 2>&1 | tee sparkle-keys.log
echo
read -n 1 -s -r -p "Press any key to close."
