// whetstone: the CPU-burning workload of the example, ported from the
// repaired Ada Production_Workload.Small_Whetstone (22 Nov 2026).
// Same arithmetic, same order of operations, 32-bit float like Ada's Float.
// It is only a calibrated CPU burner: load -> CPU time is calibrated per
// language and host to the SAME target job times (tools/calibrate_fit.py),
// we match utilisation, not iteration counts.
#pragma once

namespace whet {

// One call = kilo_whets iterations. Compiled at -O0 on purpose (see
// Makefile): at -O2 an optimiser may delete the computation.
void small_whetstone(unsigned kilo_whets);

// Anomalies seen so far: "Parameter error" branches taken (module 6 index
// out of range) and non-positive Log arguments. Must stay 0 (Ada:
// Exceptions_Seen / the "Parameter error" prints).
unsigned anomalies();

// Sinks of the last call, for the Ada/C++ equivalence check.
float last_result();   // Sum
float last_check();    // E1(1)+E1(2)+E1(3)+E1(4) after the last iteration

}  // namespace whet
