#!/usr/bin/env bash
set -euo pipefail

# Packages xuansi-server into a self-contained one-click install tarball.
VERSION="${VERSION:-0.1.0}"
OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH="$(uname -m)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$REPO_ROOT/BuildArtifacts"
TAR_PATH="$BUILD_DIR/xuansi-server-${VERSION}-${OS}-${ARCH}.tar.gz"

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"

echo "[1/2] Building xuansi-server (release)..."
cd "$REPO_ROOT/rust"
cargo build -p xuansi-server --release

STAGING="$(mktemp -d /tmp/XuanSiServer-Pkg.XXXXXX)"
trap 'rm -rf "$STAGING"' EXIT
BUNDLE_DIR="$STAGING/xuansi-server-${VERSION}"
mkdir -p "$BUNDLE_DIR"

cp "$REPO_ROOT/rust/target/release/xuansi-server" "$BUNDLE_DIR/xuansi-server"
cp "$REPO_ROOT/deploy/docker-compose.yml" "$BUNDLE_DIR/docker-compose.yml"

cat > "$BUNDLE_DIR/install.sh" << 'EOF'
#!/usr/bin/env sh
set -eu
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"
echo "Installing xuansi-server to $INSTALL_DIR..."
install -m 0755 ./xuansi-server "$INSTALL_DIR/xuansi-server"
echo "✅ Installed! Run 'xuansi-server' to start signaling (:21116/tcp) & STUN/Relay (:21117/udp)."
EOF
chmod +x "$BUNDLE_DIR/install.sh"

mkdir -p "$BUILD_DIR"
tar -czf "$TAR_PATH" -C "$STAGING" "xuansi-server-${VERSION}"
echo "✅ Server Bundle: $TAR_PATH"
