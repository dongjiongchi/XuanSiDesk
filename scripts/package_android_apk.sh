#!/usr/bin/env bash
set -euo pipefail

# One-click Android APK packager
VERSION="${VERSION:-0.1.0}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$REPO_ROOT/BuildArtifacts"
mkdir -p "$BUILD_DIR"

if command -v cargo-ndk >/dev/null 2>&1 && [[ -n "${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}" ]]; then
  echo "[1/2] Cross-compiling libxuansi_core.so (arm64-v8a)..."
  export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_NDK_LATEST_HOME}"
  "$SCRIPT_DIR/build_android_rust.sh"
else
  echo "[1/2] Skipping optional NDK Rust .so build (Android bridge uses Kotlin fallback)."
fi

echo "[2/2] Building signed Android Release APK..."
cd "$REPO_ROOT/apps/android"
if [[ -x "./gradlew" ]]; then
  ./gradlew assembleRelease --no-daemon
else
  gradle assembleRelease --no-daemon
fi

APK_SRC="$REPO_ROOT/apps/android/app/build/outputs/apk/release/app-release.apk"
cp "$APK_SRC" "$BUILD_DIR/XuanSiDesk-${VERSION}-Android-arm64.apk"
echo "✅ Android APK: $BUILD_DIR/XuanSiDesk-${VERSION}-Android-arm64.apk"
