--  Workload_Config (added 2026-11-22, M. Jafarov; not in the canonical
--  archive): the Whetstone loads (Kilo_Whets) of the three tasks that run
--  Small_Whetstone, as variables fixed once at elaboration.
--
--  Canonical values are raw iteration counts tuned for an ERC32 (see the
--  comments in the *_parameters.adb files); on a host they give jobs of
--  about 0.1 ms instead of the predecessors' 19.3 / 7.1 / 3.6 ms. The loads
--  are therefore calibrated per host and per language to the SAME target
--  CPU time (tools/calibrate_fit.py), i.e. we match utilisation, not
--  iteration counts (spec 9.4). The same mechanism serves the utilisation
--  ramp of E4.
--
--  Command line of gee:  gee SECONDS [RP_LOAD OCP_LOAD ALR_LOAD]
--  Without the three loads the canonical values are used.
--  Read during elaboration, long before the tasks' first activation
--  (Activation_Manager delays them by 100 ms).
package Workload_Config is
   pragma Elaborate_Body;   --  the body reads the command line
   Canonical_RP  : constant Positive := 756;
   Canonical_OCP : constant Positive := 278;
   Canonical_ALR : constant Positive := 139;

   --  2026-11-22: release rule of On_Call_Producer. The archive releases it at
   --  every 5th RP job (jobs 2, 7, 12, ...: Auxiliary.Due_Activation with a
   --  counter modulo 5). Table 16 of Hu and Gobbo (6 OCP executions in 19 RP
   --  jobs) is only consistent with every 3rd job (2, 5, 8, ...), the rule of
   --  their model. Fifth argument of gee: OCP_EVERY, default 5 (archive).
   OCP_Every : Positive := 5;

   RP_Load  : Positive := Canonical_RP;
   OCP_Load : Positive := Canonical_OCP;
   ALR_Load : Positive := Canonical_ALR;
end Workload_Config;
