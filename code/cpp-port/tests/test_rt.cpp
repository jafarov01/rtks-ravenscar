// P2 tests of the platform layer (experiment E1 evidence). Needs real-time
// privileges (root, or CAP_SYS_NICE with rtprio 99); without them the
// program prints SKIP and exits with 77.
//   T1  threads are SCHED_FIFO at the requested priority, pinned to one CPU
//   T2  ceiling locking refuses a caller above the ceiling (Ada: Program_Error)
//   T3  ceiling locking really applies IPCP: a mid-priority task cannot run
//       inside the critical section of a low-priority one; the control with
//       a plain mutex shows it could (so the test discriminates)
//   T4  absolute periodic release: no cumulative drift
//   T5  protected object: at most one queued caller
//   T6  interrupt thread receives the emulated interrupt
//   T7  memory locking (reported, not required here)
//   T8  mirror of Detect_Blocking: delay, nested call, suspension inside a
//       protected action are detected (debug build of rt)
// Tolerances for timing (T4, T6) are generous because the test also runs in a
// virtual machine: RT_TOL_MS (default 30). The measurement host must pass
// with RT_TOL_MS=2.
#include <sched.h>
#include <signal.h>
#include <unistd.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>

#include "../src/rt.hpp"

namespace {

int g_failures = 0;
#define CHECK(cond, ...)                                  \
  do {                                                    \
    if (cond) {                                           \
      std::printf("  ok    " __VA_ARGS__);                \
      std::printf("\n");                                  \
    } else {                                              \
      std::printf("  FAIL  " __VA_ARGS__);                \
      std::printf("\n");                                  \
      ++g_failures;                                       \
    }                                                     \
  } while (0)

const int kCpu = std::getenv("RTKS_CPU") ? std::atoi(std::getenv("RTKS_CPU")) : 0;
constexpr int64_t kMs = 1000000;

void spin_ns(int64_t d) {
  const int64_t end = rt::now_ns() + d;
  while (rt::now_ns() < end) {
  }
}

int set_self_priority(int prio) {
  sched_param sp;
  sp.sched_priority = prio;
  return pthread_setschedparam(pthread_self(), SCHED_FIFO, &sp);
}

// ---- T1 -----------------------------------------------------------------
struct Info {
  int policy = -1, prio = -1, cpu = -1, mask_cpus = -1;
};
void* info_entry(void* p) {
  auto* i = static_cast<Info*>(p);
  i->policy = sched_getscheduler(0);
  sched_param sp;
  sched_getparam(0, &sp);
  i->prio = sp.sched_priority;
  i->cpu = sched_getcpu();
  cpu_set_t set;
  sched_getaffinity(0, sizeof(set), &set);
  i->mask_cpus = CPU_COUNT(&set);
  return nullptr;
}

void t1_fifo_and_affinity() {
  std::printf("T1 SCHED_FIFO and affinity\n");
  const int prios[] = {rt::kPrioALR, rt::kPrioOCP, rt::kPrioRP, rt::kPrioEES};
  for (int pr : prios) {
    Info info;
    pthread_t t;
    rt::ThreadSpec spec{"t1", pr, kCpu, info_entry, &info};
    const int e = rt::start_thread(&t, spec);
    CHECK(e == 0, "thread of priority %d created (errno %d)", pr, e);
    if (e) continue;
    pthread_join(t, nullptr);
    CHECK(info.policy == SCHED_FIFO && info.prio == pr,
          "priority %d: policy FIFO=%d prio=%d", pr, info.policy == SCHED_FIFO,
          info.prio);
    CHECK(info.mask_cpus == 1 && info.cpu == kCpu,
          "priority %d pinned: mask has %d cpu, running on %d", pr,
          info.mask_cpus, info.cpu);
  }
}

// ---- T2 -----------------------------------------------------------------
struct LockTry {
  rt::CeilingMutex* m;
  int result = -1;
};
void* lock_try_entry(void* p) {
  auto* l = static_cast<LockTry*>(p);
  l->result = l->m->lock();
  if (l->result == 0) l->m->unlock();
  return nullptr;
}
void t2_ceiling_refusal() {
  std::printf("T2 ceiling locking refuses a caller above the ceiling\n");
  // The canonical ceiling of Activation_Log was 3: EES (11) must be refused.
  rt::CeilingMutex low(rt::kCeilCanonicalActivationLog), ok(rt::kCeilActivationLog);
  LockTry a{&low}, b{&ok}, c{&ok};
  pthread_t t;
  rt::ThreadSpec s1{"ees", rt::kPrioEES, kCpu, lock_try_entry, &a};
  rt::start_thread(&t, s1);
  pthread_join(t, nullptr);
  CHECK(a.result == EINVAL, "EES on the canonical ceiling (Ada 3) is refused (%d)",
        a.result);
  rt::ThreadSpec s2{"ees", rt::kPrioEES, kCpu, lock_try_entry, &b};
  rt::start_thread(&t, s2);
  pthread_join(t, nullptr);
  CHECK(b.result == 0, "EES on the corrected ceiling (Ada 11) is accepted");
  rt::ThreadSpec s3{"alr", rt::kPrioALR, kCpu, lock_try_entry, &c};
  rt::start_thread(&t, s3);
  pthread_join(t, nullptr);
  CHECK(c.result == 0, "ALR on the ceiling of Ada 11 is accepted");
}

// ---- T3 -----------------------------------------------------------------
struct Inversion {
  pthread_mutex_t* m;
  std::atomic<bool> in_cs{false};
  std::atomic<int64_t> low_unlock{0}, mid_start{0};
};
void* low_entry(void* p) {
  auto* v = static_cast<Inversion*>(p);
  pthread_mutex_lock(v->m);
  v->in_cs = true;
  spin_ns(40 * kMs);
  v->low_unlock = rt::now_ns();
  pthread_mutex_unlock(v->m);
  return nullptr;
}
void* mid_entry(void* p) {
  auto* v = static_cast<Inversion*>(p);
  v->mid_start = rt::now_ns();
  spin_ns(2 * kMs);
  return nullptr;
}
// Returns true when the mid-priority task started BEFORE the low one left
// its critical section.
bool mid_ran_inside_cs(pthread_mutex_t* m) {
  Inversion v;
  v.m = m;
  pthread_t lo, mi;
  rt::ThreadSpec sl{"low", rt::kPrioALR, kCpu, low_entry, &v};
  rt::start_thread(&lo, sl);
  rt::sleep_until_ns(rt::now_ns() + 10 * kMs);   // main (20) sleeps, low runs
  CHECK(v.in_cs.load(), "low task is inside its critical section when the mid task is created");
  rt::ThreadSpec sm{"mid", rt::kPrioOCP, kCpu, mid_entry, &v};
  rt::start_thread(&mi, sm);
  pthread_join(lo, nullptr);
  pthread_join(mi, nullptr);
  return v.mid_start.load() < v.low_unlock.load();
}
void t3_ipcp_effect() {
  std::printf("T3 ceiling locking applies IPCP (priority boost)\n");
  rt::CeilingMutex ipcp(rt::kCeilRequestBuffer);
  const bool with_ipcp = mid_ran_inside_cs(ipcp.native());
  CHECK(!with_ipcp,
        "ceiling (Ada 9): the OCP-priority task does not run inside the section "
        "of an ALR-priority task");
  pthread_mutex_t plain;
  pthread_mutex_init(&plain, nullptr);
  const bool control = mid_ran_inside_cs(&plain);
  CHECK(control,
        "control, plain mutex: the OCP-priority task preempts it (the test "
        "discriminates)");
  pthread_mutex_destroy(&plain);
}

// ---- T4 -----------------------------------------------------------------
struct Periodic {
  int64_t period;
  int n;
  int64_t first_planned = 0;
  int64_t max_late = 0, last_late = 0;
};
void* periodic_entry(void* p) {
  auto* s = static_cast<Periodic*>(p);
  const int64_t start = rt::now_ns();
  s->first_planned = start + s->period;
  for (int k = 1; k <= s->n; ++k) {
    const int64_t planned = start + k * s->period;
    rt::sleep_until_ns(planned);
    const int64_t late = rt::now_ns() - planned;
    if (late > s->max_late) s->max_late = late;
    s->last_late = late;
    spin_ns(2 * kMs);   // work that would accumulate drift with a relative sleep
  }
  return nullptr;
}
void t4_periodic(int64_t tol_ns) {
  std::printf("T4 absolute periodic release, no cumulative drift\n");
  Periodic s{10 * kMs, 30};
  pthread_t t;
  rt::ThreadSpec spec{"periodic", rt::kPrioRP, kCpu, periodic_entry, &s};
  rt::start_thread(&t, spec);
  pthread_join(t, nullptr);
  CHECK(s.max_late < tol_ns, "max lateness %.3f ms < %.1f ms",
        s.max_late / 1e6, tol_ns / 1e6);
  CHECK(s.last_late < tol_ns,
        "lateness after 30 periods %.3f ms (no accumulation)",
        s.last_late / 1e6);
}

// ---- T5 -----------------------------------------------------------------
struct Barrier {
  rt::ProtectedObject po{rt::kCeilRequestBuffer};
  bool flag = false;
  int result = -1;
};
void* waiter_entry(void* p) {
  auto* b = static_cast<Barrier*>(p);
  b->po.lock();
  b->result = b->po.wait_until([b] { return b->flag; });
  b->po.unlock();
  return nullptr;
}
void t5_single_waiter() {
  std::printf("T5 protected object: at most one queued caller\n");
  Barrier first;
  Barrier second_probe;   // the second caller uses the same object
  pthread_t a, b;
  rt::ThreadSpec sa{"waiter-a", rt::kPrioOCP, kCpu, waiter_entry, &first};
  rt::start_thread(&a, sa);
  rt::sleep_until_ns(rt::now_ns() + 20 * kMs);   // a is now queued
  // second caller on the SAME object: run it by hand in a thread
  struct Second { Barrier* shared; int result = -1; } sec{&first};
  auto second_entry = [](void* p) -> void* {
    auto* s = static_cast<Second*>(p);
    s->shared->po.lock();
    s->result = s->shared->po.wait_until([] { return false; });
    s->shared->po.unlock();
    return nullptr;
  };
  rt::ThreadSpec sb{"waiter-b", rt::kPrioOCP, kCpu, second_entry, &sec};
  rt::start_thread(&b, sb);
  pthread_join(b, nullptr);
  CHECK(sec.result == EBUSY, "second queued caller is refused (EBUSY=%d)",
        sec.result == EBUSY);
  first.po.lock();
  first.flag = true;
  first.po.notify();
  first.po.unlock();
  pthread_join(a, nullptr);
  CHECK(first.result == 0, "first caller released when the barrier opens");
  (void)second_probe;
}

// ---- T6 -----------------------------------------------------------------
std::atomic<int> g_irq_count{0};
std::atomic<int64_t> g_irq_arrival{0};
void irq_handler(void*, int64_t arrival) {
  g_irq_arrival = arrival;
  ++g_irq_count;
}
void t6_interrupt(int64_t tol_ns) {
  std::printf("T6 interrupt thread receives the emulated interrupt\n");
  rt::InterruptThread it;
  const int e = rt::start_interrupt_thread(it, kCpu, irq_handler, nullptr);
  CHECK(e == 0, "interrupt thread created (errno %d)", e);
  if (e) return;
  rt::sleep_until_ns(rt::now_ns() + 10 * kMs);
  for (int n = 1; n <= 2; ++n) {
    const int64_t sent = rt::now_ns();
    kill(getpid(), SIGUSR1);
    for (int i = 0; i < 1000 && g_irq_count.load() < n; ++i)
      rt::sleep_until_ns(rt::now_ns() + kMs);
    CHECK(g_irq_count.load() == n, "interrupt %d handled", n);
    const int64_t lat = g_irq_arrival.load() - sent;
    CHECK(lat >= 0 && lat < tol_ns, "arrival stamp %.3f ms after the send",
          lat / 1e6);
    rt::sleep_until_ns(rt::now_ns() + 10 * kMs);
  }
  rt::stop_interrupt_thread(it);
}

// ---- T8 -----------------------------------------------------------------
std::atomic<int> g_viol{0};
const char* g_viol_op = "";
void on_violation(const char* op) {
  ++g_viol;
  g_viol_op = op;
}
void t8_detect_blocking() {
  std::printf("T8 mirror of Detect_Blocking (debug build of rt)\n");
  rt::set_violation_handler(on_violation);
  rt::CeilingMutex a(rt::kCeilRequestBuffer), b(rt::kCeilRequestBuffer);
  g_viol = 0;
  rt::sleep_until_ns(rt::now_ns() + kMs);
  CHECK(g_viol == 0, "an absolute delay outside a protected action is allowed");
  a.lock();
  CHECK(rt::protected_depth() == 1, "inside a protected action: depth 1");
  rt::sleep_until_ns(rt::now_ns() + kMs);
  CHECK(g_viol == 1, "absolute delay inside a protected action is detected");
  a.unlock();
  CHECK(rt::protected_depth() == 0, "after the action: depth 0");
  g_viol = 0;
  a.lock();
  b.lock();
  CHECK(g_viol == 1, "nested protected call is detected");
  b.unlock();
  a.unlock();
  g_viol = 0;
  rt::SuspensionObject so;
  so.set_true();
  a.lock();
  so.suspend_until_true();   // state already true: returns at once
  CHECK(g_viol == 1, "suspension-object wait inside a protected action is detected");
  a.unlock();
  g_viol = 0;
  rt::ProtectedObject po(rt::kCeilRequestBuffer);
  po.lock();
  const int r = po.wait_until([] { return true; });   // entry call, barrier open
  po.unlock();
  CHECK(r == 0 && g_viol == 0, "an entry call (barrier wait) is not a violation");
  rt::set_violation_handler(nullptr);
}

}  // namespace

int main() {
  int64_t tol = 30 * kMs;
  if (const char* s = std::getenv("RT_TOL_MS")) tol = std::atoll(s) * kMs;
  rt::block_interrupt_signal();     // before any thread exists
  if (rt::pin_current_thread(kCpu) != 0) std::printf("note: cannot pin main\n");
  if (set_self_priority(20) != 0) {
    std::printf("SKIP: no real-time privileges (need root or CAP_SYS_NICE and "
                "rtprio 99)\n");
    return 77;
  }
  std::printf("rt tests, one CPU (%d), timing tolerance %.1f ms\n", kCpu,
              tol / 1e6);
  t1_fifo_and_affinity();
  t2_ceiling_refusal();
  t3_ipcp_effect();
  t4_periodic(tol);
  set_self_priority(rt::kPrioRP);   // below the ceiling of the objects used next
  t5_single_waiter();
  t6_interrupt(tol);
  t8_detect_blocking();
  std::printf("T7 memory locking\n");
  const int m = rt::lock_memory();
  std::printf("  %s  mlockall -> %d (%s)\n", m == 0 ? "ok  " : "WARN", m,
              m == 0 ? "locked" : "not locked: needs IPC_LOCK / memlock limit");
  std::printf(g_failures ? "FAILED: %d check(s)\n" : "ALL RT TESTS PASSED\n",
              g_failures);
  return g_failures ? 1 : 0;
}
