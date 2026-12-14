with Ada.Execution_Time;
with Interfaces.C;
package body CPU_Clock is
   function Mlockall (Flags : Interfaces.C.int) return Interfaces.C.int;
   pragma Import (C, Mlockall, "mlockall");
   --  MCL_CURRENT (1) + MCL_FUTURE (2), Linux, all architectures
   MCL_ALL : constant := 3;
   function Lock_Memory return Integer is
   begin
      return Integer (Mlockall (MCL_ALL));
   end Lock_Memory;
   use Ada.Real_Time;
   --  CPU_Time_First is far from zero, so "Clock - CPU_Time_First"
   --  overflows (Constraint_Error in a-reatim.adb, seen 2026-11-22);
   --  Split gives the time since CPU_Time_First in two small parts.
   function Now return Time_Span is
      SC : Seconds_Count;
      TS : Time_Span;
   begin
      Ada.Execution_Time.Split (Ada.Execution_Time.Clock, SC, TS);
      return Seconds (Integer (SC)) + TS;
   end Now;
end CPU_Clock;
