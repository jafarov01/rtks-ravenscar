// C++ port of the Ravenscar Guide example (P3, 22 Nov 2026): four tasks,
// three protected objects, start-up synchronisation and main. Mirrors the
// Ada archive unit by unit:
//   regular_producer.adb / regular_producer_parameters.adb  -> rp_entry
//   on_call_producer.adb                                    -> ocp_entry, ocp_start
//   activation_log_reader.adb                               -> alr_entry, alr_signal
//   external_event_server.adb / _parameters.adb             -> ees_entry
//   activation_manager.adb (100 ms start offset)            -> g_activation
//   auxiliary.adb (release rules)                           -> due_activation, check_due
//   gee.adb (run N seconds, dump, exit)                     -> main
//
// usage: rtks_app [SECONDS [RP_LOAD OCP_LOAD ALR_LOAD [OCP_EVERY=5]]]   (same as `gee`)
// Environment: RTKS_CPU (default: first CPU of the affinity mask),
//              RTKS_AL_CEILING (Ada value of the Activation_Log ceiling,
//              default 11; 3 reproduces the canonical, wrong ceiling: the
//              E1 control, in which only External_Event_Server ends).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <sched.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>

#include "alloc_guard.hpp"
#include "protected_objects.hpp"
#include "rt.hpp"
#include "trace.hpp"
#include "whetstone.hpp"

namespace {

using trace::Task;
constexpr int64_t kMs = 1000000;
constexpr int64_t kStartOffset = 100 * kMs;   // Activation_Manager.Relative_Offset
constexpr int64_t kPeriodRP = 1000 * kMs;     // Regular_Producer_Period

int64_t g_start = 0;        // Activation_Manager.System_Start_Time
int64_t g_activation = 0;   // System_Start_Time + 100 ms
int g_rp_load = 756, g_ocp_load = 278, g_alr_load = 139;   // canonical loads
int g_ocp_every = 5;   // OCP released by every 5th RP job (archive); 3 = predecessors' Table 16

po::RequestBuffer g_requests;
po::EventQueue g_events;
po::ActivationLog* g_log = nullptr;
rt::SuspensionObject g_alr_flag;

// ---- auxiliary.adb ---------------------------------------------------------
// Due_Activation (Param = 2): counter mod 5 incremented, true when equal.
// Same as the Ada body: the 2nd, 7th, 12th, ... call for g_ocp_every = 5 (the
// archive); the 2nd, 5th, 8th, ... call for 3 (the rule of Table 16 of the
// predecessors).
bool due_activation() {
  static unsigned calls = 0;
  ++calls;
  return calls % g_ocp_every == 2 % g_ocp_every;
}
// Check_Due: run counter mod 1000, true when a multiple of 3.
bool check_due() {
  static unsigned run = 0;
  run = (run + 1) % 1000;
  return (run / 3) * 3 == run;
}

// ---- release points (stamps taken where the Ada ones are) ------------------
// On_Call_Producer.Start: request instant taken before the releasing call,
// kept only if the deposit is accepted.
bool ocp_start(int load) {
  const int64_t requested = trace::now_ns();
  const bool accepted = g_requests.deposit(load);
  if (accepted) trace::mark_release(Task::OCP, requested);
  return accepted;
}
// Activation_Log_Reader.Signal: stamp before Set_True.
void alr_signal() {
  trace::mark_release(Task::ALR, trace::now_ns());
  g_alr_flag.set_true();
}

// ---- tasks -------------------------------------------------------------------
void* rp_entry(void*) {
  rt::prime_ceiling_locking();   // before the steady state (see rt.hpp)
  int64_t next = g_activation;
  rt::sleep_until_ns(g_activation);                 // Activation_Cyclic
  for (;;) {
    trace::job_start(Task::RP, next);               // planned release
    next += kPeriodRP;
    // Regular_Producer_Operation
    whet::small_whetstone(static_cast<unsigned>(g_rp_load));
    if (due_activation()) {
      if (!ocp_start(g_ocp_load))
        std::fprintf(stderr, "Failed sporadic activation.\n");
    }
    if (check_due()) alr_signal();
    trace::job_end(Task::RP);
    rt::sleep_until_ns(next);                       // delay until Next_Time
  }
}

void* ocp_entry(void*) {
  rt::prime_ceiling_locking();   // before the steady state (see rt.hpp)
  rt::sleep_until_ns(g_activation);                 // Activation_Sporadic
  for (;;) {
    const int load = g_requests.extract();          // suspending entry call
    trace::job_start(Task::OCP);
    whet::small_whetstone(static_cast<unsigned>(load));
    trace::job_end(Task::OCP);
  }
}

// An Ada task whose operation raises an exception ends after its handler has
// printed a message; the other tasks go on. Same here.
void task_error(const char* task, const char* what, int err) {
  std::fprintf(stderr, "PROGRAM_ERROR in %s: %s (errno %d); the task ends\n",
               task, what, err);
}

void* alr_entry(void*) {
  rt::prime_ceiling_locking();   // before the steady state (see rt.hpp)
  rt::sleep_until_ns(g_activation);
  for (;;) {
    if (g_alr_flag.suspend_until_true() != 0)       // Wait
      rt::program_error("second waiter on the suspension object");
    trace::job_start(Task::ALR);
    whet::small_whetstone(static_cast<unsigned>(g_alr_load));
    unsigned counter;
    int64_t time;
    if (int e = g_log->read(counter, time)) {
      task_error("Activation_Log_Reader", "Activation_Log.Read refused", e);
      return nullptr;
    }
    trace::job_end(Task::ALR);
  }
}

void* ees_entry(void*) {
  rt::prime_ceiling_locking();   // before the steady state (see rt.hpp)
  rt::sleep_until_ns(g_activation);
  for (;;) {
    if (int e = g_events.wait()) {                  // suspending entry call
      task_error("External_Event_Server", "Event_Queue.Wait refused", e);
      return nullptr;
    }
    trace::job_start(Task::EES);
    // Server_Operation: Activation_Log.Write
    if (int e = g_log->write()) {
      task_error("External_Event_Server",
                 "Activation_Log.Write refused: caller priority above the "
                 "ceiling", e);
      return nullptr;
    }
    trace::job_end(Task::EES);
  }
}

void on_interrupt(void*, int64_t) { g_events.signal(); }

int first_allowed_cpu() {
  cpu_set_t set;
  if (sched_getaffinity(0, sizeof(set), &set) == 0)
    for (int c = 0; c < CPU_SETSIZE; ++c)
      if (CPU_ISSET(c, &set)) return c;
  return 0;
}

}  // namespace

int main(int argc, char** argv) {
  long seconds = argc > 1 ? std::atol(argv[1]) : 0;
  if (argc >= 5) {
    g_rp_load = std::atoi(argv[2]);
    g_ocp_load = std::atoi(argv[3]);
    g_alr_load = std::atoi(argv[4]);
  }
  if (argc >= 6) g_ocp_every = std::max(1, std::atoi(argv[5]));
  int cpu = first_allowed_cpu();
  if (const char* s = std::getenv("RTKS_CPU")) cpu = std::atoi(s);
  int al_ceiling = 11;
  if (const char* s = std::getenv("RTKS_AL_CEILING")) al_ceiling = std::atoi(s);

  rt::block_interrupt_signal();       // before any thread exists
  if (rt::pin_current_thread(cpu) != 0) std::fprintf(stderr, "warning: cannot pin main\n");
  sched_param sp;
  sp.sched_priority = 49;             // GNAT's environment task
  if (pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp) != 0)
    std::fprintf(stderr, "warning: main not SCHED_FIFO (no real-time privileges)\n");
  const int mlock_status = rt::lock_memory();
  trace::set_memory_lock_status(mlock_status);
  if (mlock_status != 0) std::fprintf(stderr, "warning: memory not locked (errno %d)\n", mlock_status);

  g_start = rt::now_ns();             // System_Start_Time
  g_activation = g_start + kStartOffset;
  static po::ActivationLog activation_log(al_ceiling + rt::kAdaToFifo);
  g_log = &activation_log;

  struct { const char* name; int prio; void* (*fn)(void*); } tasks[] = {
      {"RP", rt::kPrioRP, rp_entry},
      {"OCP", rt::kPrioOCP, ocp_entry},
      {"ALR", rt::kPrioALR, alr_entry},
      {"EES", rt::kPrioEES, ees_entry},
  };
  pthread_t th[4];
  for (int i = 0; i < 4; ++i) {
    rt::ThreadSpec spec{tasks[i].name, tasks[i].prio, cpu, tasks[i].fn, nullptr};
    if (int e = rt::start_thread(&th[i], spec)) {
      std::fprintf(stderr, "cannot start %s (errno %d): no real-time privileges, run invalid\n",
                   tasks[i].name, e);
      return 1;
    }
  }
  static rt::InterruptThread irq;
  if (int e = rt::start_interrupt_thread(irq, cpu, on_interrupt, nullptr)) {
    std::fprintf(stderr, "cannot start the interrupt thread (errno %d)\n", e);
    return 1;
  }

  if (seconds > 0) {
    // Start-up is over once the tasks have been released: from 200 ms after the
    // common activation instant every heap allocation is counted (E1).
    rt::sleep_until_ns(g_activation + 200 * kMs);
    alloc_guard::arm();
    rt::sleep_until_ns(g_start + seconds * 1000000000LL);
    alloc_guard::disarm();
    trace::stop();
    std::printf("# heap allocations after start-up (malloc family, counted from "
                "200 ms after activation): %lu\n", alloc_guard::count());
    trace::dump(g_start, g_rp_load, g_ocp_load, g_alr_load, whet::anomalies(),
                g_ocp_every);
    std::fflush(stdout);
    _exit(0);       // threads are infinite loops; do not run static destructors
  }
  for (;;) rt::sleep_until_ns(rt::now_ns() + 3600LL * 1000000000LL);
}
