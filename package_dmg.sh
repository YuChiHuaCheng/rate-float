#!/bin/zsh
set -euo pipefail
TASK_DIR="${0:A:h}"
APP="$TASK_DIR/汇率浮窗.app"

if [ ! -d "$APP" ]; then
  zsh "$TASK_DIR/build.sh"
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG_NAME="RateFloat-v${VERSION}-macOS-arm64.dmg"
DMG_PATH="$TASK_DIR/$DMG_NAME"
STAGE_DIR=$(mktemp -d -t ratefloat-dmg)
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP" "$STAGE_DIR/汇率浮窗.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "RateFloat v${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

printf '已生成 DMG 安装包：%s\n' "$DMG_PATH"
