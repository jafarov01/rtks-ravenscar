// E3: run-time overhead micro-benchmarks (the terms of L13 s.306), C++ side.
// The Ada side is ada-baseline/src/e3.adb with the SAME definitions and output.
//
//   e3 ja [N=10000] [PERIOD_MS=10]   activation jitter J_A: lateness of an absolute
//                                    periodic wake-up of a task with an empty body
//   e3 ts [N=100000]                 cost of a suspension call that does not block
//                                    (set_true then suspend_until_true on the same
//                                    object), minus the cost of two clock reads
//   e3 handoff [N=20000]             suspend/resume hand-off between two tasks of
//                                    different priority through suspension objects:
//                                    half of the round trip = CS2 + TS + CS1 + the
//                                    wake-up path (a combined figure, not CS1 or CS2)
//   e3 gaps [SECONDS=10] [THRESH_NS=1000]
//                                    interference: a busy loop at the priority of EES
//                                    (SCHED_FIFO 12, below the thread at 99 and the
//                                    threaded IRQs at 50) reads the clock back to
//                                    back; every gap above the threshold is an
//                                    interruption by whatever runs above priority 12
//                                    (tick, IRQs, the thread at 99): I_clock and
//                                    I_extInt of the host together
// Output (ns): E3,<name>,<n>,<min>,<median>,<p99>,<p999>,<max>
// Run pinned and real-time like the application: taskset -c CPU e3 ... (needs
// SCHED_FIFO privileges; threads are created at the application's priorities).
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "../src/rt.hpp"
#include "../src/trace.hpp"

namespace {
using Samples = std::vector<long long>;

void report(const char* name, Samples& v) {
  if (v.empty()) {
    std::printf("E3,%s,0,,,,,\n", name);
    return;
  }
  std::sort(v.begin(), v.end());
  auto q = [&](double p) { return v[std::min(v.size() - 1, static_cast<size_t>(p * (v.size() - 1) + 0.5))]; };
  std::printf("E3,%s,%zu,%lld,%lld,%lld,%lld,%lld\n", name, v.size(), v.front(),
              q(0.5), q(0.99), q(0.999), v.back());
}

int g_cpu = 0;
long g_n = 0, g_arg2 = 0;
Samples g_out;

// ---- J_A ---------------------------------------------------------------------
void* ja_main(void*) {
  const long long period = g_arg2 * 1000000LL;
  long long next = rt::now_ns() + 5 * period;
  rt::sleep_until_ns(next);   // settle
  for (long i = 0; i < g_n; ++i) {
    next += period;
    rt::sleep_until_ns(next);
    g_out.push_back(rt::now_ns() - next);
  }
  return nullptr;
}

// ---- TS --------------------------------------------------------------------------
void* ts_main(void*) {
  rt::SuspensionObject so;
  Samples clock_cost; clock_cost.reserve(g_n);
  for (long i = 0; i < g_n; ++i) {   // cost of two back-to-back clock reads
    const long long a = rt::now_ns();
    const long long b = rt::now_ns();
    clock_cost.push_back(b - a);
  }
  std::sort(clock_cost.begin(), clock_cost.end());
  const long long cc = clock_cost[clock_cost.size() / 2];
  for (long i = 0; i < g_n; ++i) {
    so.set_true();
    const long long a = rt::now_ns();
    so.suspend_until_true();
    const long long b = rt::now_ns();
    g_out.push_back(std::max(0LL, b - a - cc));
  }
  std::printf("E3,clock_read_pair,%zu,%lld,%lld,%lld,%lld,%lld\n", clock_cost.size(),
              clock_cost.front(), cc, clock_cost[clock_cost.size() * 99 / 100],
              clock_cost[clock_cost.size() * 999 / 1000], clock_cost.back());
  return nullptr;
}

// ---- hand-off ------------------------------------------------------------------------
rt::SuspensionObject g_so_a, g_so_b;
std::atomic<bool> g_stop{false};
void* handoff_b(void*) {
  for (;;) {
    g_so_b.suspend_until_true();
    if (g_stop) return nullptr;
    g_so_a.set_true();
  }
}
void* handoff_a(void*) {
  for (long i = 0; i < g_n + 200; ++i) {
    const long long t0 = rt::now_ns();
    g_so_b.set_true();            // B (higher priority) preempts here
    g_so_a.suspend_until_true();  // ... and wakes A again
    const long long t1 = rt::now_ns();
    if (i >= 200) g_out.push_back((t1 - t0) / 2);
  }
  g_stop = true;
  g_so_b.set_true();
  return nullptr;
}

// ---- gaps ----------------------------------------------------------------------------
void* gaps_main(void*) {
  Samples gaps(200000), between(200000);
  gaps.clear(); between.clear();
  const long long end = rt::now_ns() + g_n * 1000000000LL;
  const long long thr = g_arg2;
  long long prev = rt::now_ns();

  long long last_gap_at = 0;
  for (;;) {
    const long long t = rt::now_ns();
    const long long d = t - prev;
    if (d > thr) {
      if (gaps.size() == 200000) std::exit(3);
      gaps.push_back(d);
      if (last_gap_at) between.push_back(t - last_gap_at);
      last_gap_at = t;
    }
    prev = t;
    if (t >= end) break;
  }
  g_out = gaps;
  report("gap_duration", gaps);
  report("gap_interval", between);
  std::printf("E3,gap_count_per_s,%zu,%.3f,,,,\n", gaps.size(),
              static_cast<double>(gaps.size()) / static_cast<double>(g_n));
  g_out.clear();
  return nullptr;
}

void* action_main(void*) {
  rt::CeilingMutex ceiling(10); // Ada ceiling 9 mapped to Linux 10
  rt::prime_ceiling_locking();
  volatile unsigned counter = 0;
  const bool probe = g_arg2 != 0;
  for (int i = 0; i < g_n + 100; ++i) {
    auto before = rt::now_ns();
    if (probe) {
      trace::job_start(trace::Task::RP, before);
      trace::job_end(trace::Task::RP);
    } else {
      rt::Guard guard(ceiling);
      ++counter;
    }
    auto elapsed = rt::now_ns() - before;
    if (i >= 100) g_out.push_back(elapsed);
  }
  return nullptr;
}

pthread_t run(const char* name, int prio, void* (*fn)(void*)) {
  pthread_t t;
  rt::ThreadSpec spec{name, prio, g_cpu, fn, nullptr};
  if (int e = rt::start_thread(&t, spec)) {
    std::fprintf(stderr, "cannot start %s (errno %d): real-time privileges missing\n", name, e);
    std::exit(1);
  }
  return t;
}
}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) { std::fprintf(stderr, "usage: e3 ja|ts|handoff|gaps [args]\n"); return 2; }
  cpu_set_t set;
  CPU_ZERO(&set);
  if (sched_getaffinity(0, sizeof(set), &set) == 0)
    for (int c = 0; c < CPU_SETSIZE; ++c) if (CPU_ISSET(c, &set)) { g_cpu = c; break; }
  if (rt::lock_memory()) return 4;
  const char* mode = argv[1];
  if (!std::strcmp(mode, "action") || !std::strcmp(mode, "probe")) {
    g_n = 3000;
    g_arg2 = !std::strcmp(mode, "probe");
    g_out.reserve(g_n);
    pthread_join(run(mode, rt::kPrioRP, action_main), nullptr);
    report(mode, g_out);
  } else if (!std::strcmp(mode, "ja")) {
    g_n = argc > 2 ? std::atol(argv[2]) : 10000;
    g_arg2 = argc > 3 ? std::atol(argv[3]) : 10;
    g_out.reserve(g_n);
    pthread_join(run("ja", rt::kPrioRP, ja_main), nullptr);
    report("J_A", g_out);
  } else if (!std::strcmp(mode, "ts")) {
    g_n = argc > 2 ? std::atol(argv[2]) : 100000;
    g_out.reserve(g_n);
    pthread_join(run("ts", rt::kPrioRP, ts_main), nullptr);
    report("TS_no_block", g_out);
  } else if (!std::strcmp(mode, "handoff")) {
    g_n = argc > 2 ? std::atol(argv[2]) : 20000;
    g_out.reserve(g_n);
    pthread_t b = run("hand-b", rt::kPrioEES, handoff_b);
    pthread_t a = run("hand-a", rt::kPrioRP, handoff_a);
    pthread_join(a, nullptr);
    pthread_join(b, nullptr);
    report("handoff_half_round_trip", g_out);
  } else if (!std::strcmp(mode, "gaps")) {
    g_n = argc > 2 ? std::atol(argv[2]) : 10;
    g_arg2 = argc > 3 ? std::atol(argv[3]) : 1000;
    pthread_join(run("gaps", rt::kPrioEES, gaps_main), nullptr);
  } else {
    std::fprintf(stderr, "unknown mode %s\n", mode);
    return 2;
  }
  return 0;
}
