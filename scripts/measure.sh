#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
seconds=${1:-30}
target_pid=${2:-}
label=${3:-manual}
binary="${MACMONITOR_OUTPUT_DIR:-"$PWD/build.nosync"}/MacMonitor.app/Contents/MacOS/MacMonitor"
results="$PWD/build.nosync/measurements"
[[ -x "$binary" ]] || { echo "Run scripts/build.sh first" >&2; exit 1; }
mkdir -p "$results"
xcrun clang -O2 -Wall -Wextra -Werror scripts/measure.c -o "$results/measure"
if [[ -n "$target_pid" ]]; then
    "$results/measure" "$target_pid" "$seconds" > "$results/$label.csv"
    exit
fi

pid=''
cleanup() {
    if [[ -n "$pid" ]]; then
        kill -TERM "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT
for modules in none network cpu memory thermal network,cpu,memory,thermal; do
    label=${modules//,/-}
    duration="$seconds"
    if [[ "$label" == network-cpu-memory-thermal ]]; then
        label=all
        duration=${MACMONITOR_SOAK_SECONDS:-$seconds}
    fi
    "$binary" -monitorModules "$modules" > "$results/$label.stderr" 2>&1 &
    pid=$!
    sleep 5
    "$results/measure" "$pid" "$duration" > "$results/$label.csv"
    (lsof -nP -a -p "$pid" -i || test "$?" -eq 1) > "$results/$label.connections"
    ps -axo pid=,ppid=,comm= | awk -v target="$pid" '$2 == target' > "$results/$label.children"
    cleanup
    if kill -0 "$pid" 2>/dev/null; then
        echo "PID $pid remains after exit" >&2
        exit 1
    fi
    pid=''
done
