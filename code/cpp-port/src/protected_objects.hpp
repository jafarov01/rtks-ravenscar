// The three protected objects of the example, as in the Ada archive
// (request_buffer.adb, activation_log.adb, event_queue.adb), realised with
// rt::CeilingMutex / rt::ProtectedObject. P3, 22 Nov 2026.
#pragma once
#include <cstdint>

#include "rt.hpp"
#include "trace.hpp"

namespace po {

// Lock that makes a ceiling violation fatal (Ada: Program_Error).
struct Lock {
  rt::ProtectedObject& p;
  explicit Lock(rt::ProtectedObject& o) : p(o) {
    if (p.lock() != 0) rt::program_error("ceiling violation");
  }
  ~Lock() { p.unlock(); }
};

// Request_Buffer: ceiling 9 (Ada). Procedure Deposit, entry Extract (barrier:
// buffer not empty). Index type mod 5, room for 4 requests (Ada:
// Current_Size < Request_Buffer_Index'Last).
class RequestBuffer {
 public:
  bool deposit(int param) {
    Lock l(po_);
    if (size_ < kRange - 1) {
      buf_[insert_] = param;
      insert_ = (insert_ + 1) % kRange;
      ++size_;
      barrier_ = true;
      po_.notify();
      return true;
    }
    return false;
  }
  int extract() {
    Lock l(po_);
    if (po_.wait_until([this] { return barrier_; }) != 0)
      rt::program_error("second caller queued on Request_Buffer.Extract");
    const int v = buf_[extract_];
    extract_ = (extract_ + 1) % kRange;
    --size_;
    barrier_ = (size_ != 0);
    return v;
  }
 private:
  static constexpr int kRange = 5;
  rt::ProtectedObject po_{rt::kCeilRequestBuffer};
  int buf_[kRange] = {};
  int insert_ = 0, extract_ = 0, size_ = 0;
  bool barrier_ = false;
};

// Activation_Log: callers EES (Write) and ALR (Read). The ceiling is a
// parameter so that the E1 control can use the canonical, wrong value.
// write() and read() return the errno of the lock (EINVAL = caller above
// the ceiling) so that the caller can end ITS OWN task, as in Ada where the
// Program_Error ends only External_Event_Server.
class ActivationLog {
 public:
  explicit ActivationLog(int ceiling) : m_(ceiling) {}
  int write() {
    if (int e = m_.lock()) return e;
    counter_ = (counter_ + 1) % 100;
    time_ = rt::now_ns();
    m_.unlock();
    return 0;
  }
  int read(unsigned& counter, int64_t& time) {
    if (int e = m_.lock()) return e;
    counter = counter_;
    time = time_;
    m_.unlock();
    return 0;
  }
 private:
  rt::CeilingMutex m_;
  unsigned counter_ = 0;
  int64_t time_ = 0;
};

// Event_Queue: interrupt-priority ceiling. signal() is the interrupt handler
// (procedure Signal, attached to the interrupt); wait() is the entry (barrier
// boolean). The release stamp of EES is taken at the first statement inside the
// protected procedure, like in event_queue.adb.
class EventQueue {
 public:
  void signal() {
    Lock l(po_);
    trace::mark_release(trace::Task::EES, trace::now_ns());
    barrier_ = true;
    po_.notify();
  }
  int wait() {
    if (int e = po_.lock()) return e;
    int r = po_.wait_until([this] { return barrier_; });
    if (r == 0) barrier_ = false;
    po_.unlock();
    return r;
  }
 private:
  rt::ProtectedObject po_{rt::kCeilEventQueue};
  bool barrier_ = false;
};

}  // namespace po
