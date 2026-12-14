#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "rt.hpp"

#include <sched.h>
#include <signal.h>
#include <sys/mman.h>
#include <time.h>

#include <cstdio>
#include <cstdlib>

namespace rt {

void program_error(const char* what) {
  std::fprintf(stderr, "PROGRAM_ERROR: %s\n", what);
  std::fflush(stderr);
  std::abort();
}

int64_t now_ns() {
  timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000000000LL + ts.tv_nsec;
}

namespace {
#ifdef RT_DETECT_BLOCKING
thread_local int t_depth = 0;
#endif
ViolationHandler g_handler = nullptr;
}  // namespace

void set_violation_handler(ViolationHandler h) { g_handler = h; }

void blocking_check(const char* operation) {
#ifdef RT_DETECT_BLOCKING
  if (t_depth > 0) {
    if (g_handler) g_handler(operation);
    else program_error(operation);
  }
#else
  (void)operation;
#endif
}

int protected_depth() {
#ifdef RT_DETECT_BLOCKING
  return t_depth;
#else
  return 0;
#endif
}

void sleep_until_ns(int64_t abs_ns) {
  blocking_check("absolute delay inside a protected action");
  timespec ts;
  ts.tv_sec = static_cast<time_t>(abs_ns / 1000000000LL);
  ts.tv_nsec = static_cast<long>(abs_ns % 1000000000LL);
  while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, nullptr) ==
         EINTR) {
  }
}

int lock_memory() {
  return mlockall(MCL_CURRENT | MCL_FUTURE) == 0 ? 0 : errno;
}

int pin_current_thread(int cpu) {
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(cpu, &set);
  return pthread_setaffinity_np(pthread_self(), sizeof(set), &set);
}

int start_thread(pthread_t* t, const ThreadSpec& spec) {
  blocking_check("thread creation inside a protected action");
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  int e = pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED);
  if (!e) e = pthread_attr_setschedpolicy(&attr, SCHED_FIFO);
  sched_param sp;
  sp.sched_priority = spec.priority;
  if (!e) e = pthread_attr_setschedparam(&attr, &sp);
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(spec.cpu, &set);
  if (!e) e = pthread_attr_setaffinity_np(&attr, sizeof(set), &set);
  if (!e) e = pthread_attr_setstacksize(&attr, 256 * 1024);
  if (!e) e = pthread_create(t, &attr, spec.entry, spec.arg);
  pthread_attr_destroy(&attr);
  if (!e && spec.name) pthread_setname_np(*t, spec.name);
  return e;
}

CeilingMutex::CeilingMutex(int ceiling) : ceiling_(ceiling) {
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  if (pthread_mutexattr_setprotocol(&a, PTHREAD_PRIO_PROTECT) != 0 ||
      pthread_mutexattr_setprioceiling(&a, ceiling) != 0 ||
      pthread_mutex_init(&m_, &a) != 0) {
    program_error("cannot create a PTHREAD_PRIO_PROTECT mutex");
  }
  pthread_mutexattr_destroy(&a);
}

CeilingMutex::~CeilingMutex() { pthread_mutex_destroy(&m_); }

void prime_ceiling_locking() {
  static CeilingMutex dummy(99);   // any ceiling >= every thread priority
  if (dummy.lock() == 0) dummy.unlock();
}

int CeilingMutex::lock() {
  blocking_check("nested protected call inside a protected action");
  const int e = pthread_mutex_lock(&m_);
#ifdef RT_DETECT_BLOCKING
  if (e == 0) ++t_depth;
#endif
  return e;
}
void CeilingMutex::unlock() {
#ifdef RT_DETECT_BLOCKING
  --t_depth;
#endif
  pthread_mutex_unlock(&m_);
}

ProtectedObject::ProtectedObject(int ceiling) : mutex_(ceiling) {
  pthread_cond_init(&cond_, nullptr);
}
ProtectedObject::~ProtectedObject() { pthread_cond_destroy(&cond_); }

SuspensionObject::SuspensionObject() {
  pthread_mutex_init(&m_, nullptr);    // default attributes: no ceiling
  pthread_cond_init(&c_, nullptr);
}
SuspensionObject::~SuspensionObject() {
  pthread_cond_destroy(&c_);
  pthread_mutex_destroy(&m_);
}
void SuspensionObject::set_true() {
  pthread_mutex_lock(&m_);
  state_ = true;
  pthread_cond_signal(&c_);
  pthread_mutex_unlock(&m_);
}
int SuspensionObject::suspend_until_true() {
  blocking_check("suspension-object wait inside a protected action");
  pthread_mutex_lock(&m_);
  if (waiting_) {
    pthread_mutex_unlock(&m_);
    return EBUSY;
  }
  waiting_ = true;
  while (!state_) pthread_cond_wait(&c_, &m_);
  state_ = false;
  waiting_ = false;
  pthread_mutex_unlock(&m_);
  return 0;
}

int block_interrupt_signal() {
  sigset_t set;
  sigemptyset(&set);
  sigaddset(&set, SIGUSR1);
  sigaddset(&set, SIGUSR2);
  return pthread_sigmask(SIG_BLOCK, &set, nullptr);
}

namespace {
void* interrupt_main(void* p) {
  auto* it = static_cast<InterruptThread*>(p);
  prime_ceiling_locking();
  sigset_t set;
  sigemptyset(&set);
  sigaddset(&set, SIGUSR1);   // the emulated interrupt
  sigaddset(&set, SIGUSR2);   // stop request
  for (;;) {
    int sig = 0;
    if (sigwait(&set, &sig) != 0) continue;
    const int64_t arrival = now_ns();   // first thing: the arrival instant
    if (sig == SIGUSR2) return nullptr;
    it->handler(it->arg, arrival);
  }
}
}  // namespace

int start_interrupt_thread(InterruptThread& it, int cpu, InterruptHandler h,
                           void* arg) {
  it.handler = h;
  it.arg = arg;
  ThreadSpec spec{"interrupt", kPrioInterrupt, cpu, interrupt_main, &it};
  return start_thread(&it.thread, spec);
}

void stop_interrupt_thread(InterruptThread& it) {
  pthread_kill(it.thread, SIGUSR2);
  pthread_join(it.thread, nullptr);
}

}  // namespace rt
