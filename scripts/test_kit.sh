#!/bin/bash
# Builds the C scan engine + DiskLensKit and runs the standalone test harness.
# Works with a Command Line Tools-only setup (no SwiftPM / XCTest required).
#
#   ./scripts/test_kit.sh              # run all checks
#   ./scripts/test_kit.sh --bench      # run checks, then synthetic benchmark
#   ./scripts/test_kit.sh --bench-root /   # benchmark a real directory tree
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx13.0"
BUILD_DIR="$ROOT/.build/manual"

mkdir -p "$BUILD_DIR"

echo "==> SDK: $SDK"
echo "==> [1/4] Compiling CDiskScanner (C, -O3)"
clang -O3 -fPIC -arch "$ARCH" -mmacosx-version-min=13.0 \
    -isysroot "$SDK" \
    -I Sources/CDiskScanner/include \
    -c Sources/CDiskScanner/DiskScanner.c \
    -o "$BUILD_DIR/DiskScanner.o"

echo "==> [2/4] Compiling DiskLensKit (Swift, -O -whole-module-optimization)"
swiftc -O -whole-module-optimization -parse-as-library -emit-library -static \
    -emit-module -module-name DiskLensKit \
    -emit-module-path "$BUILD_DIR/DiskLensKit.swiftmodule" \
    -o "$BUILD_DIR/libKitSwift.a" \
    -I Sources/CDiskScanner/include \
    -target "$TARGET" -sdk "$SDK" \
    Sources/DiskLensKit/*.swift >/dev/null

libtool -static -o "$BUILD_DIR/libDiskLensKit.a" \
    "$BUILD_DIR/libKitSwift.a" "$BUILD_DIR/DiskScanner.o"

echo "==> [3/4] Compiling test harness"
swiftc -O \
    -I "$BUILD_DIR" -I Sources/CDiskScanner/include \
    -L "$BUILD_DIR" -lDiskLensKit \
    -target "$TARGET" -sdk "$SDK" \
    Tests/ManualTests/main.swift \
    -o "$BUILD_DIR/disklens-tests"

echo "==> [4/4] Running checks"
if command -v perl >/dev/null 2>&1; then
    # Guard against a hung scan taking the whole session down.
    perl -e 'alarm 180; exec @ARGV' "$BUILD_DIR/disklens-tests" "$@"
else
    "$BUILD_DIR/disklens-tests" "$@"
fi
