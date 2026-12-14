// calibrate (C++): same usage and output as ada-baseline/src/calibrate.adb
//   calibrate [REPS=200 [K1 K2 ...]]    default K: 100 278 756 1000 3000
//   E,<K>,<Sum>,<Check>                 result of an untimed call (equivalence)
//   C,<K>,<reps>,<wall_min>,<wall_median>,<wall_p99>,<wall_max>,<cpu_median>
// Run on the measurement host pinned and real-time:
//   taskset -c 0 chrt -f 50 calibrate 500
// tools/calibrate_fit.py (shared with Ada) turns the output into loads.
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "../src/trace.hpp"
#include "../src/whetstone.hpp"

static void measure(unsigned k, int reps) {
  const int warm_up = 10;
  std::vector<long long> wall, cpu;
  wall.reserve(reps);
  cpu.reserve(reps);
  for (int r = 1; r <= warm_up + reps; ++r) {
    const long long t0 = trace::now_ns();
    const long long c0 = trace::cpu_ns();
    whet::small_whetstone(k);
    const long long t1 = trace::now_ns();
    const long long c1 = trace::cpu_ns();
    if (r > warm_up) {
      wall.push_back(t1 - t0);
      cpu.push_back(c1 - c0);
    }
  }
  whet::small_whetstone(k);   // untimed: results for the equivalence check
  std::printf("E,%u,%.6g,%.6g\n", k, static_cast<double>(whet::last_result()),
              static_cast<double>(whet::last_check()));
  std::sort(wall.begin(), wall.end());
  std::sort(cpu.begin(), cpu.end());
  const int n = reps;
  std::printf("C,%u,%d,%lld,%lld,%lld,%lld,%lld\n", k, n, wall[0],
              wall[(n + 1) / 2 - 1], wall[std::max(1, (n * 99) / 100) - 1],
              wall[n - 1], cpu[(n + 1) / 2 - 1]);
}

int main(int argc, char** argv) {
  int reps = 200;
  if (argc >= 2) reps = std::min(10000, std::max(1, std::atoi(argv[1])));
  std::printf("# calibrate (C++): small_whetstone, nanoseconds\n");
  if (argc >= 3) {
    for (int i = 2; i < argc; ++i) measure(std::atoi(argv[i]), reps);
  } else {
    for (unsigned k : {100u, 278u, 756u, 1000u, 3000u}) measure(k, reps);
  }
  std::printf("# anomalies in Small_Whetstone (must be 0): %u\n",
              whet::anomalies());
  return whet::anomalies() == 0 ? 0 : 1;
}
