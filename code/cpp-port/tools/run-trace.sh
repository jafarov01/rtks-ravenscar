#!/usr/bin/env bash
# Build and run the C++ port for a given time with the emulated interrupt
# source, pinned to ONE CPU, writing the trace dump. Same usage and output as
# ../ada-baseline/tools/run-trace.sh, so one analyzer reads both.
#
# usage: tools/run-trace.sh [SECONDS=16] [TRACE=trace.csv] [CPU=0] \
#                           [RP_LOAD OCP_LOAD ALR_LOAD [OCP_EVERY=5]]
# Environment: RTKS_AL_CEILING=3 runs the E1 control (canonical ceiling).
# Then:   python3 -I ../ada-baseline/tools/analyze_trace.py TRACE --irq TRACE.irq
#
# Needs real-time privileges (root, or CAP_SYS_NICE with rtprio 99); the
# script refuses to go on when the threads are not SCHED_FIFO.
# 2026-11-22.
set -euo pipefail
cd "$(dirname "$0")/.."
DUR="${1:-16}"
TRACE="${2:-trace.csv}"
CPU="${3:-0}"
LOADS="${4:-} ${5:-} ${6:-} ${7:-}"

command -v taskset >/dev/null || { echo "taskset missing (Linux only)"; exit 1; }
NCPU="$(nproc)"
IRQ_CPU="$CPU"
if [ "$NCPU" -gt 1 ]; then IRQ_CPU=$(( (CPU + 1) % NCPU )); fi

mkdir -p build
make -s all > build/make.log 2>&1 || { cat build/make.log; exit 1; }
cc -O2 -Wall -o build/irq_source ../ada-baseline/tools/irq_source.c

META="$TRACE.meta"
{
  echo "# $(date -Is)  host: $(uname -srmv)"
  echo "# cpus: $NCPU, application pinned to CPU $CPU, irq_source to CPU $IRQ_CPU"
  echo "# g++: $(g++ --version | head -1)"
  echo "# binary: build/rtks_app  sha256: $(sha256sum build/rtks_app | cut -d' ' -f1)"
  echo "# compiler switches (Makefile): $(grep -h '^CXXFLAGS' Makefile)  (workload: -O0)"
  echo "# duration: ${DUR}s, loads (kwhet): ${LOADS:- canonical}, activation-log ceiling (Ada value): ${RTKS_AL_CEILING:-11}"
} > "$META"

# shellcheck disable=SC2086
systemd-run --quiet --scope -p "AllowedCPUs=$CPU" taskset -c "$CPU" build/rtks_app "$DUR" $LOADS > "$TRACE" 2> "$TRACE.err" &
APP=$!
# systemd-run --scope execs the target after scope setup. Start the IRQ
# clock only after exec, independently on the neighbouring CPU.
for ((i=0;i<200;i++)); do
  [ "$(cat "/proc/$APP/comm" 2>/dev/null)" = "rtks_app" ] && break
  sleep 0.01
done
kill -0 "$APP" || exit 1
taskset -c "$IRQ_CPU" build/irq_source "$APP" 5000 100 2> "$TRACE.irq" &
IRQ=$!
sleep 1
for status in /proc/$APP/task/*/status; do
  awk '/^Cpus_allowed_list:/{print "# affinity", $2}' "$status" >> "$META"
done
{
  echo "# threads (lwp, comm, class, rtprio, psr):"
  ps -L -o lwp=,comm=,cls=,rtprio=,psr= -p "$APP" | sed 's/^/#   /'
} >> "$META"
if ! ps -L -o cls= -p "$APP" | grep -q FF; then
  echo "NO SCHED_FIFO threads: real-time privileges missing, run is invalid" >&2
  kill -TERM "$IRQ" "$APP" 2>/dev/null || true
  exit 1
fi
rc=0
wait "$APP" || rc=$?
kill -TERM "$IRQ" 2>/dev/null || true
wait "$IRQ" 2>/dev/null || true
if [ "$rc" -ne 0 ]; then echo "application failed ($rc)" >&2; exit "$rc"; fi
RPJ="$(grep -c '^J,RP,' "$TRACE" || true)"
if [ "$RPJ" -lt $(( DUR - 2 )) ] || [ "$RPJ" -gt $(( DUR + 1 )) ]; then
  echo "WARNING: $RPJ RP jobs in a ${DUR}s run (1 per s expected): run suspect" >&2
fi
if [ -s "$TRACE.err" ]; then echo "stderr of the application:"; sed 's/^/  /' "$TRACE.err"; fi
echo "trace: $TRACE  ($(grep -c '^J' "$TRACE") jobs)  meta: $META"
