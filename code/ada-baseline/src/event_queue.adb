with Trace;
package body Event_Queue is
   protected body Handler is
      procedure Signal is
      begin
         --  probe (Trace): interrupt arrival as seen by the handler
         Trace.Mark_Release (Trace.EES, Trace.Now);
         Barrier := True;
      end Signal;
      entry Wait when Barrier is
      begin
         Barrier := False;
      end Wait;
   end Handler;
end Event_Queue;
