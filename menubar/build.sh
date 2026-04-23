#!/usr/bin/env bash
# Build the DriveWare menu bar app into a .app bundle.
# Output: menubar/build/DriveWare.app
# Usage: ./build.sh [--install]   (--install copies to /Applications)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="$HERE/build"
APP="$BUILD/DriveWare.app"
EXE_NAME="DriveWareMenuBar"

command -v swiftc >/dev/null 2>&1 || { echo "!! swiftc not found. Install Xcode Command Line Tools: xcode-select --install"; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$HERE/Info.plist" "$APP/Contents/Info.plist"

echo "==> Compiling Swift…"
swiftc \
  -O \
  -target arm64-apple-macosx13.0 \
  -framework AppKit \
  -framework Foundation \
  -o "$APP/Contents/MacOS/$EXE_NAME" \
  "$HERE/DriveWareMenuBar.swift"

# Make a basic icon (no .icns dependency — fine for dev). Skip if iconutil missing.
if command -v iconutil >/dev/null 2>&1; then
  ICONSET="$BUILD/icon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  # Generate placeholder PNGs from a simple system icon if sips is available
  : # noop — keep build dependency-free
fi

echo "==> Bundle: $APP"
ls -lh "$APP/Contents/MacOS/$EXE_NAME"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/DriveWare.app"
  cp -R "$APP" "/Applications/DriveWare.app"
  echo "==> Installed to /Applications/DriveWare.app"
fi

echo ""
echo "Run with:  open \"$APP\""
echo "First launch: macOS Gatekeeper will block the unsigned binary."
echo "  Right-click DriveWare.app → Open → Open (one-time bypass)"
echo "  OR: System Settings → Privacy & Security → 'Open Anyway' button"
