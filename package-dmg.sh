#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="Wall-E"
VERSION="1.0.0"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
DMG_PATH="${SCRIPT_DIR}/${DMG_NAME}"
STAGING_DIR="${SCRIPT_DIR}/.dmg-staging"

echo "==> [1/4] Compiling Universal ${APP_NAME} release binary (arm64 + x86_64)..."
swift build -c release --triple arm64-apple-macosx14.0 ${SWIFTPM_EXTRA_FLAGS:-}
swift build -c release --triple x86_64-apple-macosx14.0 ${SWIFTPM_EXTRA_FLAGS:-}

ARM64_BIN="${SCRIPT_DIR}/.build/arm64-apple-macosx/release/${APP_NAME}"
X86_BIN="${SCRIPT_DIR}/.build/x86_64-apple-macosx/release/${APP_NAME}"
UNIVERSAL_BIN="${SCRIPT_DIR}/.build/${APP_NAME}-universal"
lipo -create "$ARM64_BIN" "$X86_BIN" -output "$UNIVERSAL_BIN"
BIN_PATH="$UNIVERSAL_BIN"
echo "    Built Universal Binary (arm64 + x86_64)"

if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> [2/4] Packaging ${APP_NAME}.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "$BIN_PATH" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${SCRIPT_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

if [[ -f "${SCRIPT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi
if [[ -f "${SCRIPT_DIR}/Resources/logo.png" ]]; then
  cp "${SCRIPT_DIR}/Resources/logo.png" "${APP_BUNDLE}/Contents/Resources/logo.png"
fi

if [[ -d "${SCRIPT_DIR}/DefaultScene" ]]; then
  cp -R "${SCRIPT_DIR}/DefaultScene" "${APP_BUNDLE}/Contents/Resources/DefaultScene"
fi

if [[ -f "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" ]]; then
  echo "    Building Universal Wall-E.saver Lock Screen plugin (arm64 + x86_64)..."
  SAVER_TMP="${SCRIPT_DIR}/.build/saver"
  mkdir -p "$SAVER_TMP"
  swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
    -Xlinker -bundle -framework AppKit -framework ScreenSaver -framework AVFoundation -framework WebKit \
    "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" -o "${SAVER_TMP}/${APP_NAME}-arm64"
  swiftc -O -swift-version 5 -parse-as-library -target x86_64-apple-macosx14.0 \
    -Xlinker -bundle -framework AppKit -framework ScreenSaver -framework AVFoundation -framework WebKit \
    "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" -o "${SAVER_TMP}/${APP_NAME}-x86_64"
  SAVER_BUNDLE="${APP_BUNDLE}/Contents/Resources/Wall-E.saver"
  mkdir -p "${SAVER_BUNDLE}/Contents/MacOS" "${SAVER_BUNDLE}/Contents/Resources"
  lipo -create "${SAVER_TMP}/${APP_NAME}-arm64" "${SAVER_TMP}/${APP_NAME}-x86_64" -output "${SAVER_BUNDLE}/Contents/MacOS/${APP_NAME}"
  cp "${SCRIPT_DIR}/ScreenSaver/Info.plist" "${SAVER_BUNDLE}/Contents/Info.plist"
  [[ -f "${SCRIPT_DIR}/Resources/logo.png" ]] && cp "${SCRIPT_DIR}/Resources/logo.png" "${SAVER_BUNDLE}/Contents/Resources/logo.png"
  [[ -d "${SCRIPT_DIR}/DefaultScene" ]] && cp -R "${SCRIPT_DIR}/DefaultScene" "${SAVER_BUNDLE}/Contents/Resources/DefaultScene"
fi

printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

echo "==> [3/4] Ad-hoc signing ${APP_NAME}.app..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> [4/4] Creating compressed DMG installer (${DMG_NAME})..."
rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"

cp -R "$APP_BUNDLE" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

cat > "${STAGING_DIR}/First Launch Guide.txt" << 'EOF'
Wall-E — Native macOS Live Wallpaper Engine
===========================================

INSTALLATION
1. Drag "Wall-E.app" into the "Applications" folder inside this disk image.
2. Eject the Wall-E disk image and open Wall-E from your Applications folder.

FIRST LAUNCH ON ANOTHER MAC (macOS Gatekeeper Note)
Because Wall-E is ad-hoc signed without a paid Apple Developer notarization certificate,
macOS may show "Wall-E cannot be verified" or "Wall-E is damaged" on another Mac.

To open it safely in 5 seconds:
  Option A (Finder):
    Right-click (or Control-click) Wall-E.app in /Applications -> click "Open" -> click "Open".
    (On macOS Sequoia 15+: System Settings -> Privacy & Security -> scroll down -> "Open Anyway".)

  Option B (Terminal — clears download quarantine flag):
    xattr -cr /Applications/Wall-E.app
    open /Applications/Wall-E.app

USAGE
- Look for the Wall-E icon in your top-right macOS menu bar -> "Open Library..." (Cmd+L).
- Drag & drop .mp4 / .mov / .webm videos, HTML / Three.js scene folders, or Steam Workshop
  Wallpaper Engine folders (including an entire 431960 folder!) directly into the Library window.
EOF

hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

rm -rf "$STAGING_DIR"

echo "==> Done! Created: ${DMG_PATH}"
ls -lh "$DMG_PATH"
file "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
