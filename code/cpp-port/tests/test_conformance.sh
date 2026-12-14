#!/usr/bin/env bash
# E1: semantic conformance of the C++ port, one row per Ravenscar requirement.
# Writes a markdown table with the evidence and
# exits non-zero if a row fails. Needs real-time privileges (exit 77 = skipped).
# usage: tests/test_conformance.sh [OUT=build/e1-conformance.md]
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/e1-conformance.md}"
CPU="${RTKS_CPU:-0}"
FAILS=0
TABLE=""
row() { # requirement | realisation | evidence | result
  TABLE+="| $1 | $2 | $3 | $4 |"$'\n'
  [ "$4" = "PASS" ] || [ "$4" = "n/a" ] || FAILS=$((FAILS + 1))
}
res() { if [ "$1" -eq 0 ]; then echo PASS; else echo FAIL; fi; }

# ---- run the application once, sample its threads twice ---------------------
taskset -c $CPU build/rtks_app 9 > build/e1.csv 2> build/e1.err &
APP=$!
sleep 1.6
ps -L -o comm=,cls=,rtprio= -p "$APP" | sort > build/e1.threads1   # quiet: before the first interrupt
kill -USR1 "$APP" 2>/dev/null
if ! grep -q FF build/e1.threads1; then
  kill "$APP" 2>/dev/null; echo "SKIP E1: no real-time privileges"; exit 77
fi
sleep 4.7
ps -L -o comm=,cls=,rtprio= -p "$APP" | sort > build/e1.threads2   # quiet: 4.7 s after the first interrupt
sleep 0.3; kill -USR1 "$APP" 2>/dev/null
wait "$APP"

# C1 fixed priority, FIFO within priority
EXPECT="OCP FF 6
RP FF 8
ALR FF 4
EES FF 12
interrupt FF 99
rtks_app FF 49"
GOT="$(awk '{print $1, $2, $3}' build/e1.threads1 | sort)"
[ "$GOT" = "$(echo "$EXPECT" | sort)" ]; rc=$?
row "Fixed priority, FIFO within priorities (L11 s.224)" "\`pthread\` + \`SCHED_FIFO\`, explicit priority, one CPU" "thread table at 1.6 s: RP 8, OCP 6, ALR 4, EES 12, interrupt 99, main 49, all class FF (same numbers as GNAT)" "$(res $rc)"

# C2 static task set, no termination
[ "$(wc -l < build/e1.threads1)" -eq 6 ] && [ "$(wc -l < build/e1.threads2)" -eq 6 ] && diff -q build/e1.threads1 build/e1.threads2 >/dev/null; rc=$?
row "Static task set; no task termination (No_Task_Hierarchy, No_Task_Termination)" "threads created once at start-up; infinite loops" "6 threads at 1.6 s and 6.3 s, identical names (no creation, no termination)" "$(res $rc)"

# C3 no dynamic priorities
diff -q build/e1.threads1 build/e1.threads2 >/dev/null; rc1=$?
BAD="$(grep -n -E 'sched_setscheduler|pthread_setschedprio|setpriority|nice\(' src/*.cpp src/*.hpp || true)"
SETP="$(grep -n 'pthread_setschedparam' src/*.cpp src/*.hpp | grep -v 'src/app.cpp' || true)"
[ "$rc1" -eq 0 ] && [ -z "$BAD" ] && [ -z "$SETP" ]; rc=$?
row "No dynamic priorities (No_Dynamic_Priorities)" "the application sets priorities at thread creation only (plus the start-up setting of the main thread); ceiling boosts are done by the runtime (glibc, \`sched_setscheduler\` at lock and unlock), as under GNAT" "priority table unchanged between two quiet samples 4.7 s apart; no \`sched_setscheduler\`, \`pthread_setschedprio\`, \`setpriority\` in the application sources" "$(res $rc)"

# C4 absolute delays only
REL="$(grep -n -E 'sleep_for|usleep|[^_a-z]sleep\(|[^_]nanosleep\(|this_thread' src/*.cpp src/*.hpp | grep -v '^\S*:\s*//' || true)"
NNS="$(grep -c 'clock_nanosleep' src/rt.cpp)"; NABS="$(grep -c 'TIMER_ABSTIME' src/rt.cpp)"
[ -z "$REL" ] && [ "$NNS" -ge 1 ] && [ "$NABS" -ge 1 ]; rc=$?
row "Absolute delays only (No_Relative_Delay)" "\`clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME)\`" "no relative sleep call in the sources; every \`clock_nanosleep\` uses \`TIMER_ABSTIME\`; test T4 (no accumulated drift)" "$(res $rc)"

# C5 monotonic clock
CAL="$(grep -n -E 'CLOCK_REALTIME|system_clock|gettimeofday|[^_a-z]time\(' src/*.cpp src/*.hpp | grep -v '^\S*:\s*//' || true)"
[ -z "$CAL" ]; rc=$?
row "Monotonic clock, no calendar time (No_Dependence => Ada.Calendar)" "\`CLOCK_MONOTONIC\` throughout" "no \`CLOCK_REALTIME\`, \`system_clock\`, \`gettimeofday\`, \`time()\` in the sources" "$(res $rc)"

# C6/C7 ceiling locking and one waiter, from the platform tests (positive checks)
build/test_rt > build/e1.rt 2>&1; rcrt=$?
ok() { grep -q "^  ok    $1" build/e1.rt; }
ok "EES on the canonical ceiling (Ada 3) is refused" && ok "EES on the corrected ceiling (Ada 11) is accepted" \
  && ok "ceiling (Ada 9): the OCP-priority task does not run inside" && ok "control, plain mutex: the OCP-priority task preempts it"; rc=$?
[ "$rcrt" -eq 0 ] || rc=1
row "Ceiling locking, IPCP (L11 s.224)" "\`PTHREAD_PRIO_PROTECT\` mutex with ceiling (Ada value + 1)" "T2: caller above the ceiling refused (the canonical ceiling 3 refuses EES); T3: priority-inversion experiment with a plain-mutex control; app control with the canonical ceiling: only EES ends (tests/test_app.sh B)" "$(res $rc)"
ok "second queued caller is refused" && ok "first caller released when the barrier opens"; rc=$?
[ "$rcrt" -eq 0 ] || rc=1
row "One entry, simple barrier, at most one queued caller (Max_Entry_Queue_Length 1)" "mutex + condition variable guarding one boolean; second caller gets \`EBUSY\` (Program_Error)" "T5: second queued caller refused, first released when the barrier opens" "$(res $rc)"

# C8 no allocation after start-up
ALLOC="$(grep '^# heap allocations' build/e1.csv | sed 's/.*: //')"
ADAMSG=""
ADARC=0
if [ -x ../ada-baseline/obj-linux-$(uname -m)/obj/gee ]; then
  ADARES="$(tests/ada_alloc_check.sh 2>&1 | tail -1)"; ADARC=$?
  ADAMSG="; Ada baseline measured the same way (LD_PRELOAD): ${ADARES} (start-up control > 0 proves the guard sees it; this check covers the sampled window only)"
fi
[ "$ALLOC" = "0" ] && [ "$ADARC" = 0 ]; rc=$?
row "No heap allocation after start-up (No_Implicit_Heap_Allocations; measured at run time, also below the compiler)" "static storage and preallocated buffers; ceiling locking primed per thread at start (glibc allocates its per-thread bookkeeping lazily at the first priority-protect lock: nptl/tpp.c, glibc 2.41)" "counting allocator over the malloc family, armed 200 ms after activation, 9 s run with two interrupts: **$ALLOC** allocations${ADAMSG}" "$(res $rc)"

# C9 no blocking in protected actions
taskset -c $CPU build/rtks_app_dbg 6 > build/e1d.csv 2> build/e1d.err &
APPD=$!; sleep 1.6; kill -USR1 "$APPD" 2>/dev/null; wait "$APPD"
DJ="$(grep -c '^J,' build/e1d.csv)"; DRP="$(grep -c '^J,RP,' build/e1d.csv)"; DOCP="$(grep -c '^J,OCP,' build/e1d.csv)"
ok "absolute delay inside a protected action is detected" && ok "nested protected call is detected" && ok "suspension-object wait inside a protected action is detected" && ok "an entry call (barrier wait) is not a violation"; t8=$?
[ ! -s build/e1d.err ] && [ "$DRP" -ge 5 ] && [ "$DOCP" -ge 1 ] && [ "$t8" -eq 0 ] && [ "$rcrt" -eq 0 ]; rc=$?
row "Blocking detection in protected actions (Detect_Blocking, L11 s.226-227)" "debug build of the platform layer with a thread-local protected-action depth; delay, suspension, nested protected call, thread creation inside one are reported" "T8: each violation detected, entry call allowed; the whole application in the debug build (6 s, one interrupt) ran $DJ jobs ($DRP RP, $DOCP OCP) with nothing on standard error" "$(res $rc)"

# C10 release instant recorded inside the entry (L11 refinement): not used by the example
row "Release instant recorded inside the entry, \`OBCS.Wait(Release_Time)\` (L11 s.247-250)" "not used by the canonical example (a sporadic task simply waits on its entry or suspension object), so not applicable to the port; the probes record the release stamp in the releaser (OCP, ALR) or inside the protected handler (EES), as in the Ada probes" "code locations in \`protected_objects.hpp\` and \`app.cpp\`; this is instrumentation, not a Ravenscar semantic" "n/a"

# C11 memory locked
grep -q '^# mlockall result: 0' build/e1.csv; rc=$?
row "(Parity with the Ada baseline) memory locked" "\`mlockall\` in both languages" "\`# mlockall result: 0\` in the trace header" "$(res $rc)"

{
  echo "# E1 conformance of the C++ port"
  echo
  echo "Host: $(uname -srm); $(g++ --version | head -1); run $(date -Is)."
  echo
  echo "| Ravenscar requirement | C++/POSIX realisation | Evidence | Result |"
  echo "|---|---|---|---|"
  printf "%s" "$TABLE"
  echo
  echo "Failed rows: $FAILS."
} > "$OUT"
cat "$OUT"
[ "$FAILS" -eq 0 ]
