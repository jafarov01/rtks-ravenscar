with Ada.Interrupts.Names;
with System;
package External_Event_Server_Parameters is
   --  a target-specific interrupt
   --  The_Interrupt : constant Ada.Interrupts.Interrupt ID :=
   --       Ada.Interrupts.Names.External_Interrupt_2;
   --  2026-11-08 (M. Jafarov): on the GNAT native Linux runtime the
   --  "interrupt" is a POSIX signal. SIGUSR1 is raised from outside the
   --  program every 5000 ms (the minimum inter-arrival time) by
   --  tools/irq_source, which stands in for the external device.
   The_Interrupt : constant Ada.Interrupts.Interrupt_ID :=
     Ada.Interrupts.Names.SIGUSR1;
   --  the interrupt priority should be at the appropriate level

   Event_Queue_Priority : constant System.Interrupt_Priority :=
     System.Interrupt_Priority'First;

   --  the interrupt sporadic priority is determined by deadline
   --  monotonic analysis
   External_Event_Server_Priority : constant System.Priority := 11;
   procedure Server_Operation;
end External_Event_Server_Parameters;
