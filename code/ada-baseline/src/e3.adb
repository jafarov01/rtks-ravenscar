--  e3: run-time overhead micro-benchmarks, Ada side. Same modes, definitions and
--  output as cpp-port/tools/e3.cpp:
--    e3 ja [N=10000] [PERIOD_MS=10]    activation jitter J_A
--    e3 ts [N=100000]                  suspension call that does not block
--    e3 handoff [N=20000]              half round trip of a suspend/resume hand-off
--    e3 gaps [SECONDS=10] [THRESH_NS=1000]   interruptions of a busy loop at EES priority (FIFO 12)
--  Output (ns): E3,<name>,<n>,<min>,<median>,<p99>,<p999>,<max>
--  Run pinned and real-time: taskset -c CPU e3 ...
with Ada.Command_Line;
with Ada.Synchronous_Task_Control; use Ada.Synchronous_Task_Control;
with Ada.Text_IO;
with CPU_Clock;
with E3_Bench; use E3_Bench;
with GNAT.OS_Lib;
procedure E3 is
   Mode : constant String :=
     (if Ada.Command_Line.Argument_Count >= 1 then Ada.Command_Line.Argument (1) else "");
   Dummy : constant Integer := CPU_Clock.Lock_Memory;

   function Arg (I : Positive; Default : Natural) return Natural is
   begin
      if Ada.Command_Line.Argument_Count >= I then
         return Natural'Value (Ada.Command_Line.Argument (I));
      end if;
      return Default;
   end Arg;

   --  heap sort of A (1 .. Cnt)
   procedure Sort (A : in out Sample_Array; Cnt : Natural) is
      procedure Sift (Root, Last : Natural) is
         R : Natural := Root;
         C : Natural;
         V : Long_Long_Integer;
      begin
         loop
            C := 2 * R;
            exit when C > Last;
            if C < Last and then A (C) < A (C + 1) then
               C := C + 1;
            end if;
            exit when A (R) >= A (C);
            V := A (R); A (R) := A (C); A (C) := V;
            R := C;
         end loop;
      end Sift;
      V : Long_Long_Integer;
   begin
      for I in reverse 1 .. Cnt / 2 loop
         Sift (I, Cnt);
      end loop;
      for Last in reverse 2 .. Cnt loop
         V := A (1); A (1) := A (Last); A (Last) := V;
         Sift (1, Last - 1);
      end loop;
   end Sort;

   function Img (X : Long_Long_Integer) return String is
      S : constant String := Long_Long_Integer'Image (X);
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end Img;

   function Q (A : Sample_Array; Cnt : Natural; P : Float) return Long_Long_Integer is
      I : Natural := Natural (P * Float (Cnt - 1) + 0.5) + 1;
   begin
      if I > Cnt then I := Cnt; end if;
      return A (I);
   end Q;

   procedure Report (Name : String; A : in out Sample_Array; Cnt : Natural) is
   begin
      if Cnt = 0 then
         Ada.Text_IO.Put_Line ("E3," & Name & ",0,,,,,");
         return;
      end if;
      Sort (A, Cnt);
      Ada.Text_IO.Put_Line
        ("E3," & Name & "," & Img (Long_Long_Integer (Cnt)) & "," & Img (A (1)) & ","
         & Img (Q (A, Cnt, 0.5)) & "," & Img (Q (A, Cnt, 0.99)) & ","
         & Img (Q (A, Cnt, 0.999)) & "," & Img (A (Cnt)));
   end Report;
begin
   if Dummy /= 0 then
      GNAT.OS_Lib.OS_Exit (4);
   end if;
   if Mode = "action" or else Mode = "probe" then
      N := 3000;
      Arg2 := (if Mode = "probe" then 1 else 0);
      Set_True (Start_Action);
      Suspend_Until_True (Done);
      Report (Mode, Samples, Count);
   elsif Mode = "ja" then
      N := Arg (2, 10_000); Arg2 := Arg (3, 10);
      Set_True (Start_JA);
      Suspend_Until_True (Done);
      Report ("J_A", Samples, Count);
   elsif Mode = "ts" then
      N := Arg (2, 100_000);
      Set_True (Start_TS);
      Suspend_Until_True (Done);
      Report ("clock_read_pair", Samples2, Count2);
      --  subtract the median clock-read pair cost from every sample
      declare
         Cc : constant Long_Long_Integer := Samples2 (Count2 / 2 + 1);
      begin
         for I in 1 .. Count loop
            Samples (I) := Long_Long_Integer'Max (0, Samples (I) - Cc);
         end loop;
      end;
      Report ("TS_no_block", Samples, Count);
   elsif Mode = "handoff" then
      N := Arg (2, 20_000);
      Set_True (Start_HA);
      Set_True (Start_HB);
      Suspend_Until_True (Done);
      Report ("handoff_half_round_trip", Samples, Count);
   elsif Mode = "gaps" then
      N := Arg (2, 10); Arg2 := Arg (3, 1000);
      Set_True (Start_Gaps);
      Suspend_Until_True (Done);
      Report ("gap_duration", Samples, Count);
      Report ("gap_interval", Samples2, Count2);
   else
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "usage: e3 ja|ts|handoff|gaps [args]");
      GNAT.OS_Lib.OS_Exit (2);
   end if;
   GNAT.OS_Lib.OS_Exit (if Overflow then 3 else 0);
end E3;
