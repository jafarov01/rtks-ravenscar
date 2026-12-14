// alloc_guard: counting allocator, E1 evidence for "no implicit heap
// allocation after start-up" (Ravenscar: No_Implicit_Heap_Allocations, which
// the Ada compiler enforces statically; here it is measured at run time).
// alloc_guard.cpp interposes the glibc malloc family (malloc, calloc,
// realloc, memalign, posix_memalign, aligned_alloc; operator new goes through
// malloc) and counts the calls made while armed.
#pragma once
namespace alloc_guard {
void arm();                    // start counting (called after start-up)
void disarm();                 // stop counting (before the dump)
// Time-based window, for programs that cannot call arm()/disarm() themselves
// (the Ada binary under LD_PRELOAD, see tests/alloc_guard_preload.cpp): counting
// runs from arm_after_ms to disarm_after_ms after this call.
void window_ms(long arm_after_ms, long disarm_after_ms);
unsigned long count();         // allocation calls seen while armed
}  // namespace alloc_guard
