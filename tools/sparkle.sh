# Paneless – shared Sparkle settings for build.command, release.command and sparkle-keys.command.
# Downloads the pinned Sparkle release once into vendor/ and checks its SHA-256 before use.
SPARKLE_VERSION="2.10.1"
SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
SPARKLE_DIR="vendor/Sparkle-$SPARKLE_VERSION"
SPARKLE_FEED="https://raw.githubusercontent.com/0xUP3K0/paneless/main/appcast.xml"

fetch_sparkle() {
  [ -d "$SPARKLE_DIR/Sparkle.framework" ] && return 0
  echo "==> Downloading Sparkle $SPARKLE_VERSION (one-time) …"
  mkdir -p vendor
  local tmp="vendor/Sparkle-$SPARKLE_VERSION.tar.xz"
  curl -fsSL -o "$tmp" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
  local got
  got="$(shasum -a 256 "$tmp" | awk '{print $1}')"
  if [ "$got" != "$SPARKLE_SHA256" ]; then
    echo "Sparkle download does not match the expected checksum – refusing to use it."
    echo "  expected $SPARKLE_SHA256"
    echo "  got      $got"
    rm -f "$tmp"
    return 1
  fi
  mkdir -p "$SPARKLE_DIR"
  tar -xJf "$tmp" -C "$SPARKLE_DIR"
  rm -f "$tmp"
}
