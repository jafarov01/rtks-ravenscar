with Ada.Real_Time; use Ada.Real_Time;
with Trace;

package body E3_Bench is
   use Ada.Synchronous_Task_Control;

   procedure Add (V : Long_Long_Integer) is
   begin
      if Count < Max_Samples then
         Count := Count + 1;
         Samples (Count) := V;
      else
         Overflow := True;
      end if;
   end Add;

   function Ns (D : Time_Span) return Long_Long_Integer is
   begin
      return Trace.To_NS (D);
   end Ns;

   protected Counter with Priority => 9 is
      procedure Increment;
   private
      Value : Natural := 0;
   end Counter;

   protected body Counter is
      procedure Increment is
      begin
         Value := Value + 1;
      end Increment;
   end Counter;

   task body Action is
      Before, After : Time;
   begin
      Suspend_Until_True (Start_Action);
      for I in 1 .. N + 100 loop
         Before := Clock;
         if Arg2 = 1 then
            Trace.Job_Start (Trace.RP, Before);
            Trace.Job_End (Trace.RP);
         else
            Counter.Increment;
         end if;
         After := Clock;
         if I > 100 then
            Add (Ns (After - Before));
         end if;
      end loop;
      Set_True (Done);
   end Action;

   task body JA is
      Period : Time_Span;
      Next   : Time;
   begin
      Suspend_Until_True (Start_JA);
      Period := Milliseconds (Arg2);
      Next := Clock + 5 * Period;
      delay until Next;
      for I in 1 .. N loop
         Next := Next + Period;
         delay until Next;
         Add (Ns (Clock - Next));
      end loop;
      Set_True (Done);
   end JA;

   task body TS is
      T0, T1 : Time;
   begin
      Suspend_Until_True (Start_TS);
      --  cost of two back-to-back clock reads, to be subtracted
      for I in 1 .. N loop
         T0 := Clock;
         T1 := Clock;
         if Count2 < Max_Samples then
            Count2 := Count2 + 1;
            Samples2 (Count2) := Ns (T1 - T0);
         end if;
      end loop;
      for I in 1 .. N loop
         Set_True (SO_A);
         T0 := Clock;
         Suspend_Until_True (SO_A);
         T1 := Clock;
         Add (Ns (T1 - T0));
      end loop;
      Set_True (Done);
   end TS;

   task body Hand_B is
   begin
      Suspend_Until_True (Start_HB);
      loop
         Suspend_Until_True (SO_B);
         exit when Stop;
         Set_True (SO_A);
      end loop;
   end Hand_B;

   task body Hand_A is
      T0, T1 : Time;
   begin
      Suspend_Until_True (Start_HA);
      for I in 1 .. N + 200 loop
         T0 := Clock;
         Set_True (SO_B);          --  Hand_B (higher priority) preempts here
         Suspend_Until_True (SO_A);
         T1 := Clock;
         if I > 200 then
            Add (Ns (T1 - T0) / 2);
         end if;
      end loop;
      Stop := True;
      Set_True (SO_B);
      Set_True (Done);
   end Hand_A;

   task body Gaps is
      Finish : Time;
      Thr    : Long_Long_Integer;   --  set after the start signal (Arg2 is set by the main)
      Prev, T : Time;
      Last_Gap_At : Time := Time_First;
      D : Long_Long_Integer;
   begin
      Suspend_Until_True (Start_Gaps);
      Thr := Long_Long_Integer (Arg2);
      Finish := Clock + Seconds (N);
      Prev := Clock;
      loop
         T := Clock;
         D := Ns (T - Prev);
         if D > Thr then
            Add (D);
            if Last_Gap_At /= Time_First and then Count2 < Max_Samples then
               Count2 := Count2 + 1;
               Samples2 (Count2) := Ns (T - Last_Gap_At);
            end if;
            Last_Gap_At := T;
         end if;
         Prev := T;
         exit when T >= Finish;
      end loop;
      Set_True (Done);
   end Gaps;
end E3_Bench;
