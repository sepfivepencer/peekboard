#!/bin/bash
# 编译并打包成 build/Peekboard.app（ad-hoc 签名，不需要开发者账号）
#
# 默认只编译本机架构。设置 ARCHS 可以编译多个架构并合并成通用二进制，例如：
#   ARCHS="arm64 x86_64" ./scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# 只装了 Command Line Tools 时，macOS 27 SDK 缺 SwiftUI 宏插件，改用 26.x SDK。
# 装了完整 Xcode 的话不需要这一步。
if [[ -z "${SDKROOT:-}" ]] && ! xcodebuild -version >/dev/null 2>&1; then
  for sdk in MacOSX26.5.sdk MacOSX26.sdk; do
    if [[ -d "/Library/Developer/CommandLineTools/SDKs/$sdk" ]]; then
      export SDKROOT="/Library/Developer/CommandLineTools/SDKs/$sdk"
      break
    fi
  done
fi

APP="build/Peekboard.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ -n "${ARCHS:-}" ]]; then
  # 每个架构用单独的编译目录，否则后编译的会覆盖先编译的
  slices=()
  for arch in $ARCHS; do
    scratch=".build/$arch"
    swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path "$scratch"
    bin="$(swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path "$scratch" --show-bin-path)"
    slices+=("$bin/Peekboard")
  done
  lipo -create "${slices[@]}" -output "$APP/Contents/MacOS/Peekboard"
else
  swift build -c release
  cp .build/release/Peekboard "$APP/Contents/MacOS/Peekboard"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"
echo "已生成：$APP（$(lipo -archs "$APP/Contents/MacOS/Peekboard")）"
