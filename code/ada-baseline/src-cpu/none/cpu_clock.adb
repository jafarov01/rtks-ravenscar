package body CPU_Clock is
   function Lock_Memory return Integer is
   begin
      return -1;
   end Lock_Memory;
   function Now return Ada.Real_Time.Time_Span is
   begin
      return Ada.Real_Time.Time_Span_Zero;
   end Now;
end CPU_Clock;
