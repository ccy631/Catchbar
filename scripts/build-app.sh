#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Catchbar"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

echo "==> Building $APP_NAME (Swift 6 Release)..."
cd "$ROOT_DIR"
# Optional flags (e.g. --disable-sandbox) can be supplied via CATCHBAR_SWIFT_FLAGS
read -r -a EXTRA_FLAGS <<< "${CATCHBAR_SWIFT_FLAGS:-}"
if [[ ${#EXTRA_FLAGS[@]} -gt 0 ]]; then
    swift build -c release "${EXTRA_FLAGS[@]}"
    BIN_DIR="$(swift build -c release --show-bin-path "${EXTRA_FLAGS[@]}")"
else
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
fi
EXECUTABLE_PATH="$BIN_DIR/$APP_NAME"

if [[ ! -f "$EXECUTABLE_PATH" ]]; then
    echo "Error: Built executable not found at $EXECUTABLE_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR"

cp "$EXECUTABLE_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "==> Validating Info.plist..."
plutil -lint "$CONTENTS_DIR/Info.plist"

echo "==> Ad-hoc code signing (No App Sandbox)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done! App bundle created at:"
echo "    $APP_BUNDLE"
echo "    Run with: open \"$APP_BUNDLE\""
