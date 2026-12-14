--  calibrate: measures how long Small_Whetstone takes for a given number of
--  Kilo_Whets, to calibrate the task loads (added 2026-11-22, M. Jafarov).
--
--  usage: calibrate [REPS=200 [K1 K2 ...]]      (default K: 100 278 756 1000 3000)
--  Output, one line per K (nanoseconds):
--    C,<K>,<reps>,<wall_min>,<wall_median>,<wall_p99>,<wall_max>,<cpu_median>
--  First 10 repetitions are discarded (cache and page warm-up).
--  Run on the measurement host, pinned and real-time, like the application:
--    taskset -c 0 chrt -f 50 calibrate 500
--  tools/calibrate_fit.py turns the output into loads for target job times.
with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with CPU_Clock;
with Production_Workload;
with Trace;
procedure Calibrate is
   use Ada.Real_Time;
   Max_Reps : constant := 10_000;
   Warm_Up  : constant := 10;
   type Sample_Array is array (1 .. Max_Reps) of Long_Long_Integer;
   Wall : Sample_Array;
   CPU  : Sample_Array;
   Reps : Positive := 200;
   type Load_List is array (Positive range <>) of Positive;
   Defaults : constant Load_List := (100, 278, 756, 1000, 3000);

   procedure Sort (A : in out Sample_Array; N : Natural) is
      V : Long_Long_Integer;
      J : Integer;
   begin
      for I in 2 .. N loop
         V := A (I);
         J := I - 1;
         while J >= 1 and then A (J) > V loop
            A (J + 1) := A (J);
            J := J - 1;
         end loop;
         A (J + 1) := V;
      end loop;
   end Sort;

   function Img (N : Long_Long_Integer) return String is
      S : constant String := Long_Long_Integer'Image (N);
   begin
      return S (S'First + 1 .. S'Last);
   end Img;

   procedure Measure (K : Positive) is
      T0, T1 : Time;
      C0     : Time_Span;
   begin
      for R in 1 .. Warm_Up + Reps loop
         T0 := Clock;
         C0 := CPU_Clock.Now;
         Production_Workload.Small_Whetstone (K);
         T1 := Clock;
         if R > Warm_Up then
            Wall (R - Warm_Up) := Trace.To_NS (T1 - T0);
            CPU (R - Warm_Up)  := Trace.To_NS (CPU_Clock.Now - C0);
         end if;
      end loop;
      Sort (Wall, Reps);
      Sort (CPU, Reps);
      --  untimed extra call: the result, for the Ada/C++ equivalence check
      Production_Workload.Small_Whetstone (K);
      Ada.Text_IO.Put_Line
        ("E," & Img (Long_Long_Integer (K)) & ","
         & Float'Image (Production_Workload.Last_Result) & ","
         & Float'Image (Production_Workload.Last_Check));
      Ada.Text_IO.Put_Line
        ("C," & Img (Long_Long_Integer (K)) & "," & Img (Long_Long_Integer (Reps))
         & "," & Img (Wall (1))
         & "," & Img (Wall ((Reps + 1) / 2))
         & "," & Img (Wall (Integer'Max (1, (Reps * 99) / 100)))
         & "," & Img (Wall (Reps))
         & "," & Img (CPU ((Reps + 1) / 2)));
   end Measure;
begin
   if Ada.Command_Line.Argument_Count >= 1 then
      Reps := Positive'Value (Ada.Command_Line.Argument (1));
      if Reps > Max_Reps then
         Reps := Max_Reps;
      end if;
   end if;
   Ada.Text_IO.Put_Line ("# calibrate: Small_Whetstone, nanoseconds");
   if Ada.Command_Line.Argument_Count >= 2 then
      for I in 2 .. Ada.Command_Line.Argument_Count loop
         Measure (Positive'Value (Ada.Command_Line.Argument (I)));
      end loop;
   else
      for I in Defaults'Range loop
         Measure (Defaults (I));
      end loop;
   end if;
   Ada.Text_IO.Put_Line
     ("# exceptions swallowed by Small_Whetstone (must be 0): "
      & Natural'Image (Production_Workload.Exceptions_Seen));
end Calibrate;
