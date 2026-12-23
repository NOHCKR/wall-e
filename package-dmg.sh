#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="Wall-E"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${SCRIPT_DIR}/Info.plist" 2>/dev/null || echo '1.2.0')"
STAGING_DIR="${SCRIPT_DIR}/.build/dmg-staging"
APP_BUNDLE="${STAGING_DIR}/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-v${VERSION}.dmg"
DMG_PATH="${SCRIPT_DIR}/${DMG_NAME}"
VOL_NAME="${APP_NAME} v${VERSION}"

echo "==> [1/4] Compiling Universal ${APP_NAME} v${VERSION} release binary (arm64 + x86_64)..."
swift build -c release --triple arm64-apple-macosx14.0 ${SWIFTPM_EXTRA_FLAGS:-}
swift build -c release --triple x86_64-apple-macosx14.0 ${SWIFTPM_EXTRA_FLAGS:-}

ARM64_BIN="${SCRIPT_DIR}/.build/arm64-apple-macosx/release/${APP_NAME}"
X86_BIN="${SCRIPT_DIR}/.build/x86_64-apple-macosx/release/${APP_NAME}"
UNIVERSAL_BIN="${SCRIPT_DIR}/.build/${APP_NAME}-universal"
lipo -create "$ARM64_BIN" "$X86_BIN" -output "$UNIVERSAL_BIN"

echo "==> [2/4] Staging ${APP_NAME}.app + Universal Wall-E.saver..."
rm -rf "$STAGING_DIR" "${SCRIPT_DIR}/${APP_NAME}.app" "${SCRIPT_DIR}"/Wall-E*.dmg
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "$UNIVERSAL_BIN" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${SCRIPT_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
[[ -f "${SCRIPT_DIR}/Resources/AppIcon.icns" ]] && cp "${SCRIPT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
[[ -f "${SCRIPT_DIR}/Resources/logo.png" ]] && cp "${SCRIPT_DIR}/Resources/logo.png" "${APP_BUNDLE}/Contents/Resources/logo.png"
[[ -d "${SCRIPT_DIR}/DefaultScene" ]] && cp -R "${SCRIPT_DIR}/DefaultScene" "${APP_BUNDLE}/Contents/Resources/DefaultScene"

if [[ -f "${SCRIPT_DIR}/ScreenSaver/WallEScreenSaverView.swift" ]]; then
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

ln -s /Applications "${STAGING_DIR}/Applications"
cat > "${STAGING_DIR}/First Launch Guide.txt" << EOF
Wall-E v${VERSION} — Native macOS Live Wallpaper Engine (Universal: Apple Silicon & Intel)
==========================================================================================

INSTALL / UPDATE
1. Quit any running Wall-E from the menu bar (Cmd+Q).
2. Drag "Wall-E.app" into "Applications" (choose "Replace" when updating).
3. Eject the disk image and open Wall-E from /Applications.

FIRST LAUNCH ON ANOTHER MAC (macOS Gatekeeper)
  xattr -cr /Applications/Wall-E.app && open /Applications/Wall-E.app
  (Or Right-click Wall-E.app -> Open -> System Settings -> Privacy & Security -> Open Anyway.)
EOF

echo "==> [4/4] Creating compressed ${DMG_NAME} (Volume: ${VOL_NAME})..."
hdiutil create \
  -volname "${VOL_NAME}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

rm -rf "$STAGING_DIR"
echo "==> Done! Created: ${DMG_PATH} (v${VERSION})"
ls -lh "$DMG_PATH"
