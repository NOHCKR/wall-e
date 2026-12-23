#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="Wall-E"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> [1/4] Building ${APP_NAME} (release)..."
swift build -c release

BIN_PATH="${SCRIPT_DIR}/.build/release/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> [2/4] Packaging ${APP_NAME}.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

cp "${SCRIPT_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"

if [[ -f "${SCRIPT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
if [[ -f "${SCRIPT_DIR}/Resources/logo.png" ]]; then
  cp "${SCRIPT_DIR}/Resources/logo.png" "${RESOURCES_DIR}/logo.png"
fi

if [[ -d "${SCRIPT_DIR}/DefaultScene" ]]; then
  cp -R "${SCRIPT_DIR}/DefaultScene" "${RESOURCES_DIR}/DefaultScene"
else
  echo "Warning: DefaultScene directory not found." >&2
fi

if [[ -f "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" ]]; then
  echo "    Building Wall-E.saver Lock Screen plugin..."
  SAVER_BUNDLE="${RESOURCES_DIR}/Wall-E.saver"
  mkdir -p "${SAVER_BUNDLE}/Contents/MacOS" "${SAVER_BUNDLE}/Contents/Resources"
  swiftc -O -swift-version 5 -parse-as-library \
    -Xlinker -bundle \
    -framework AppKit -framework ScreenSaver -framework AVFoundation -framework WebKit \
    "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" \
    -o "${SAVER_BUNDLE}/Contents/MacOS/${APP_NAME}"
  cp "${SCRIPT_DIR}/ScreenSaver/Info.plist" "${SAVER_BUNDLE}/Contents/Info.plist"
  [[ -f "${SCRIPT_DIR}/Resources/logo.png" ]] && cp "${SCRIPT_DIR}/Resources/logo.png" "${SAVER_BUNDLE}/Contents/Resources/logo.png"
  [[ -d "${SCRIPT_DIR}/DefaultScene" ]] && cp -R "${SCRIPT_DIR}/DefaultScene" "${SAVER_BUNDLE}/Contents/Resources/DefaultScene"
fi

printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

echo "==> [3/4] Ad-hoc signing ${APP_NAME}.app..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> [4/4] Restarting ${APP_NAME}.app..."
pkill -x "WallFlow" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.3
open "$APP_BUNDLE"

echo "==> Done! ${APP_NAME}.app has been built, signed, and launched."
