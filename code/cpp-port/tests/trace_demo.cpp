// Emits a synthetic trace through the C++ trace API with known values, to
// check the format with the shared analyzer (tests/run_tests.sh).
#include "../src/trace.hpp"

int main() {
  using trace::Task;
  const long long MS = 1000000;
  const long long E = 5000LL * 1000 * 1000;   // epoch
  trace::record_job(Task::RP, E + 100 * MS, E + 101 * MS, E + 140 * MS, 30 * MS);
  trace::record_job(Task::RP, E + 1100 * MS, E + 1100 * MS, E + 1700 * MS, 600 * MS);
  trace::mark_release(Task::OCP, E + 110 * MS);
  trace::record_job(Task::OCP, trace::kNoRelease, E + 120 * MS, E + 150 * MS, 10 * MS);
  trace::mark_release(Task::EES, E + 125 * MS);
  trace::record_job(Task::EES, trace::kNoRelease, E + 130 * MS, E + 135 * MS, 2 * MS);
  trace::dump(E, 100, 40, 20, 0);
  return 0;
}
