with Activation_Log_Reader;
with Activation_Manager;
with Event_Queue;
with External_Event_Server;
with On_Call_Producer;
with Regular_Producer;
with Request_Buffer;
with Trace;
with Ada.Command_Line;
with GNAT.OS_Lib;
with Ada.Real_Time;
procedure Gee is
   --  2026-11-08 (M. Jafarov): the canonical main is "null". That works
   --  while the program uses only the restricted (Ravenscar) tasking
   --  runtime, where the environment task never finalises. Attaching the
   --  interrupt handler (Event_Queue) pulls in System.Interrupts, and with
   --  it the full tasking runtime: when the main subprogram returns,
   --  Finalize_Global_Tasks does not wait for the library-level tasks
   --  (they were created by the restricted runtime) and the process
   --  exits at once. So the environment task now suspends here.
   --  It wakes once an hour, at its default priority (48 on GNAT/Linux).
   --
   --  2026-11-22 (M. Jafarov): with an argument N (seconds) the program
   --  runs for N seconds after Activation_Manager.System_Start_Time,
   --  stops the Trace probes, dumps the trace on standard output and
   --  returns (which ends the process, see above). Without argument the
   --  behaviour is the one of 2026-11-08 (runs until killed, no dump).
   use Ada.Real_Time;
   Run_Seconds : Natural := 0;
   Next : Time := Clock;
begin
   if Ada.Command_Line.Argument_Count >= 1 then
      Run_Seconds := Natural'Value (Ada.Command_Line.Argument (1));
   end if;
   if Run_Seconds > 0 then
      delay until Activation_Manager.System_Start_Time + Seconds (Run_Seconds);
      Trace.Stop;
      Trace.Dump (Activation_Manager.System_Start_Time);
      --  On the Linux runtime returning from the main subprogram does not
      --  end the process once an interrupt is attached (seen 2026-11-22),
      --  so leave explicitly. OS_Exit flushes the C stdio buffers.
      GNAT.OS_Lib.OS_Exit (0);
   else
      loop
         Next := Next + Seconds (3600);
         delay until Next;
      end loop;
   end if;
end Gee;
