#!/usr/bin/env bash
set -euo pipefail

# Cross-compiles xuansi-core into Android arm64-v8a libxuansi_core.so using cargo-ndk.
# Prerequisites:
#   rustup target add aarch64-linux-android
#   cargo install cargo-ndk
#   export ANDROID_NDK_HOME=...

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/apps/android/app/src/main/jniLibs"

mkdir -p "$OUT_DIR"
cd "$REPO_ROOT/rust"

cargo ndk -t arm64-v8a -o "$OUT_DIR" build -p xuansi-core --release
echo "Built Android libxuansi_core.so into $OUT_DIR/arm64-v8a/"
