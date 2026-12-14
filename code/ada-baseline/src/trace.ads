--  Trace: measurement probes for the Ada baseline (added 2026-11-22,
--  M. Jafarov; not part of the canonical archive).
--
--  Purpose: record, for every job of the four tasks, the instants needed
--  for release jitter, response time, deadline misses, execution time and
--  (derived offline) preemptions, WITHOUT printing from task bodies.
--  Rationale (spec 4.2): Hu and Gobbo used ARM semi-hosting because it
--  halts the CPU and stops SysTick, so printing did not perturb the
--  schedule. A host cannot be halted, so the probes write to preallocated
--  in-memory buffers and everything is dumped after the run.
--
--  Design rules:
--   * No allocation, no I/O, no blocking and no protected object in the
--     probes: nothing here changes ceilings, blocking terms or the
--     schedule of the application.
--   * Every buffer has exactly one writer, so no locking is needed:
--       Jobs (Id)      written only by task Id,
--       Releases (Id)  written only by the releaser of task Id
--                      (OCP: Regular_Producer; ALR: Regular_Producer;
--                       EES: the interrupt handler).
--     Regular_Producer is periodic: its planned release is passed in.
--   * Single writer per buffer is only sound if the whole program runs
--     on ONE CPU (also required by the uniprocessor FPS analysis, L16a /
--     Topic 11). The run scripts pin the process with taskset.
--   * Buffers do not wrap: when full, further records are counted in
--     Dropped and discarded, never overwritten.
--   * One shared output format with the future C++ port (see Dump).
with Ada.Real_Time;

package Trace is

   --  When True the original "End of ... activation." messages are
   --  printed by the task bodies (canonical behaviour). Measurement
   --  builds keep this False: a Put_Line is a system call inside the job.
   Verbose : constant Boolean := False;

   --  When True the CPU time consumed by each job is also recorded
   --  (CPU_Clock, i.e. Ada.Execution_Time on Linux: one
   --  clock_gettime(CLOCK_THREAD_CPUTIME_ID) per probe). It gives the
   --  execution time C_i without preemption, needed by the response-time
   --  analysis. Always 0 when built with -XCPU_CLOCK=none.
   Use_CPU_Time : constant Boolean := True;

   type Task_Id is (RP, OCP, ALR, EES);

   --  Jobs per task that fit in the buffer (RP runs 1 job/s: 4096 jobs
   --  is more than an hour).
   Capacity : constant := 4096;

   function Now return Ada.Real_Time.Time renames Ada.Real_Time.Clock;

   --  Called by task Id at the first instruction of the job.
   --  Release is the planned release instant (periodic task only).
   procedure Job_Start
     (Id      : Task_Id;
      Release : Ada.Real_Time.Time := Ada.Real_Time.Time_First);

   --  Called by task Id after the last instruction of the job.
   procedure Job_End (Id : Task_Id);

   --  Called by the releaser of sporadic task Id; Stamp is the instant of
   --  the release request (taken just before the releasing call).
   procedure Mark_Release (Id : Task_Id; Stamp : Ada.Real_Time.Time);

   --  Stops recording. Called by the environment task before Dump.
   procedure Stop;

   --  Prints all records on standard output as CSV (format version 1,
   --  see trace.adb for the exact columns). Times are nanoseconds since
   --  Epoch on CLOCK_MONOTONIC.
   procedure Dump (Epoch : Ada.Real_Time.Time);

   --  Time_Span to whole nanoseconds (no 32-bit overflow).
   function To_NS (D : Ada.Real_Time.Time_Span) return Long_Long_Integer;

end Trace;
