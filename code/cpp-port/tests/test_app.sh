#!/usr/bin/env bash
# P3 smoke tests of build/rtks_app (needs real-time privileges; exit 77 = skipped).
#  A. nominal run, 8 s, one interrupt: job counts of the release rules
#     (RP 1/s; OCP every 5th RP job, first at the 2nd; ALR every 3rd; EES one),
#     no anomaly, trace accepted by the shared analyzer.
#  B. control with the canonical Activation_Log ceiling (Ada 3): the
#     External_Event_Server task ends with PROGRAM_ERROR, the others go on.
set -uo pipefail
cd "$(dirname "$0")/.."
AN=../ada-baseline/tools/analyze_trace.py
fail() { echo "FAIL: $*" >&2; exit 1; }
CPU="${RTKS_CPU:-0}"
run() { # $1 = output prefix, env passed through
  taskset -c $CPU build/rtks_app 8 > "$1.csv" 2> "$1.err" &
  local app=$!
  sleep 1.5
  if ! ps -L -o cls= -p "$app" | grep -q FF; then
    kill "$app" 2>/dev/null; echo "SKIP P3: no real-time privileges"; exit 77
  fi
  kill -USR1 "$app"          # the emulated interrupt, 1.5 s after start
  wait "$app"
}
count() { grep -c "^J,$2," "$1.csv" || true; }

run build/appA
[ "$(count build/appA RP)" -ge 7 ] && [ "$(count build/appA RP)" -le 9 ] || fail "A: RP jobs $(count build/appA RP)"
[ "$(count build/appA OCP)" -eq 2 ] || fail "A: OCP jobs $(count build/appA OCP) (RP jobs 2 and 7 release it)"
[ "$(count build/appA ALR)" -eq 2 ] || fail "A: ALR jobs $(count build/appA ALR) (RP jobs 3 and 6)"
[ "$(count build/appA EES)" -eq 1 ] || fail "A: EES jobs $(count build/appA EES)"
python3 -I "$AN" build/appA.csv > build/appA.analysis 2>&1 || fail "A: analyzer rejected the trace: $(cat build/appA.analysis)"
grep -q "swallowed by the workload: 0" build/appA.analysis || fail "A: workload anomalies"
[ ! -s build/appA.err ] || fail "A: unexpected stderr: $(cat build/appA.err)"
echo "PASS A: nominal run, job counts follow the release rules, trace accepted"

RTKS_AL_CEILING=3 run build/appB
grep -q "PROGRAM_ERROR in External_Event_Server" build/appB.err || fail "B: no PROGRAM_ERROR for EES"
[ "$(count build/appB EES)" -eq 0 ] || fail "B: EES completed a job on the wrong ceiling"
[ "$(count build/appB RP)" -ge 7 ] || fail "B: other tasks did not go on"
echo "PASS B: canonical ceiling 3: only EES ends with PROGRAM_ERROR, the other tasks go on"

# C: release-rule switch: OCP_EVERY=3 (the rule of the predecessors' Table 16): OCP at RP jobs 2, 5, 8
taskset -c $CPU build/rtks_app 8 756 278 139 3 > build/appC.csv 2> build/appC.err &
app=$!
sleep 1.5
kill -USR1 "$app" 2>/dev/null
wait "$app"
[ "$(count build/appC OCP)" -eq 3 ] || fail "C: OCP jobs $(count build/appC OCP) with OCP_EVERY=3 (RP jobs 2, 5, 8)"
grep -q "^P,1,3" build/appC.csv || fail "C: release rule not recorded in the trace"
python3 -I "$AN" build/appC.csv 2>&1 | grep -q "NON-ARCHIVE" || fail "C: analyzer does not flag the deviation"
echo "PASS C: OCP_EVERY=3 releases OCP at RP jobs 2, 5, 8, recorded in the trace and flagged as a deviation"
