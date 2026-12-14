// glibc only: the __libc_* entry points are the real allocator.
#include "alloc_guard.hpp"

#include <errno.h>
#include <stddef.h>
#include <time.h>

#include <execinfo.h>
#include <stdlib.h>
#include <unistd.h>

#include <atomic>

extern "C" {
void* __libc_malloc(size_t);
void* __libc_calloc(size_t, size_t);
void* __libc_realloc(void*, size_t);
void* __libc_memalign(size_t, size_t);
}

namespace {
std::atomic<unsigned long> g_count{0};
std::atomic<bool> g_armed{false};
std::atomic<bool> g_trace{false};
thread_local bool t_in_note = false;
std::atomic<long long> g_arm_at{0}, g_disarm_at{0};   // ns, 0 = not used
long long mono_ns() {
  timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<long long>(ts.tv_sec) * 1000000000LL + ts.tv_nsec;
}
inline void note() {
  if (t_in_note) return;
  const long long arm_at = g_arm_at.load(std::memory_order_relaxed);
  if (arm_at != 0) {   // time window: checked at each allocation call
    const long long now = mono_ns();
    const long long off = g_disarm_at.load(std::memory_order_relaxed);
    g_armed.store(now >= arm_at && (off == 0 || now < off),
                  std::memory_order_relaxed);
  }
  if (!g_armed.load(std::memory_order_relaxed)) return;
  t_in_note = true;
  g_count.fetch_add(1, std::memory_order_relaxed);
  if (g_trace.load(std::memory_order_relaxed)) {
    // diagnostic (RTKS_ALLOC_TRACE=1): where does the allocation come from?
    void* bt[24];
    const int n = backtrace(bt, 24);
    static const char hdr[] = "alloc_guard: allocation after start-up:\n";
    if (write(2, hdr, sizeof hdr - 1) < 0) {}
    backtrace_symbols_fd(bt, n, 2);
  }
  t_in_note = false;
}
}  // namespace

namespace alloc_guard {
void arm() {
  g_count = 0;
  g_trace = (getenv("RTKS_ALLOC_TRACE") != nullptr);
  g_armed = true;
}
void disarm() { g_armed = false; }
void window_ms(long a, long d) {
  const long long now = mono_ns();
  g_trace = (getenv("RTKS_ALLOC_TRACE") != nullptr);
  g_count = 0;
  g_disarm_at = d > 0 ? now + d * 1000000LL : 0;
  g_arm_at = now + a * 1000000LL;
}
unsigned long count() { return g_count.load(); }
}  // namespace alloc_guard

extern "C" {
void* malloc(size_t n) { note(); return __libc_malloc(n); }
void* calloc(size_t a, size_t b) { note(); return __libc_calloc(a, b); }
void* realloc(void* p, size_t n) { note(); return __libc_realloc(p, n); }
void* memalign(size_t al, size_t n) { note(); return __libc_memalign(al, n); }
void* aligned_alloc(size_t al, size_t n) { note(); return __libc_memalign(al, n); }
int posix_memalign(void** out, size_t al, size_t n) {
  note();
  void* p = __libc_memalign(al, n);
  if (!p) return ENOMEM;
  *out = p;
  return 0;
}
}
