#!/bin/bash
# Builds DiskLens.app from source using only the Xcode Command Line Tools.
# No SwiftPM / Xcode IDE required.
#
#   ./scripts/build_app.sh            # build dist/DiskLens.app
#   ./scripts/build_app.sh --install  # build, then copy to /Applications
#   ./scripts/build_app.sh --dmg      # build, then also create dist/DiskLens-<version>.dmg
#   ./scripts/build_app.sh --help     # show usage
set -euo pipefail

usage() {
    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            usage
            exit 0
            ;;
        --install|--dmg) ;;
        *)
            echo "Unknown option: $arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# The version lives in the VERSION file at the repository root so that the
# app bundle, the DMG name and the release tag check all share one source.
if [ -f "$ROOT/VERSION" ]; then
    VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
else
    VERSION="1.0.0"
fi
BUILD_NUMBER="1"
APP_NAME="DiskLens"
BUNDLE_ID="com.disklens.app"
SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx13.0"

BUILD_DIR="$ROOT/.build/manual"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/$APP_NAME.app"

echo "==> SDK: $SDK"
echo "==> Target: $TARGET"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

# ---------------------------------------------------------------------------
# 1. C scan engine
# ---------------------------------------------------------------------------
echo "==> [1/5] Compiling CDiskScanner (C, -O3)"
clang -O3 -fPIC -Wall -Wextra -arch "$ARCH" -mmacosx-version-min=13.0 \
    -isysroot "$SDK" \
    -I Sources/CDiskScanner/include \
    -c Sources/CDiskScanner/DiskScanner.c \
    -o "$BUILD_DIR/DiskScanner.o"

# ---------------------------------------------------------------------------
# 2. DiskLensKit (Swift static library + module)
# ---------------------------------------------------------------------------
echo "==> [2/5] Compiling DiskLensKit (Swift, -O -whole-module-optimization)"
swiftc -O -whole-module-optimization -parse-as-library -emit-library -static \
    -emit-module -module-name DiskLensKit \
    -emit-module-path "$BUILD_DIR/DiskLensKit.swiftmodule" \
    -o "$BUILD_DIR/libKitSwift.a" \
    -I Sources/CDiskScanner/include \
    -target "$TARGET" -sdk "$SDK" \
    Sources/DiskLensKit/*.swift

libtool -static -o "$BUILD_DIR/libDiskLensKit.a" \
    "$BUILD_DIR/libKitSwift.a" "$BUILD_DIR/DiskScanner.o"

# ---------------------------------------------------------------------------
# 3. App executable
# ---------------------------------------------------------------------------
echo "==> [3/5] Compiling DiskLens (SwiftUI app)"
swiftc -O -parse-as-library -whole-module-optimization \
    -I "$BUILD_DIR" -I Sources/CDiskScanner/include \
    -L "$BUILD_DIR" -lDiskLensKit \
    -target "$TARGET" -sdk "$SDK" \
    Sources/DiskLens/*.swift Sources/DiskLens/Models/*.swift Sources/DiskLens/UI/*.swift \
    -o "$BUILD_DIR/DiskLens"

# ---------------------------------------------------------------------------
# 4. App bundle
# ---------------------------------------------------------------------------
echo "==> [4/5] Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/DiskLens" "$APP/Contents/MacOS/DiskLens"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>DiskLens</string>
    <key>CFBundleExecutable</key>
    <string>DiskLens</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DiskLens</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 DiskLens. All rights reserved.</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>DiskLens 需要读取桌面文件夹的大小与名称，用于本地磁盘空间分析。数据不会离开你的电脑。</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>DiskLens 需要读取文稿文件夹的大小与名称，用于本地磁盘空间分析。数据不会离开你的电脑。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>DiskLens 需要读取下载文件夹的大小与名称，用于本地磁盘空间分析。数据不会离开你的电脑。</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>DiskLens 需要读取可移除宗卷的大小与名称，用于本地磁盘空间分析。</string>
</dict>
</plist>
PLIST

# The bundle version and VERSION are one source; fail loudly if they ever drift.
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [ "$PLIST_VERSION" != "$VERSION" ]; then
    echo "error: Info.plist version ($PLIST_VERSION) does not match VERSION ($VERSION)" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 5. Ad-hoc code signature
# ---------------------------------------------------------------------------
echo "==> [5/5] Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" 2>&1 | tail -2
codesign --verify --deep --strict "$APP" && echo "    signature OK"

echo "==> Built $APP"

# ---------------------------------------------------------------------------
# Optional steps
# ---------------------------------------------------------------------------
for arg in "$@"; do
    case "$arg" in
        --install)
            echo "==> Installing to /Applications"
            rm -rf "/Applications/$APP_NAME.app"
            cp -R "$APP" "/Applications/$APP_NAME.app"
            echo "    Installed /Applications/$APP_NAME.app"
            ;;
        --dmg)
            echo "==> Creating DMG"
            DMG_STAGE="$BUILD_DIR/dmg-stage"
            rm -rf "$DMG_STAGE"
            mkdir -p "$DMG_STAGE"
            cp -R "$APP" "$DMG_STAGE/"
            ln -s /Applications "$DMG_STAGE/Applications"
            hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$DMG_STAGE" \
                -ov -format UDZO "$DIST_DIR/$APP_NAME-$VERSION.dmg" >/dev/null
            echo "    $DIST_DIR/$APP_NAME-$VERSION.dmg"
            ;;
    esac
done
