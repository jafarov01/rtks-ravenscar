#include "trace.hpp"

#include <time.h>
#include <atomic>
static_assert(std::atomic<int>::is_always_lock_free);

namespace trace {
namespace {

struct Job { int64_t release, start, finish, cpu; };

struct Log {
  Job jobs[kCapacity];
  int64_t releases[kCapacity];
  std::atomic<int> job_count{0}, job_dropped{0}, rel_count{0}, rel_dropped{0};
  int64_t pend_release = kNoRelease, pend_start = 0, pend_cpu = 0;
};

Log g_logs[kTasks];
std::atomic<bool> g_stopped{false};
int g_mlock_status = -1;
const char* const kNames[kTasks] = {"RP", "OCP", "ALR", "EES"};

int64_t ts_ns(clockid_t c) {
  timespec ts;
  clock_gettime(c, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000000000LL + ts.tv_nsec;
}

}  // namespace

int64_t now_ns() { return ts_ns(CLOCK_MONOTONIC); }
int64_t cpu_ns() { return ts_ns(CLOCK_THREAD_CPUTIME_ID); }

void job_start(Task t, int64_t release_ns) {
  if (g_stopped) return;
  Log& l = g_logs[static_cast<int>(t)];
  l.pend_release = release_ns;
  l.pend_start = now_ns();
  l.pend_cpu = cpu_ns();
}

void job_end(Task t) {
  if (g_stopped) return;
  const int64_t finish = now_ns();
  Log& l = g_logs[static_cast<int>(t)];
  record_job(t, l.pend_release, l.pend_start, finish, cpu_ns() - l.pend_cpu);
}

void record_job(Task t, int64_t release_ns, int64_t start_ns,
                int64_t finish_ns, int64_t cpu_used_ns) {
  Log& l = g_logs[static_cast<int>(t)];
  // Single producer per stream. Publish only after the record is complete.
  const int slot = l.job_count.load(std::memory_order_relaxed);
  if (slot < kCapacity) {
    l.jobs[slot] = {release_ns, start_ns, finish_ns, cpu_used_ns};
    l.job_count.store(slot + 1, std::memory_order_release);
  } else {
    ++l.job_dropped;
  }
}

void mark_release(Task t, int64_t stamp_ns) {
  if (g_stopped) return;
  Log& l = g_logs[static_cast<int>(t)];
  const int slot = l.rel_count.load(std::memory_order_relaxed);
  if (slot < kCapacity) {
    l.releases[slot] = stamp_ns;
    l.rel_count.store(slot + 1, std::memory_order_release);
  } else {
    ++l.rel_dropped;
  }
}

void stop() { g_stopped = true; }
void set_memory_lock_status(int status) { g_mlock_status = status; }

void reset() {
  g_stopped = false;
  for (Log& l : g_logs) {
    l.job_count = l.job_dropped = l.rel_count = l.rel_dropped = 0;
    l.pend_release = kNoRelease;
  }
}

void dump(int64_t epoch_ns, int rp_load, int ocp_load, int alr_load,
          unsigned anomalies, int ocp_every, std::FILE* out) {
  std::fprintf(out, "# trace dump, C++ port (POSIX, SCHED_FIFO)\n");
  std::fprintf(out, "# times: nanoseconds since epoch, CLOCK_MONOTONIC\n");
  std::fprintf(out, "# mlockall result: %d (0 = memory locked)\n", g_mlock_status);
  std::fprintf(out, "H,1,cpp,CLOCK_MONOTONIC,1,%lld\n",
               static_cast<long long>(epoch_ns));
  std::fprintf(out, "P,1,%d\n", ocp_every);
  std::fprintf(out, "W,1,%d,%d,%d,%u\n", rp_load, ocp_load, alr_load,
               anomalies);
  for (int t = 0; t < kTasks; ++t) {
    const Log& l = g_logs[t];
    const int jobs = l.job_count.load(std::memory_order_acquire);
    const int releases = l.rel_count.load(std::memory_order_acquire);
    for (int k = 0; k < jobs; ++k) {
      const Job& j = l.jobs[k];
      const long long rel =
          j.release == kNoRelease ? -1LL : j.release - epoch_ns;
      std::fprintf(out, "J,%s,%d,%lld,%lld,%lld,%lld\n", kNames[t], k + 1, rel,
                   static_cast<long long>(j.start - epoch_ns),
                   static_cast<long long>(j.finish - epoch_ns),
                   static_cast<long long>(j.cpu));
    }
    for (int k = 0; k < releases; ++k) {
      std::fprintf(out, "R,%s,%d,%lld\n", kNames[t], k + 1,
                   static_cast<long long>(l.releases[k] - epoch_ns));
    }
    std::fprintf(out, "S,%s,%d,%d,%d,%d\n", kNames[t], jobs,
                 l.job_dropped.load(), releases, l.rel_dropped.load());
  }
}

}  // namespace trace
