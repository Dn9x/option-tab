#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_APP="$ROOT_DIR/dist/Option-tab.app"
INSTALL_DIR="$HOME/Applications"
TARGET_APP="$INSTALL_DIR/Option-tab.app"

if [[ ! -d "$SOURCE_APP" ]]; then
  "$ROOT_DIR/scripts/build_app.sh"
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$TARGET_APP"
ditto "$SOURCE_APP" "$TARGET_APP"
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
codesign --verify --deep --strict --verbose=2 "$TARGET_APP"

echo "$TARGET_APP"
