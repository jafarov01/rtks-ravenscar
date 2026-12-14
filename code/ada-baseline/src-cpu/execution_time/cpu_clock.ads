--  CPU_Clock, variant "execution_time" (Linux, GNAT native runtime):
--  CPU time consumed so far by the calling task, from Ada.Execution_Time
--  (CLOCK_THREAD_CPUTIME_ID). Selected by -XCPU_CLOCK=execution_time
--  (default). See gee.gpr. Added 2026-11-22, M. Jafarov.
with Ada.Real_Time;
package CPU_Clock is
   Available : constant Boolean := True;
   function Now return Ada.Real_Time.Time_Span;
   --  mlockall (MCL_CURRENT | MCL_FUTURE): 0 or -1. Same as the C++ port, so
   --  that neither language takes page faults inside the measured jobs.
   function Lock_Memory return Integer;
end CPU_Clock;
