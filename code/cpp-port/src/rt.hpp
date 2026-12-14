// rt: platform layer of the C++ port (P2, 22 Nov 2026). Linux only.
// Each facility realises one Ravenscar semantic with a POSIX mechanism; see
// tests/test_rt.cpp for the corresponding checks.
//
//   Ravenscar                          here
//   fixed priority, FIFO within prio   pthread, SCHED_FIFO, explicit prio, 1 CPU
//   ceiling locking (IPCP)             CeilingMutex: PTHREAD_PRIO_PROTECT
//   protected object with one entry    ProtectedObject: mutex + condvar,
//                                      at most one queued caller
//   absolute delay                     sleep_until_ns: clock_nanosleep ABSTIME
//   interrupt handler                  interrupt thread waiting in sigwait
//   static task set                    threads created once, at start-up
#pragma once
#ifndef __linux__
#error "rt is Linux only (SCHED_FIFO, PTHREAD_PRIO_PROTECT, sigwait, affinity)"
#endif
#include <errno.h>
#include <pthread.h>

#include <cstdint>

namespace rt {

// ---- priorities: the SAME SCHED_FIFO priorities GNAT uses on Linux -------
// Observed with `ps -L` and /proc/<pid>/task on the Ada baseline.
// Ada priority p runs as SCHED_FIFO
// p+1 (ALR 4, OCP 6, RP 8, EES 12), the environment task at 49, and GNAT's
// run-time thread that waits for the signal standing for the
// interrupt, at 99. Using the same numbers keeps the comparison of the EES
// latency fair: on a PREEMPT_RT kernel the threaded IRQ handlers run at 50.
constexpr int kAdaToFifo = 1;
constexpr int kPrioALR = 3 + kAdaToFifo;
constexpr int kPrioOCP = 5 + kAdaToFifo;
constexpr int kPrioRP = 7 + kAdaToFifo;
constexpr int kPrioEES = 11 + kAdaToFifo;
constexpr int kPrioInterrupt = 99;         // the thread at 99 under GNAT (a run-time task waits in sigwait)
// The interrupt source of the run scripts (tools/irq_source.c) runs at 90,
// below the interrupt thread and above every task.

// ---- ceilings of the protected objects (Ada value + 1) ----------------------
constexpr int kCeilRequestBuffer = 9 + kAdaToFifo;      // callers RP, OCP
constexpr int kCeilActivationLog = 11 + kAdaToFifo;     // callers EES, ALR; the
                                                        // canonical 3 was wrong
constexpr int kCeilCanonicalActivationLog = 3 + kAdaToFifo;  // for the E1 test
constexpr int kCeilEventQueue = kPrioInterrupt;         // Interrupt_Priority'First
// ALR's release flag (Suspension_Object): GNAT's low-level Suspension_Object
// (s-taprop.adb, Initialize at line 919, Set_True takes S.L) is a plain
// pthread mutex with default attributes plus a condition variable, NOT a
// priority-protect mutex. P3 therefore uses a plain mutex for it (no
// ceiling), to mirror the Ada runtime.

// Ada's Program_Error: print and abort the program. Used where Ada would
// raise it and nothing can recover (ceiling violation, second waiter).
[[noreturn]] void program_error(const char* what);

int64_t now_ns();                          // CLOCK_MONOTONIC
void sleep_until_ns(int64_t abs_ns);       // absolute, retried on EINTR

int lock_memory();                         // mlockall(CURRENT|FUTURE): 0 or errno
int pin_current_thread(int cpu);           // 0 or errno

// ---- mirror of pragma Detect_Blocking (L11, s.226-227) -----------------------
// Debug build only (-DRT_DETECT_BLOCKING, build/rtks_app_dbg and the tests; the
// measured binary keeps the plain code). A thread-local depth counts the
// protected actions the thread is inside. A potentially blocking operation
// (absolute delay, suspension-object wait, thread creation) or a nested
// protected call while the depth is non-zero is reported to the violation
// handler (default: program_error). Entry waits (wait_until) are the
// barrier mechanism and are allowed.
using ViolationHandler = void (*)(const char* operation);
void set_violation_handler(ViolationHandler h);
void blocking_check(const char* operation);   // no-op without the macro
int protected_depth();                        // always 0 without the macro

// ---- threads -------------------------------------------------------------
struct ThreadSpec {
  const char* name;                        // at most 15 characters
  int priority;                            // SCHED_FIFO priority
  int cpu;                                 // CPU number
  void* (*entry)(void*);
  void* arg;
};
// Creates a SCHED_FIFO thread pinned to one CPU. Returns 0 or an errno
// (EPERM when the process has no real-time privileges).
int start_thread(pthread_t* t, const ThreadSpec& spec);

// ---- ceiling locking -------------------------------------------------------
class CeilingMutex {
 public:
  explicit CeilingMutex(int ceiling);
  ~CeilingMutex();
  CeilingMutex(const CeilingMutex&) = delete;
  CeilingMutex& operator=(const CeilingMutex&) = delete;
  // 0, or EINVAL when the caller's priority is above the ceiling (Ada:
  // Program_Error at the call).
  int lock();
  void unlock();
  pthread_mutex_t* native() { return &m_; }
  int ceiling() const { return ceiling_; }
 private:
  pthread_mutex_t m_;
  int ceiling_;
};

// Scoped lock that makes a ceiling violation fatal, like Program_Error.
class Guard {
 public:
  explicit Guard(CeilingMutex& m) : m_(m) {
    if (m_.lock() != 0) program_error("ceiling violation");
  }
  ~Guard() { m_.unlock(); }
  Guard(const Guard&) = delete;
  Guard& operator=(const Guard&) = delete;
 private:
  CeilingMutex& m_;
};

// glibc allocates the per-thread priority-protection bookkeeping lazily, at
// the FIRST lock of a PRIO_PROTECT mutex by a thread (found with
// alloc_guard: three allocations in the steady state, in the first
// Deposit, Read and interrupt). Every thread calls this once at start-up,
// before the activation instant, so that the steady state allocates nothing.
void prime_ceiling_locking();

// ---- protected object with one entry ------------------------------------
// Ravenscar: Max_Protected_Entries 1, Simple_Barriers, Max_Entry_Queue_Length
// 1. The state (one boolean or counter) is owned by the user; lock the
// object, change the state, call notify(), unlock.
class ProtectedObject {
 public:
  explicit ProtectedObject(int ceiling);
  ~ProtectedObject();
  ProtectedObject(const ProtectedObject&) = delete;
  ProtectedObject& operator=(const ProtectedObject&) = delete;
  int lock() { return mutex_.lock(); }
  void unlock() { mutex_.unlock(); }
  void notify() { pthread_cond_signal(&cond_); }
  // Entry call, lock held: waits until pred() holds. Returns 0, or EBUSY if
  // another caller is already queued (Ada: Program_Error).
  template <class Pred>
  int wait_until(Pred pred) {
    if (waiter_) return EBUSY;
    waiter_ = true;
    while (!pred()) pthread_cond_wait(&cond_, mutex_.native());
    waiter_ = false;
    return 0;
  }
 private:
  CeilingMutex mutex_;
  pthread_cond_t cond_;
  bool waiter_ = false;
};

// ---- Ada.Synchronous_Task_Control.Suspension_Object ----------------------
// Mirrors GNAT's low-level object (s-taprop.adb): a plain mutex (no ceiling)
// and a condition variable, a boolean state and a "waiting" flag; a second
// waiter is Program_Error.
class SuspensionObject {
 public:
  SuspensionObject();
  ~SuspensionObject();
  SuspensionObject(const SuspensionObject&) = delete;
  SuspensionObject& operator=(const SuspensionObject&) = delete;
  void set_true();
  int suspend_until_true();   // 0, or EBUSY if another task is already waiting
 private:
  pthread_mutex_t m_;
  pthread_cond_t c_;
  bool state_ = false, waiting_ = false;
};

// ---- interrupt emulation -------------------------------------------------
// The program must call block_interrupt_signal() in its main thread BEFORE
// creating any thread, so that SIGUSR1 reaches only the interrupt thread.
// Handler: runs in the interrupt thread, at kPrioInterrupt, with the
// CLOCK_MONOTONIC instant at which the signal was received.
using InterruptHandler = void (*)(void* arg, int64_t arrival_ns);
struct InterruptThread {
  pthread_t thread;
  InterruptHandler handler;
  void* arg;
};
int block_interrupt_signal();
int start_interrupt_thread(InterruptThread& it, int cpu, InterruptHandler h,
                           void* arg);
void stop_interrupt_thread(InterruptThread& it);   // joins

}  // namespace rt
