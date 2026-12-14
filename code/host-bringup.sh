#!/usr/bin/env bash
# Measurement-host bring-up: ONE command that records the host, runs every
# suite with the strict tolerance, calibrates both languages and applies the
# acceptance gate (median CPU per job within +-3 % of the target and of the
# stand-alone calibration). Stop before E2 if anything fails.
#
# usage (on an authorised host with systemd scope privileges):
#   code/host-bringup.sh [CPU=3]
# Environment: QUICK=1 shortens everything (for a rehearsal on a Linux VM);
#              RT_TOL_MS (default 2) tolerance of the timing checks.
# Needs: gnat + gprbuild (Ada), g++ and make (C++), python3, taskset, chrt;
#        systemd with cpusets, cyclictest (rt-tests) for the latency baseline.
# Output: results/host-<name>-<date>/ with host.txt, suites, calibration, gate,
#         summary.md. Nothing in it is a result of the report unless the gate passed.
set -uo pipefail
cd "$(dirname "$0")"
command -v systemd-run >/dev/null || { echo "Need systemd with cpuset support"; exit 1; }
CPU="${1:-3}"
export RTKS_CPU="$CPU"
export CPU_CLOCK=execution_time
unset FORCE CXXFLAGS
if [ "${QUICK:-0}" = 0 ] && systemd-detect-virt --quiet; then
  echo "Use a dedicated physical host for measurements. QUICK=1 is for rehearsal only."
  exit 1
fi
unset RTKS_AL_CEILING
case "${QUICK:-0}" in 0|1) ;; *) exit 2 ;; esac
if [ "${QUICK:-0}" = 0 ] && [ "${RT_TOL_MS:-2}" != 2 ]; then echo "Final tolerance must be 2 ms"; exit 2; fi
[[ "$CPU" =~ ^[0-9]+$ ]] || exit 2
NCPU="$(nproc)"; [ "$NCPU" -ge 2 ] || { echo "Need a second CPU for the event source"; exit 2; }; [ "$CPU" -ge "$NCPU" ] && { echo "Invalid CPU"; exit 2; }
export RT_TOL_MS="${RT_TOL_MS:-2}"
if [ "${QUICK:-0}" = "1" ]; then RUN=21; REPS=60; else RUN=60; REPS=500; fi
HOSTNAME_S="$(hostname -s 2>/dev/null || echo host)"
mkdir -p results
kind=host
if [ "${QUICK:-0}" = 1 ]; then kind=rehearsal; fi
OUT="$(mktemp -d "$PWD/results/$kind-${HOSTNAME_S}-$(date +%Y%m%d-%H%M%S)-XXXXXX")" || exit 1
echo "$kind" > "$OUT/mode"
echo "$CPU" > "$OUT/cpu"
echo "$OUT"
mkdir -p "$OUT"
LOG="$OUT/summary.md"
say() { echo "$*" | tee -a "$LOG"; }
step_fail=0
fail() { say "- **FAIL**: $*"; step_fail=1; }

say "# Host bring-up $(date -Is)"
say ""
# ---- 1. host identity ---------------------------------------------------------
{
  echo "hostname: $(hostname)"; echo "kernel: $(uname -srvm)"
  echo "PREEMPT_RT: $(uname -v | grep -q PREEMPT_RT && echo yes || echo no)"
  echo "cpu model: $(grep -m1 'model name' /proc/cpuinfo || lscpu | grep -m1 'Model name')"
  echo "cpus: $NCPU, application CPU: $CPU"
  echo "cmdline: $(cat /proc/cmdline)"
  echo "isolcpus on cmdline: $(grep -o 'isolcpus=[^ ]*' /proc/cmdline || echo no)"
  echo "governor cpu$CPU: $(cat /sys/devices/system/cpu/cpu$CPU/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
  echo "smt active: $(cat /sys/devices/system/cpu/smt/active 2>/dev/null || echo n/a)"
  echo "rtprio limit: $(ulimit -r), memlock limit: $(ulimit -l)"
  echo "clock_getres(CLOCK_MONOTONIC) s: $(python3 -c 'import time; print(time.clock_getres(time.CLOCK_MONOTONIC))')  (1e-09 = high-resolution timers active)"
  echo "hres_active: $(grep -m1 hres_active /proc/timer_list 2>/dev/null || echo n/a)"
  echo "CONFIG_HZ: $(zgrep -m1 '^CONFIG_HZ=' /proc/config.gz 2>/dev/null || grep -m1 '^CONFIG_HZ=' /boot/config-$(uname -r) 2>/dev/null || echo n/a)"
  echo "nohz_full on cmdline: $(grep -o 'nohz_full=[^ ]*' /proc/cmdline || echo no)"
  echo "rt throttling (sched_rt_runtime_us): $(cat /proc/sys/kernel/sched_rt_runtime_us 2>/dev/null || echo n/a)  (-1 = off; 950000 would throttle SCHED_FIFO)"
  echo "gnat: $(gnat --version 2>/dev/null | head -1 || echo missing)"
  echo "gprbuild: $(gprbuild --version 2>/dev/null | head -1 || echo missing)"
  echo "g++: $(g++ --version | head -1)"
  echo "glibc: $(ldd --version | head -1)"
} > "$OUT/host.txt"
say "host: see \`host.txt\`"
grep -q "PREEMPT_RT: yes" "$OUT/host.txt" || say "- note: kernel is not PREEMPT_RT"
grep -q "isolcpus on cmdline: no" "$OUT/host.txt" && say "- note: no isolcpus: the application CPU is shared with the kernel; prefer isolcpus=$CPU nohz_full=$CPU"
grep -q "governor cpu$CPU: performance" "$OUT/host.txt" || say "- note: CPU governor is not 'performance'"
RTR="$(cat /proc/sys/kernel/sched_rt_runtime_us 2>/dev/null || echo -1)"
[ "$RTR" = "-1" ] || say "- note: RT throttling is on (sched_rt_runtime_us=$RTR): check for budget exhaustion before interpreting misses"

# ---- 2. latency baseline -------------------------------------------------------
if command -v cyclictest >/dev/null; then
  CD=$([ "${QUICK:-0}" = "1" ] && echo 10s || echo 120s)
  cyclictest -m -p99 -i200 -D "$CD" -a "$CPU" -t1 -q > "$OUT/cyclictest.txt" 2>&1 || fail "cyclictest failed"
  grep -q "Max:" "$OUT/cyclictest.txt" || fail "empty latency baseline"
  say "cyclictest ($CD, CPU $CPU): $(tail -1 "$OUT/cyclictest.txt")"
else
  fail "cyclictest missing (rt-tests)"
fi

# ---- 3. build -------------------------------------------------------------------
(cd ada-baseline && gprbuild -p -P gee.gpr -q --relocate-build-tree="obj-linux-$(uname -m)" > "$OUT/ada-build.log" 2>&1) || fail "Ada build, see ada-build.log"
(cd cpp-port && mkdir -p build && make -s all > "$OUT/cpp-build.log" 2>&1) || fail "C++ build, see cpp-build.log"
[ "$step_fail" -eq 0 ] || { say "Build failed: stop."; exit 1; }
ADA="$PWD/ada-baseline/obj-linux-$(uname -m)/obj"

# ---- 4. calibration of both languages (pinned, real-time) ----------------------------
KS="100 1000 3000 10000 30000"
systemd-run --quiet --scope -p "AllowedCPUs=$CPU" taskset -c "$CPU" chrt -f 50 "$ADA/calibrate" "$REPS" $KS > "$OUT/calibrate-ada.txt" 2>&1 || fail "Ada calibrate"
systemd-run --quiet --scope -p "AllowedCPUs=$CPU" taskset -c "$CPU" chrt -f 50 cpp-port/build/calibrate "$REPS" $KS > "$OUT/calibrate-cpp.txt" 2>&1 || fail "C++ calibrate"
for L in ada cpp; do
  grep '^C' "$OUT/calibrate-$L.txt" > "$OUT/calibrate-$L.c.txt"
  python3 -I ada-baseline/tools/calibrate_fit.py "$OUT/calibrate-$L.c.txt" > "$OUT/fit-$L.txt" 2>&1 || fail "fit $L: not linear, host too noisy (see fit-$L.txt)"
  say "calibration $L: $(head -1 "$OUT/fit-$L.txt")"
done
LOADS_ADA="$(sed -n 's/^run:  gee SECONDS //p' "$OUT/fit-ada.txt")"
LOADS_CPP="$(sed -n 's/^run:  gee SECONDS //p' "$OUT/fit-cpp.txt")"
say "loads (kilo-whets RP OCP ALR): Ada $LOADS_ADA ; C++ $LOADS_CPP"
[ -n "$LOADS_ADA" ] && [ -n "$LOADS_CPP" ] || { fail "no loads"; say "Stop."; exit 1; }

# ---- 5. suites with the strict tolerance --------------------------------------------------
(cd cpp-port && ADA_EQ="$OUT/calibrate-ada.txt" systemd-run --quiet --scope -p "AllowedCPUs=$CPU" make -s test > "$OUT/cpp-suites.txt" 2>&1) || fail "C++ suites (RT_TOL_MS=$RT_TOL_MS), see cpp-suites.txt"
cp cpp-port/build/e1-conformance.md "$OUT/e1-conformance.md" || fail "missing E1"
if grep -q '^SKIP' "$OUT/cpp-suites.txt" || ! grep -q '^PASS P4' "$OUT/cpp-suites.txt"; then fail "mandatory suite skipped or incomplete"; fi
# A separate negative-control build. Never modify the measured tree.
ctrl=$(mktemp -d) || exit 1
trap 'rm -rf "$ctrl"' EXIT
cp -R ada-baseline/{gee.gpr,gnat.adc,src,src-cpu,tools} "$ctrl/" || exit 1
sed -i 's/System.Priority := 11;/System.Priority := 3;/' "$ctrl/src/activation_log_parameters.ads"
"$ctrl/tools/run-trace.sh" 8 "$OUT/ada-control.csv" "$CPU" 756 278 139 5 > "$OUT/control.log" 2>&1 || fail "control execution"
if ! grep -qi 'program_error' "$OUT/control.log" || grep -q '^J,EES,' "$OUT/ada-control.csv" || ! grep -q '^J,RP,7,' "$OUT/ada-control.csv" || ! grep -q '^R,EES,2,' "$OUT/ada-control.csv"; then fail "Ada ceiling control did not discriminate"; fi
say "C++ suites: $(grep -c PASS "$OUT/cpp-suites.txt") PASS lines, tolerance ${RT_TOL_MS} ms"

# ---- 6. acceptance gate: both languages, calibrated loads, pinned ----------------------------
# shellcheck disable=SC2086
ada-baseline/tools/run-trace.sh "$RUN" "$OUT/ada-gate.csv" "$CPU" $LOADS_ADA > "$OUT/ada-gate.log" 2>&1 || fail "Ada gate run"
# shellcheck disable=SC2086
cpp-port/tools/run-trace.sh "$RUN" "$OUT/cpp-gate.csv" "$CPU" $LOADS_CPP > "$OUT/cpp-gate.log" 2>&1 || fail "C++ gate run"
# stand-alone medians at exactly those loads
for L in ada cpp; do
  eval "LD=\$LOADS_$(echo $L | tr a-z A-Z)"
  BIN=$([ "$L" = ada ] && echo "$ADA/calibrate" || echo cpp-port/build/calibrate)
  # shellcheck disable=SC2086
  systemd-run --quiet --scope -p "AllowedCPUs=$CPU" taskset -c "$CPU" chrt -f 50 "$BIN" "$REPS" $LD > "$OUT/standalone-$L.txt" 2>&1
  say ""
  say "gate $L:"
  python3 -I ada-baseline/tools/check_gate.py "$OUT/$L-gate.csv" --standalone "$OUT/standalone-$L.txt" | sed 's/^/    /' | tee -a "$LOG" || step_fail=1
done
say ""
if ! python3 -I campaign.py gate "$OUT" "$CPU"; then fail "invalid evidence"; exit 1; fi
if [ "$kind" = rehearsal ]; then
  say "REHEARSAL ONLY. No measurement authorization."
  exit "$step_fail"
fi
if [ "$step_fail" -eq 0 ]; then say "**BRING-UP PASSED: E2-E4 may start on this host.**"; else say "**BRING-UP FAILED: see the FAIL lines above; do not start E2.**"; fi
echo "summary: $LOG"
exit "$step_fail"
