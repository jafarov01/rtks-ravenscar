// LD_PRELOAD wrapper: the same counting allocator, for the Ada binary.
//   ALLOC_ARM_MS      start counting this many ms after the library is loaded
//   ALLOC_DISARM_MS   stop counting this many ms after it is loaded
//   RTKS_ALLOC_TRACE  print a backtrace per counted allocation
// The count is printed on stderr at exit. Used by tests/ada_alloc_check.sh.
#include <stdio.h>
#include <stdlib.h>

#include "../src/alloc_guard.hpp"

__attribute__((constructor)) static void guard_init() {
  const char* a = getenv("ALLOC_ARM_MS");
  const char* d = getenv("ALLOC_DISARM_MS");
  if (a) alloc_guard::window_ms(atol(a), d ? atol(d) : 0);
}
__attribute__((destructor)) static void guard_report() {
  fprintf(stderr, "alloc_guard (preload): %lu heap allocations in the window\n",
          alloc_guard::count());
}
