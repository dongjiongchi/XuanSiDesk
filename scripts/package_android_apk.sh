#!/usr/bin/env zsh
set -euo pipefail

# One-click Android APK packager (builds arm64-v8a libxuansi_core.so + Android APK)
# Prerequisites: Android SDK, NDK, Gradle, rustup target aarch64-linux-android, cargo-ndk

VERSION="${VERSION:-0.1.0}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$REPO_ROOT/BuildArtifacts"
mkdir -p "$BUILD_DIR"

echo "[1/2] Cross-compiling libxuansi_core.so (arm64-v8a)..."
"$SCRIPT_DIR/build_android_rust.sh"

echo "[2/2] Building Android APK..."
cd "$REPO_ROOT/apps/android"
if [[ -x "./gradlew" ]]; then
  ./gradlew assembleRelease
else
  gradle assembleRelease
fi

APK_SRC="$REPO_ROOT/apps/android/app/build/outputs/apk/release/app-release-unsigned.apk"
if [[ -f "$REPO_ROOT/apps/android/app/build/outputs/apk/release/app-release.apk" ]]; then
  APK_SRC="$REPO_ROOT/apps/android/app/build/outputs/apk/release/app-release.apk"
fi

cp "$APK_SRC" "$BUILD_DIR/XuanSiDesk-${VERSION}-Android-arm64.apk"
echo "✅ Android APK: $BUILD_DIR/XuanSiDesk-${VERSION}-Android-arm64.apk"
