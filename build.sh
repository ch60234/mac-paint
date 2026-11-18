#!/bin/bash
# Builds 塗鴉板 (DoodleBoard).app from the command line: compile, bundle, icon, ad-hoc sign.
set -euo pipefail
cd "$(dirname "$0")"
CONFIG="${1:-release}"
APP="build/塗鴉板.app"
mkdir -p build

# App icon (regenerated only when the generator changes)
if [ ! -f build/AppIcon.icns ] || [ tools/MakeIcon.swift -nt build/AppIcon.icns ]; then
  echo "==> 產生圖示"
  rm -rf build/AppIcon.iconset
  swiftc -O tools/MakeIcon.swift -o build/makeicon
  build/makeicon build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

echo "==> 編譯 ($CONFIG)"
OPT="-O"; [ "$CONFIG" = "debug" ] && OPT="-Onone -g"
swiftc $OPT -swift-version 5 -module-name DoodleBoard \
  -target "$(uname -m)-apple-macos15.0" \
  -framework AppKit -framework UniformTypeIdentifiers \
  Sources/*.swift -o build/DoodleBoard

echo "==> 組裝 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zh-Hant.lproj"
cp build/DoodleBoard "$APP/Contents/MacOS/DoodleBoard"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'CFBundleName = "塗鴉板";\nCFBundleDisplayName = "塗鴉板";\n' > "$APP/Contents/Resources/zh-Hant.lproj/InfoPlist.strings"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 簽署 (ad-hoc)"
codesign --force --deep -s - "$APP"
echo "完成：$APP"
