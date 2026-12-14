--  E3_Bench: run-time overhead micro-benchmarks, Ada side (2026-11-22). The C++
--  side is cpp-port/tools/e3.cpp with the SAME definitions and output format.
--  Tasks are library level (Ravenscar). Ada priorities 7 and 11 run as
--  SCHED_FIFO 8 and 12 under GNAT/Linux, like RP and EES of the application.
with Ada.Synchronous_Task_Control;


package E3_Bench is
   pragma Elaborate_Body;
   Max_Samples : constant := 200_000;
   type Sample_Array is array (1 .. Max_Samples) of Long_Long_Integer;

   Samples, Samples2 : Sample_Array;
   Count, Count2 : Natural := 0;
   N, Arg2 : Natural := 0;
   Stop : Boolean := False with Volatile;

   --  one waiter per Suspension_Object (a second waiter is Program_Error)
   Start_Action, Start_JA, Start_TS, Start_HA, Start_HB, Start_Gaps, Done, SO_A, SO_B :
     Ada.Synchronous_Task_Control.Suspension_Object;

   Overflow : Boolean := False;
   task Action with Priority => 7;
   task JA with Priority => 7;
   task TS with Priority => 7;
   task Hand_A with Priority => 7;
   task Hand_B with Priority => 11;
   task Gaps with Priority => 11;
end E3_Bench;
