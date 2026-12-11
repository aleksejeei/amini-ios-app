#!/usr/bin/env bash
set -euo pipefail

XCODEGEN_VERSION="2.48.0"
XCODEGEN_SHA256="620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892"
TOOLS_DIR="${TOOLS_DIR:-$PWD/.tools}"
ARCHIVE="$TOOLS_DIR/xcodegen-$XCODEGEN_VERSION.zip"
INSTALL_DIR="$TOOLS_DIR/xcodegen-$XCODEGEN_VERSION"

mkdir -p "$TOOLS_DIR"
if [[ ! -x "$INSTALL_DIR/bin/xcodegen" ]]; then
  curl -fsSL --retry 3 -o "$ARCHIVE" "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
  echo "$XCODEGEN_SHA256  $ARCHIVE" | shasum -a 256 -c -
  rm -rf "$TOOLS_DIR/xcodegen-unpack" "$INSTALL_DIR"
  mkdir -p "$TOOLS_DIR/xcodegen-unpack"
  unzip -q "$ARCHIVE" -d "$TOOLS_DIR/xcodegen-unpack"
  (cd "$TOOLS_DIR/xcodegen-unpack/xcodegen" && PREFIX="$INSTALL_DIR" ./install.sh >/dev/null)
  rm -rf "$TOOLS_DIR/xcodegen-unpack"
fi

"$INSTALL_DIR/bin/xcodegen" generate --spec project.yml
