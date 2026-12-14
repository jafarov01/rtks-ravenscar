with Ada.Synchronous_Task_Control;
with Activation_Manager;
with Trace;
with Ada.Text_IO;
with Ada.Exceptions; use Ada.Exceptions;
package body Activation_Log_Reader is
   Local_Suspension_Object : Ada.Synchronous_Task_Control.Suspension_Object;
   procedure Signal is
   begin
      --  probe (Trace): instant of the release request
      Trace.Mark_Release (Trace.ALR, Trace.Now);
      Ada.Synchronous_Task_Control.Set_True (Local_Suspension_Object);
   end Signal;
   procedure Wait is
   begin
      Ada.Synchronous_Task_Control.Suspend_Until_True
        (Local_Suspension_Object);
   end Wait;
   task body Activation_Log_Reader is
   begin
      --  for tasks to achieve simultaneous activation
      Activation_Manager.Activation_Sporadic;
      loop
         --  suspending parameterless request of activation event
         Wait;
         --  probe (Trace): first instruction of the job
         Trace.Job_Start (Trace.ALR);
         --  non-suspending operation code
         Activation_Log_Reader_Parameters.Activation_Log_Reader_Operation;
         --  probe (Trace): job completed
         Trace.Job_End (Trace.ALR);
      end loop;
   exception
      when Error : others =>
         --  last rites: for example
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error, "Something has gone wrong here: " & Exception_Information (Error));
   end Activation_Log_Reader;
end Activation_Log_Reader;
