#!/usr/bin/env zsh
set -euo pipefail

# Packages XuanSiDesk into a standalone macOS .app bundle under BuildArtifacts/XuanSiDesk.app

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$REPO_ROOT/BuildArtifacts/XuanSiDesk.app"

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"

echo "[1/3] Building xuansi-core (release staticlib)..."
cd "$REPO_ROOT/rust"
cargo build -p xuansi-core --release

echo "[2/3] Building macOS SwiftUI Liquid Glass app (release)..."
cd "$REPO_ROOT/apps/macos"
SDK_VER="$(DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun --show-sdk-version --sdk macosx)"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build -c release

echo "[3/3] Assembling $APP_DIR (SDK ${SDK_VER} Liquid Glass enabled)..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$REPO_ROOT/apps/macos/.build/release/XuanSiDesk" "$APP_DIR/Contents/MacOS/XuanSiDesk"

# Stamp real macOS SDK version into LC_BUILD_VERSION so macOS 26/27 enables native Liquid Glass chrome
# instead of falling back to SwiftPM's legacy sdk 14.0 compatibility mode.
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun vtool \
  -set-build-version macos 14.0 "$SDK_VER" \
  -replace \
  -output "$APP_DIR/Contents/MacOS/XuanSiDesk" \
  "$APP_DIR/Contents/MacOS/XuanSiDesk"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>XuanSiDesk</string>
    <key>CFBundleIdentifier</key>
    <string>com.xuansidesk.macos</string>
    <key>CFBundleName</key>
    <string>悬丝桌面</string>
    <key>CFBundleDisplayName</key>
    <string>悬丝桌面</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTPlatformVersion</key>
    <string>${SDK_VER}</string>
    <key>DTSDKName</key>
    <string>macosx${SDK_VER}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>NSScreenCaptureUsageDescription</key>
    <string>悬丝桌面需要屏幕录制权限以在被控模式下低延迟串流虚拟屏或物理屏画面。</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>悬丝桌面需要局域网权限以实现 IP 直连与 P2P 穿透连接。</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
echo "Packaged successfully: $APP_DIR"
