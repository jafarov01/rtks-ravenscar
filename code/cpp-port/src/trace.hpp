// trace: measurement probes of the C++ port (P1, 22 Nov 2026).
// Same design and the same output format (version 1) as the Ada baseline
// (ada-baseline/src/trace.ads/.adb), so that ONE analyzer
// (ada-baseline/tools/analyze_trace.py) serves both languages:
//   * per-task preallocated buffers, one writer each (valid on ONE CPU),
//   * no allocation, no I/O, no lock in the probes,
//   * buffers do not wrap: overflow is counted and dropped,
//   * dump after the run.
// Times are CLOCK_MONOTONIC nanoseconds; the dump prints them relative to
// the epoch given to dump().
#pragma once
#include <cstdint>
#include <cstdio>

namespace trace {

enum class Task : int { RP = 0, OCP = 1, ALR = 2, EES = 3 };
constexpr int kTasks = 4;
constexpr int kCapacity = 4096;
constexpr int64_t kNoRelease = -1;   // sporadic task: release is in the R lines

int64_t now_ns();        // CLOCK_MONOTONIC
int64_t cpu_ns();        // CPU time of the calling thread

// First instruction of the job. release_ns: planned release (periodic task)
// as absolute CLOCK_MONOTONIC ns, or kNoRelease.
void job_start(Task t, int64_t release_ns = kNoRelease);
void job_end(Task t);
// Release request of a sporadic task (stamp taken by the releaser).
void mark_release(Task t, int64_t stamp_ns);
void stop();

// Low level, also used by the tests: append a complete job record.
void record_job(Task t, int64_t release_ns, int64_t start_ns,
                int64_t finish_ns, int64_t cpu_used_ns);
void reset();            // tests only
// Result of mlockall (0 = locked), printed as a comment in the dump so that
// both languages document the same fact.
void set_memory_lock_status(int status);

// Writes the dump on `out`. loads: Whetstone loads in kilo-whets;
// anomalies: whetstone anomaly counter (must be 0).
void dump(int64_t epoch_ns, int rp_load, int ocp_load, int alr_load,
          unsigned anomalies, int ocp_every = 5, std::FILE* out = stdout);

}  // namespace trace
