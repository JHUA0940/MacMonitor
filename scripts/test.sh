#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
checkout_id=$(printf '%s' "$PWD" | cksum | cut -d ' ' -f 1)
cache_dir=${MACMONITOR_BUILD_CACHE:-"${TMPDIR:-/tmp}/MacMonitor-$checkout_id"}
flags=()
case "${1:-}" in
    '') ;;
    asan) flags=(-enableAddressSanitizer YES) ;;
    tsan) flags=(-enableThreadSanitizer YES) ;;
    *) echo "Usage: $0 [asan|tsan]" >&2; exit 2 ;;
esac
xcodebuild -project MacMonitor.xcodeproj -scheme MacMonitor -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$cache_dir/Tests-${1:-standard}" \
    -parallel-testing-enabled NO ${flags[@]+"${flags[@]}"} test
