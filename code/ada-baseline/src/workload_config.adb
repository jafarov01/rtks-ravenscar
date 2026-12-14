with Ada.Command_Line;
package body Workload_Config is
begin
   if Ada.Command_Line.Argument_Count >= 5 then
      OCP_Every := Positive'Value (Ada.Command_Line.Argument (5));
   end if;
   if Ada.Command_Line.Argument_Count >= 4 then
      RP_Load  := Positive'Value (Ada.Command_Line.Argument (2));
      OCP_Load := Positive'Value (Ada.Command_Line.Argument (3));
      ALR_Load := Positive'Value (Ada.Command_Line.Argument (4));
   end if;
end Workload_Config;
