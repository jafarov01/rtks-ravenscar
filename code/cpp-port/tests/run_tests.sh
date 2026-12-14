#!/usr/bin/env bash
# P1 tests. Needs python3. Run from cpp-port/ after `make`.
#  1. the trace format of the C++ port is accepted by the shared analyzer and
#     gives the values known from the synthetic trace;
#  2. the C++ Whetstone computes the same numbers as the Ada one (given the
#     Ada output of `calibrate` in $ADA_EQ, lines "E,K,sum,check");
#  3. no anomalies in the workload.
set -euo pipefail
cd "$(dirname "$0")/.."
AN=../ada-baseline/tools/analyze_trace.py
fail() { echo "FAIL: $*" >&2; exit 1; }

build/trace_demo > build/demo.csv
out="$(python3 -I "$AN" build/demo.csv)"
echo "$out" | grep -q "implementation=cpp" || fail "header not read"
echo "$out" | grep -q "workload (kilo-whets) RP/OCP/ALR = 100/40/20" || fail "W record"
# RP: 2 jobs, 1 deadline miss (600 ms > 500 ms)
echo "$out" | awk '/^RP /{f=1} f&&/jobs 2 +deadline misses 1/{ok=1} END{exit !ok}' \
  || fail "RP jobs/misses"
echo "PASS 1: trace format accepted by the shared analyzer"

build/calibrate 5 100 1000 3000 10000 30000 > build/eq-cpp.txt
grep -q "anomalies in Small_Whetstone (must be 0): 0" build/eq-cpp.txt || fail "anomalies"
echo "PASS 3: no anomalies"

if [ -n "${ADA_EQ:-}" ]; then
  python3 -I tests/equivalence.py "$ADA_EQ" build/eq-cpp.txt
  echo "PASS 2: Ada and C++ Whetstone results agree"
else
  echo "SKIP 2: set ADA_EQ=<Ada calibrate output> for the equivalence check"
fi

# P2: platform layer (needs real-time privileges; exit 77 = skipped)
set +e
build/test_rt
rc=$?
set -e
if [ "$rc" -eq 77 ]; then echo "SKIP P2: no real-time privileges"; elif [ "$rc" -ne 0 ]; then fail "P2 rt tests"; else echo "PASS P2: platform layer"; fi

# P3: the application (needs real-time privileges)
set +e
tests/test_app.sh
rc=$?
set -e
if [ "$rc" -eq 77 ]; then echo "SKIP P3: no real-time privileges"; elif [ "$rc" -ne 0 ]; then fail "P3 application tests"; fi

# P4: E1 conformance table (needs real-time privileges)
set +e
tests/test_conformance.sh build/e1-conformance.md > build/e1.out 2>&1
rc=$?
set -e
if [ "$rc" -eq 77 ]; then echo "SKIP P4: no real-time privileges"; elif [ "$rc" -ne 0 ]; then cat build/e1.out; fail "P4 E1 conformance"; else echo "PASS P4: E1 conformance table, all rows pass (build/e1-conformance.md)"; fi
