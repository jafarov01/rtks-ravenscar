with Request_Buffer;
with Activation_Manager;
with Ada.Real_Time;
with Trace;
with Ada.Text_IO;
with Ada.Exceptions; use Ada.Exceptions;
package body On_Call_Producer is
   --  to hide the implementation of the event buffer
   function Start (Activation_Parameter : Positive) return Boolean is
      --  probe (Trace): instant of the release request, taken just before
      --  the releasing call and kept only if the deposit succeeds
      Requested : constant Ada.Real_Time.Time := Trace.Now;
      Accepted  : constant Boolean :=
        Request_Buffer.Deposit (Activation_Parameter);
   begin
      if Accepted then
         Trace.Mark_Release (Trace.OCP, Requested);
      end if;
      return Accepted;
   end Start;
   task body On_Call_Producer is
      Current_Workload : Positive;
   begin
      --  for tasks to achieve simultaneous activation
      Activation_Manager.Activation_Sporadic;
      loop
         --  suspending request for activation event with data exchange
         Current_Workload := Request_Buffer.Extract;
         --  probe (Trace): first instruction of the job
         Trace.Job_Start (Trace.OCP);
         --  non-suspending operation code
         On_Call_Producer_Parameters.On_Call_Producer_Operation
           (Current_Workload);
         --  probe (Trace): job completed
         Trace.Job_End (Trace.OCP);
      end loop;
   exception
      when Error : others =>
         --  last rites: for example
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error, "Something has gone wrong here: " & Exception_Information (Error));
   end On_Call_Producer;
end On_Call_Producer;
