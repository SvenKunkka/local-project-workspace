#!/bin/bash
# 编出 MouseBench.app，最低系统 macOS 15，装到 ~/Applications。不改 MouseLab.app。
set -euo pipefail
cd "$(dirname "$0")/.."
"$(dirname "$0")/test.sh"
SDK="$(xcrun --show-sdk-path)"
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 -sdk "$SDK" \
  -vfsoverlay /tmp/hide-bridging.yaml \
  -I .build -L .build -lMouseBenchCore \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -framework IOKit -framework SwiftUI -framework AppKit -framework Combine \
  -o .build/MouseBench \
  Sources/MouseBenchApp/*.swift

STAGE="$(mktemp -d)/MouseBench.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Frameworks"
cp .build/MouseBench "$STAGE/Contents/MacOS/MouseBench"
cp .build/libMouseBenchCore.dylib "$STAGE/Contents/Frameworks/libMouseBenchCore.dylib"
cp Sources/MouseBenchApp/Info.plist "$STAGE/Contents/Info.plist"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"
codesign --force --sign - "$STAGE/Contents/Frameworks/libMouseBenchCore.dylib"
codesign --force --sign - "$STAGE"

DEST="/Users/keychron/Applications/MouseBench.app"
rm -rf "$DEST"
mkdir -p "/Users/keychron/Applications"
cp -R "$STAGE" "$DEST"
codesign --force --sign - "$DEST"
echo "installed $DEST"
vtool -show-build "$DEST/Contents/MacOS/MouseBench"
plutil -extract CFBundleName raw "$DEST/Contents/Info.plist"
plutil -extract LSMinimumSystemVersion raw "$DEST/Contents/Info.plist"
plutil -extract CFBundleName raw "/Users/keychron/Applications/MouseLab.app/Contents/Info.plist"
