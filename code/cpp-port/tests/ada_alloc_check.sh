#!/usr/bin/env bash
# Same allocation measurement on the Ada baseline, with the counting allocator
# loaded by LD_PRELOAD. Window: 0.5 s - 8.5 s after load of a 9 s run with two
# interrupts (the dump, which allocates stdout buffers, is after the window).
# A positive control counts the start-up (must be > 0, proves the guard sees the
# Ada binary's allocations). Prints "ADA_STEADY=<n> ADA_STARTUP=<m>".
# usage: tests/ada_alloc_check.sh [path to gee]  (build/liballoc_guard_preload.so needed)
set -uo pipefail
cd "$(dirname "$0")/.."
GEE="${1:-../ada-baseline/obj-linux-$(uname -m)/obj/gee}"
LIB="$PWD/build/liballoc_guard_preload.so"
[ -x "$GEE" ] || { echo "no Ada binary at $GEE"; exit 2; }
[ -f "$LIB" ] || { echo "build/liballoc_guard_preload.so missing (make)"; exit 2; }
count() { sed -n 's/.*preload): \([0-9]*\) heap.*/\1/p' "$1"; }
ALLOC_ARM_MS=1 ALLOC_DISARM_MS=400 LD_PRELOAD="$LIB" taskset -c "${RTKS_CPU:-0}" "$GEE" 3 > build/ada_alloc0.csv 2> build/ada_alloc0.err
STARTUP="$(count build/ada_alloc0.err)"
ALLOC_ARM_MS=500 ALLOC_DISARM_MS=8500 LD_PRELOAD="$LIB" taskset -c "${RTKS_CPU:-0}" "$GEE" 9 > build/ada_alloc1.csv 2> build/ada_alloc1.err &
APP=$!
sleep 1.5; kill -USR1 "$APP" 2>/dev/null
sleep 5; kill -USR1 "$APP" 2>/dev/null
wait "$APP"
STEADY="$(count build/ada_alloc1.err)"
EES="$(grep -c '^J,EES,' build/ada_alloc1.csv)"
echo "ADA_STEADY=$STEADY ADA_STARTUP=$STARTUP ADA_EES_JOBS=$EES"
[ "$STEADY" = "0" ] && [ "${STARTUP:-0}" -gt 0 ] && [ "$EES" -ge 2 ]
