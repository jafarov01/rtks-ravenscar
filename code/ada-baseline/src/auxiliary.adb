
with Workload_Config;
package body Auxiliary is
   --  2026-11-22: was a counter modulo 5 compared with Param (true at the
   --  2nd, 7th, 12th, ... call). Same behaviour for OCP_Every = 5 (the archive
   --  rule, default); OCP_Every = 3 gives the 2nd, 5th, 8th, ... call, the
   --  rule that the predecessors' Table 16 is consistent with.
   Calls : Natural := 0;
   Run_Count : Run_Counter := 0;
   --  we establish an arbitrary criterion for the activation of
   --  On_Call_Producer
   function Due_Activation (Param : Range_Counter) return Boolean is
   begin
      Calls := Calls + 1;
      return (Calls mod Workload_Config.OCP_Every)
        = (Natural (Param) mod Workload_Config.OCP_Every);
   end Due_Activation;
   --  we establish an arbitrary criterion for the activation of
   --  Activation_Log_Reader
   function Check_Due return Boolean is
      Divisor : Natural;
   begin
      Run_Count := Run_Count + 1;
      Divisor := Natural (Run_Count) / Factor;
      --  we force a check due according to an arbitrary criterion
      return ((Divisor * Factor) = Natural (Run_Count));
   end Check_Due;
end Auxiliary;
