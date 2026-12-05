#!/bin/bash
# 编译并打包成 build/Peekboard.app（ad-hoc 签名，不需要开发者账号）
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

swift build -c release

APP="build/Peekboard.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Peekboard "$APP/Contents/MacOS/Peekboard"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "已生成：$APP"
