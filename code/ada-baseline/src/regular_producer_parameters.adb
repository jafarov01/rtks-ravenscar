with On_Call_Producer;
with Production_Workload;
with Activation_Log_Reader;
with Auxiliary;
with Ada.Text_IO;
with Trace;
with Workload_Config;
package body Regular_Producer_Parameters is
   --  approximately 5,001,000 processor cycles of Whetstone load
   --  on an ERC32 (a radiation-hardened SPARC for space use) at 10 Hz
   --  2026-11-22: now Workload_Config.RP_Load (canonical value 756,
   --  overridable from the command line, calibrated per host)
   --  approximately 2,500,500 processor cycles
   --  now Workload_Config.OCP_Load (canonical value 278)
   --  the parameter used to query the condition
   --  for the activation of On_Call_Producer
   Activation_Condition : constant Auxiliary.Range_Counter := 2;
   procedure Regular_Producer_Operation is
   begin
      --  we execute the guaranteed level of workload
      Production_Workload.Small_Whetstone (Workload_Config.RP_Load);
      --  then we check whether we need to farm excess load out to
      --  On_Call_Producer
      if Auxiliary.Due_Activation (Activation_Condition) then
         --  if yes, then we issue the activation request with a parameter
         --  that determines the workload request
         if not On_Call_Producer.Start (Workload_Config.OCP_Load) then
            --  we capture and report failed activation
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error, "Failed sporadic activation.");   --  2026-11-22: was stdout, which carries the trace
         end if;
      end if;
      --  we check whether we need to release Activation_Log
      if Auxiliary.Check_Due then
         Activation_Log_Reader.Signal;
      end if;
      --  finally we report nominal completion of the current activation
      if Trace.Verbose then
         Ada.Text_IO.Put_Line ("End of cyclic activation.");
      end if;
   end Regular_Producer_Operation;
end Regular_Producer_Parameters;
