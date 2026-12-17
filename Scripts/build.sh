#!/bin/bash
# Build with swiftc directly: SwiftPM 5.9 fails on a Command-Line-Tools-only install
# (xcrun PlatformPath lookup), and this keeps the build dependency-free.
#   Scripts/build.sh [release|debug]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
OUT="build/$CONFIG"
TARGET="$(uname -m)-apple-macosx14.0"
if [ "$CONFIG" = "debug" ]; then OPT=(-Onone -g); COPT=(-O0 -g); else OPT=(-O); COPT=(-O2); fi
mkdir -p "$OUT"

echo "• CPTY"
clang "${COPT[@]}" -target "$TARGET" -c Sources/CPTY/cpty.c -I Sources/CPTY/include -o "$OUT/cpty.o"

echo "• CSMCore"
swiftc "${OPT[@]}" -target "$TARGET" -parse-as-library -emit-library -static -emit-module \
    -module-name CSMCore -emit-module-path "$OUT/CSMCore.swiftmodule" \
    -o "$OUT/libCSMCore.a" Sources/CSMCore/*.swift

echo "• csm"
swiftc "${OPT[@]}" -target "$TARGET" -I "$OUT" -I Sources/CPTY/include -L "$OUT" -lCSMCore \
    "$OUT/cpty.o" Sources/csm/*.swift -o "$OUT/csm"

echo "• csm-tests"
swiftc "${OPT[@]}" -target "$TARGET" -I "$OUT" -L "$OUT" -lCSMCore \
    Sources/csm-tests/*.swift -o "$OUT/csm-tests"

echo "• ClaudeSessionsMonitor.app"
swiftc "${OPT[@]}" -target "$TARGET" -parse-as-library -I "$OUT" -L "$OUT" -lCSMCore \
    -framework AppKit -framework SwiftUI -framework UserNotifications -framework ServiceManagement \
    Sources/CSMApp/*.swift -o "$OUT/ClaudeSessionsMonitor"
Scripts/bundle-app.sh "$OUT"

echo "✓ built into $OUT"
