
with Production_Workload;
with Ada.Text_IO;
with Trace;
package body On_Call_Producer_Parameters is
   procedure On_Call_Producer_Operation (Load : Positive) is
   begin
      --  we execute the required amount of excess workload
      Production_Workload.Small_Whetstone (Load);
      --  then we report nominal completion of current activation
      if Trace.Verbose then
         Ada.Text_IO.Put_Line ("End of sporadic activation.");
      end if;
   end On_Call_Producer_Operation;
end On_Call_Producer_Parameters;
