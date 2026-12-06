#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
checkout_id=$(printf '%s' "$PWD" | cksum | cut -d ' ' -f 1)
cache_dir=${MACMONITOR_BUILD_CACHE:-"${TMPDIR:-/tmp}/MacMonitor-$checkout_id"}
build_dir=${MACMONITOR_OUTPUT_DIR:-"$PWD/build.nosync"}
identity=${MACMONITOR_SIGN_IDENTITY:--}
xcodebuild -project MacMonitor.xcodeproj -scheme MacMonitor -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$cache_dir/Release" \
    "CODE_SIGN_IDENTITY=$identity" build
mkdir -p "$build_dir" "$PWD/build.nosync"
ditto --norsrc "$cache_dir/Release/Build/Products/Release/MacMonitor.app" "$build_dir/MacMonitor.app"
if xattr -p com.apple.FinderInfo "$build_dir/MacMonitor.app" >/dev/null 2>&1; then
    xattr -d com.apple.FinderInfo "$build_dir/MacMonitor.app"
fi
codesign --verify --strict --verbose=2 "$build_dir/MacMonitor.app"
ditto -c -k --norsrc --keepParent "$build_dir/MacMonitor.app" "$PWD/build.nosync/MacMonitor.zip"
