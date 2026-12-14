
with Activation_Log;
with Ada.Text_IO;
with Trace;
package body External_Event_Server_Parameters is
   procedure Server_Operation is
   begin
      --  we record an entry in the Activation_Log buffer
      Activation_Log.Write;
      --  2026-11-08 (M. Jafarov): completion report, same style as the
      --  other three tasks, so that each run of the server is visible
      if Trace.Verbose then
         Ada.Text_IO.Put_Line ("End of interrupt sporadic activation.");
      end if;
   end Server_Operation;
end External_Event_Server_Parameters;
