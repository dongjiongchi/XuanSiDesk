#!/usr/bin/env zsh
set -euo pipefail

# Builds standard one-click macOS installers (.pkg and drag-to-Applications .dmg)
# Output:
#   BuildArtifacts/XuanSiDesk-0.1.0-macOS-arm64.pkg
#   BuildArtifacts/XuanSiDesk-0.1.0-macOS-arm64.dmg

VERSION="${VERSION:-0.1.0}"
ARCH="$(uname -m)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$REPO_ROOT/BuildArtifacts"
APP_PATH="$BUILD_DIR/XuanSiDesk.app"
PKG_PATH="$BUILD_DIR/XuanSiDesk-${VERSION}-macOS-${ARCH}.pkg"
DMG_PATH="$BUILD_DIR/XuanSiDesk-${VERSION}-macOS-${ARCH}.dmg"

# 1. Build Release .app bundle
"$SCRIPT_DIR/package_macos_app.sh"

PKG_STAGING="$(mktemp -d /tmp/XuanSiDesk-PKG.XXXXXX)"
DMG_STAGING="$(mktemp -d /tmp/XuanSiDesk-DMG.XXXXXX)"
trap 'rm -rf "$PKG_STAGING" "$DMG_STAGING"' EXIT

COPYFILE_DISABLE=1 cp -R "$APP_PATH" "$PKG_STAGING/XuanSiDesk.app"
dot_clean -m "$PKG_STAGING/XuanSiDesk.app" 2>/dev/null || true
xattr -cr "$PKG_STAGING/XuanSiDesk.app" 2>/dev/null || true
codesign --force --deep --sign - "$PKG_STAGING/XuanSiDesk.app"

rm -f "$PKG_PATH" "$DMG_PATH"

echo "[macOS PKG] Creating non-relocatable installer package..."
pkgbuild \
  --root "$PKG_STAGING" \
  --component-plist "$REPO_ROOT/packaging/macos/InstallerComponents.plist" \
  --identifier com.xuansidesk.macos \
  --version "$VERSION" \
  --install-location /Applications \
  "$PKG_PATH"

echo "[macOS DMG] Creating drag-to-Applications disk image..."
COPYFILE_DISABLE=1 cp -R "$PKG_STAGING/XuanSiDesk.app" "$DMG_STAGING/XuanSiDesk.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
  -volname "悬丝桌面 XuanSiDesk ${VERSION}" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "✅ macOS PKG: $PKG_PATH"
echo "✅ macOS DMG: $DMG_PATH"
