#!/bin/bash
# 直接用 swiftc 编译并运行分析核心测试。这台机器的 SwiftPM 清单链接不上，所以不用 swift test。
set -euo pipefail
cd "$(dirname "$0")/.."
: > /tmp/empty-bridging.modulemap
cat > /tmp/hide-bridging.yaml << 'EOF'
{
  "version": 0,
  "use-external-names": true,
  "roots": [
    {
      "name": "/Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap",
      "type": "file",
      "external-contents": "/tmp/empty-bridging.modulemap"
    }
  ]
}
EOF
SDK="$(xcrun --show-sdk-path)"
mkdir -p .build
swiftc -swift-version 5 -target arm64-apple-macos15.0 -sdk "$SDK" -vfsoverlay /tmp/hide-bridging.yaml \
  -module-name MouseBenchCore \
  -emit-module -emit-module-path .build/MouseBenchCore.swiftmodule \
  -emit-library -o .build/libMouseBenchCore.dylib \
  -Xlinker -install_name -Xlinker @rpath/libMouseBenchCore.dylib \
  Sources/MouseBenchCore/*.swift
swiftc -swift-version 5 -target arm64-apple-macos15.0 -sdk "$SDK" -vfsoverlay /tmp/hide-bridging.yaml \
  -I .build -L .build -lMouseBenchCore \
  -Xlinker -rpath -Xlinker @executable_path \
  -o .build/mousebench-tests \
  Tests/MouseBenchCoreTests/main.swift
./.build/mousebench-tests
