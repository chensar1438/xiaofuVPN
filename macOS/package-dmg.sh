#!/bin/bash
set -eu
cd "$(dirname "$0")"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  bash build.sh
fi

OUT_DIR="${XIAOFU_OUT:-build}"
APP_PATH="$OUT_DIR/小付 VPN.app"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP_PATH/Contents/Info.plist")
DMG_NAME="XiaoFu-VPN-macOS-arm64-v${VERSION}.dmg"
DMG_PATH="$OUT_DIR/${DMG_NAME}"
STAGE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/xiaofu-dmg.XXXXXX")
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_PATH" "$STAGE_DIR/小付 VPN.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH" "${DMG_PATH}.sha256"
hdiutil create -volname "小付 VPN ${VERSION}" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

(cd "$OUT_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
echo "Created $DMG_PATH"
cat "${DMG_PATH}.sha256"
