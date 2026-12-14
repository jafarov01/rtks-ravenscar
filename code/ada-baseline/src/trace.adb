with CPU_Clock;
with Production_Workload;
with Workload_Config;
with Ada.Text_IO;

package body Trace is

   use Ada.Real_Time;

   type Job_Record is record
      Release    : Time;
      Start      : Time;
      Finish     : Time;
      CPU_Used   : Time_Span;
   end record;

   type Job_Array     is array (1 .. Capacity) of Job_Record;
   type Release_Array is array (1 .. Capacity) of Time;

   type Task_Log is record
      Jobs          : Job_Array;
      Releases      : Release_Array;
      Job_Count     : Natural := 0;
      Job_Dropped   : Natural := 0;
      Rel_Count     : Natural := 0;
      Rel_Dropped   : Natural := 0;
      --  state of the job in progress (touched by the owning task only)
      Pend_Release  : Time := Time_First;
      Pend_Start    : Time := Time_First;
      Pend_CPU      : Time_Span := Time_Span_Zero;
   end record;

   Logs : array (Task_Id) of Task_Log;

   Stopped : Boolean := False
     with Volatile;

   --  Locked at elaboration, before the tasks run: the buffers above and the
   --  task stacks are then resident (mlockall populates), so no page fault
   --  falls inside a measured job. The C++ port does the same.
   Memory_Lock_Result : constant Integer := CPU_Clock.Lock_Memory;

   ---------------
   -- Job_Start --
   ---------------

   procedure Job_Start (Id : Task_Id; Release : Time := Time_First) is
   begin
      if Stopped then
         return;
      end if;
      Logs (Id).Pend_Release := Release;
      Logs (Id).Pend_Start   := Clock;
      if Use_CPU_Time then
         Logs (Id).Pend_CPU := CPU_Clock.Now;
      end if;
   end Job_Start;

   -------------
   -- Job_End --
   -------------

   procedure Job_End (Id : Task_Id) is
      Finish : constant Time := Clock;
      CPU    : Time_Span := Time_Span_Zero;
   begin
      if Stopped then
         return;
      end if;
      if Use_CPU_Time then
         CPU := CPU_Clock.Now - Logs (Id).Pend_CPU;
      end if;
      declare
         L : Task_Log renames Logs (Id);
      begin
         if L.Job_Count < Capacity then
            L.Job_Count := L.Job_Count + 1;
            L.Jobs (L.Job_Count) :=
              (Release  => L.Pend_Release,
               Start    => L.Pend_Start,
               Finish   => Finish,
               CPU_Used => CPU);
         else
            L.Job_Dropped := L.Job_Dropped + 1;
         end if;
      end;
   end Job_End;

   ------------------
   -- Mark_Release --
   ------------------

   procedure Mark_Release (Id : Task_Id; Stamp : Time) is
      L : Task_Log renames Logs (Id);
   begin
      if Stopped then
         return;
      end if;
      if L.Rel_Count < Capacity then
         L.Rel_Count := L.Rel_Count + 1;
         L.Releases (L.Rel_Count) := Stamp;
      else
         L.Rel_Dropped := L.Rel_Dropped + 1;
      end if;
   end Mark_Release;

   ----------
   -- Stop --
   ----------

   procedure Stop is
   begin
      Stopped := True;
   end Stop;

   ----------
   -- Dump --
   ----------

   --  Output format, version 1 (identical for the Ada and the C++ port):
   --
   --    # comment lines start with '#'
   --    H,1,<implementation>,<epoch clock>,<time unit ns>,<epoch_ns>
   --         epoch_ns: absolute CLOCK_MONOTONIC instant of time 0 of the
   --         trace, so that other CLOCK_MONOTONIC readings (the interrupt
   --         source, the C++ port) can be put on the same axis
   --    J,<task>,<seq>,<release_ns>,<start_ns>,<end_ns>,<cpu_ns>
   --         one line per completed job; release_ns is -1 when the task
   --         is sporadic (the release is then in the R lines)
   --    R,<task>,<seq>,<release_ns>
   --         one line per release request of a sporadic task
   --    P,1,<ocp_every>
   --         release rule: On_Call_Producer is released by every N-th RP job
   --         (N = 5: the archive; N = 3: the rule of the predecessors' Table 16)
   --    W,1,<rp_kilowhets>,<ocp_kilowhets>,<alr_kilowhets>,<exceptions_seen>
   --         the Whetstone loads in force during the run
   --    S,<task>,<jobs>,<jobs_dropped>,<releases>,<releases_dropped>
   --         one summary line per task
   --
   --  Pairing of sporadic releases with jobs (k-th R with k-th J, FIFO)
   --  is done offline by tools/analyze_trace.py.

   function Image (N : Long_Long_Integer) return String is
      S : constant String := Long_Long_Integer'Image (N);
   begin
      if S (S'First) = ' ' then
         return S (S'First + 1 .. S'Last);
      else
         return S;
      end if;
   end Image;

   function Image (N : Natural) return String is
   begin
      return Image (Long_Long_Integer (N));
   end Image;

   --  Time_Span to whole nanoseconds without overflowing a 32-bit Integer
   --  (a run of 150 s is already 1.5E11 ns).
   function To_NS (D : Time_Span) return Long_Long_Integer is
      Secs : constant Integer := D / Seconds (1);
      Rest : constant Time_Span := D - Seconds (Secs);
   begin
      return Long_Long_Integer (Secs) * 1_000_000_000
        + Long_Long_Integer (Rest / Nanoseconds (1));
   end To_NS;

   procedure Dump (Epoch : Time) is
      use Ada.Text_IO;

      function Rel (T : Time) return Long_Long_Integer is
      begin
         return To_NS (T - Epoch);
      end Rel;
   begin
      Put_Line ("# trace dump, Ada baseline (GNAT, Ravenscar profile)");
      Put_Line ("# times: nanoseconds since Epoch (Activation_Manager."
                & "System_Start_Time), Ada.Real_Time.Clock");
      Put_Line ("# mlockall result:" & Integer'Image (Memory_Lock_Result)
                & " (0 = memory locked)");
      declare
         SC : Seconds_Count;
         TS : Time_Span;
      begin
         Split (Epoch, SC, TS);
         Put_Line ("H,1,ada,CLOCK_MONOTONIC,1,"
                   & Image (Long_Long_Integer (SC) * 1_000_000_000
                            + Long_Long_Integer (TS / Nanoseconds (1))));
      end;
      Put_Line ("P,1," & Image (Workload_Config.OCP_Every));
      Put_Line ("W,1," & Image (Workload_Config.RP_Load) & ","
                & Image (Workload_Config.OCP_Load) & ","
                & Image (Workload_Config.ALR_Load) & ","
                & Image (Production_Workload.Exceptions_Seen));
      for Id in Task_Id loop
         declare
            L : Task_Log renames Logs (Id);
         begin
            for K in 1 .. L.Job_Count loop
               declare
                  J : Job_Record renames L.Jobs (K);
                  R : constant String :=
                    (if J.Release = Time_First
                     then "-1" else Image (Rel (J.Release)));
               begin
                  Put_Line ("J," & Task_Id'Image (Id) & "," & Image (K) & ","
                            & R & "," & Image (Rel (J.Start)) & ","
                            & Image (Rel (J.Finish)) & ","
                            & Image (To_NS (J.CPU_Used)));
               end;
            end loop;
            for K in 1 .. L.Rel_Count loop
               Put_Line ("R," & Task_Id'Image (Id) & "," & Image (K) & ","
                         & Image (Rel (L.Releases (K))));
            end loop;
            Put_Line ("S," & Task_Id'Image (Id) & ","
                      & Image (L.Job_Count) & "," & Image (L.Job_Dropped)
                      & "," & Image (L.Rel_Count) & ","
                      & Image (L.Rel_Dropped));
         end;
      end loop;
   end Dump;

end Trace;
