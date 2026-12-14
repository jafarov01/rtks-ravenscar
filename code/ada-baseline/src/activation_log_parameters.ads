with System;
package Activation_Log_Parameters is
   --  2026-11-08 (M. Jafarov): was 3 in the canonical source. The callers
   --  are External_Event_Server (priority 11, Write) and
   --  Activation_Log_Reader (priority 3, Read); under Ceiling_Locking the
   --  ceiling must be at least the highest caller priority, otherwise the
   --  call from External_Event_Server raises Program_Error (seen on Linux,
   --  1 Nov 2026). 11 is the smallest correct value.
   Activation_Log_Priority : constant System.Priority := 11;
end Activation_Log_Parameters;
