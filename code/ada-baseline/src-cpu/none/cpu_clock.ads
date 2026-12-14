--  CPU_Clock, variant "none": for platforms without Ada.Execution_Time
--  (macOS). Always returns zero, so the execution-time column of the
--  trace is 0. Only for functional tests of the pipeline, never for
--  measurements. Selected by -XCPU_CLOCK=none. See gee.gpr.
with Ada.Real_Time;
package CPU_Clock is
   Available : constant Boolean := False;
   function Now return Ada.Real_Time.Time_Span;
   function Lock_Memory return Integer;   --  no mlockall here: returns -1
end CPU_Clock;
