#!/bin/bash
# 生成发布用的安装包 build/Peekboard.dmg：
#   通用二进制（Apple Silicon + Intel）的 Peekboard.app，加一个"应用程序"快捷方式，拖进去就装好。
# 应用是 ad-hoc 签名，没有经过 Apple 公证。
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS="${ARCHS:-arm64 x86_64}" ./scripts/build-app.sh

APP="build/Peekboard.app"
DMG="build/Peekboard.dmg"
STAGE="build/dmg-root"

codesign --verify --deep --strict "$APP"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# ULFO：LZFSE 压缩，比 UDZO 小，macOS 10.11 起都能打开
hdiutil create \
  -volname "Peekboard" \
  -srcfolder "$STAGE" \
  -fs HFS+ \
  -format ULFO \
  -ov \
  "$DMG"
rm -rf "$STAGE"

hdiutil verify "$DMG"
echo "已生成：$DMG（$(du -h "$DMG" | cut -f1)）"
