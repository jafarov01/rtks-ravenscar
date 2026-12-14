#!/usr/bin/env bash
# Build the probed Ada baseline and run it for a given time, with the
# emulated interrupt source, pinned to ONE CPU, writing the trace dump.
#
# usage: tools/run-trace.sh [SECONDS=16] [TRACE=trace.csv] [CPU=0] \
#                           [RP_LOAD OCP_LOAD ALR_LOAD [OCP_EVERY=5]]
#   The three loads (Kilo_Whets, see tools/calibrate_fit.py) are optional;
#   without them the canonical ERC32 values 756/278/139 are used.
#
# Output:  TRACE            the trace dump (stdout of the program)
#          TRACE.meta       host, kernel, scheduling classes, build info
# Then:    python3 -I tools/analyze_trace.py TRACE
#
# Needs real-time privileges (root, or CAP_SYS_NICE with rtprio 99);
# without them the tasks fall back to SCHED_OTHER, the ceilings are not
# enforced and the run is meaningless. The script refuses to go on when it
# finds the threads are not SCHED_FIFO.
# Use an authorised systemd scope with cpusets. See HOST-SESSION.md.
# Pinning: the whole process (all tasks, interrupt handler thread, the
# environment task) is bound to CPU number CPU with AllowedCPUs and taskset. The uniprocessor
# FPS analysis of L16a only holds on one CPU (Topic 11), and the probes in
# src/trace.adb rely on it (one writer per buffer). The interrupt source runs
# on another CPU when there is one.
#
# 2026-11-22, M. Jafarov.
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

BT="obj-$(uname -s | tr A-Z a-z)-$(uname -m)"
mkdir -p "$BT"
cc -O2 -Wall -o "$BT/irq_source" tools/irq_source.c
gprbuild -P gee.gpr -q --relocate-build-tree="$BT" > "$BT/build.log" 2>&1 \
  || { cat "$BT/build.log"; exit 1; }

META="$TRACE.meta"
{
  echo "# $(date -Is)  host: $(uname -srmv)"
  echo "# cpus: $NCPU, application pinned to CPU $CPU, irq_source to CPU $IRQ_CPU"
  echo "# gnat: $(gnat --version | head -1); gprbuild: $(gprbuild --version | head -1)"
  echo "# binary: $BT/obj/gee  sha256: $(sha256sum "$BT/obj/gee" | cut -d' ' -f1)"
  echo "# build.log sha256: $(sha256sum "$BT/build.log" | cut -d' ' -f1)"
  echo "# binder policies (b__gee.adb): $(grep -E "Locking_Policy := |Task_Dispatching_Policy := " "$BT/obj/b__gee.adb" | tr -s ' ' | tr '\n' ';')"
  echo "# compiler switches (gee.gpr): $(grep -h '"-O' gee.gpr | tr -s ' ')"
  echo "# duration: ${DUR}s, loads (kwhet): ${LOADS:- canonical}"
} > "$META"

# shellcheck disable=SC2086
systemd-run --quiet --scope -p "AllowedCPUs=$CPU" taskset -c "$CPU" "$BT/obj/gee" "$DUR" $LOADS > "$TRACE" &
APP=$!
# systemd-run --scope execs the target after scope setup. Start the IRQ
# clock only after exec, independently on the neighbouring CPU.
for ((i=0;i<200;i++)); do
  [ "$(cat "/proc/$APP/comm" 2>/dev/null)" = "gee" ] && break
  sleep 0.01
done
kill -0 "$APP" || exit 1
taskset -c "$IRQ_CPU" "$BT/irq_source" "$APP" 5000 100 2> "$TRACE.irq" &
IRQ=$!
sleep 1
for status in /proc/$APP/task/*/status; do
  awk '/^Cpus_allowed_list:/{print "# affinity", $2}' "$status" >> "$META"
done
{
  echo "# threads (lwp, class, rtprio, psr):"
  ps -L -o lwp=,cls=,rtprio=,psr= -p "$APP" | sed 's/^/#   /'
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
echo "trace: $TRACE  ($(grep -c '^J' "$TRACE") jobs)  meta: $META"
