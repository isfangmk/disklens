#!/bin/bash
# Regenerates the app icon from code:
#   Resources/icon-1024.png  (master artwork, 1024x1024)
#   Resources/AppIcon.icns   (app bundle icon, all required sizes)
#
# Requires only the Xcode Command Line Tools (swiftc, sips, iconutil).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_DIR="$ROOT/.build/icon"
ICONSET="$BUILD_DIR/AppIcon.iconset"

mkdir -p "$BUILD_DIR"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"

echo "==> Compiling scripts/make_icon.swift"
swiftc -O scripts/make_icon.swift -o "$BUILD_DIR/make_icon"

echo "==> Rendering Resources/icon-1024.png"
"$BUILD_DIR/make_icon" Resources/icon-1024.png

echo "==> Building iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/icon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Resources/icon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

echo "==> Creating Resources/AppIcon.icns"
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "==> Wrote Resources/icon-1024.png and Resources/AppIcon.icns"
