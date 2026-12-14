# Dedicated Linux session

Use this procedure to collect timing data on a dedicated Linux machine. Allow at least three uninterrupted hours plus time to diagnose and repeat. The 48 application traces alone take 120 min 48 s. Never run two campaigns together.

## Before running

Use an authorised, quiet physical machine with at least two online CPUs, consecutively numbered from 0, systemd with the cgroup v2 cpuset controller, and working FIFO scheduling, memory locking and priority-protect mutexes. Prefer a real-time kernel. Arrange a spare physical core for housekeeping and the signal source. Check CPU topology, sibling activity, frequency policy, background load and IRQ placement with the administrator. The launch mask alone was insufficient for GNAT in development. A cpuset constrains the application, but does not stop unrelated work from using the CPU.

Start from a clean checkout. Tools include Bash, GNU make, GCC/G++ with C++17, GNAT, gprbuild, glibc, Python 3.10+, procps, util-linux, rt-tests, coreutils, sed, grep, awk and systemd-run. The rehearsal used Debian 13 and GNAT 14. Check the installed runtime sources against the version described in the report. Keep a second terminal available. Do not change global scheduling limits or turn off throttling to force a pass.

From the repository root, record the revision and verify the source files and CPU layout.

```sh
git rev-parse HEAD
sha256sum -c SHA256SUMS
lscpu -e=CPU,CORE,SOCKET,ONLINE
cat /sys/fs/cgroup/cgroup.controllers
systemd-detect-virt
python3 -I analysis/offset_sim.py --selftest
python3 -I code/ada-baseline/tools/test_analyze_trace.py
```

The expected output from systemd-detect-virt on bare metal is "none" with nonzero status. Select a CPU after checking the topology. The helper uses the next logical CPU modulo the online count. Verify it is on another physical core. Use a protected directory and inspect the source before privileged execution.

## Bring-up

The example uses CPU 1. Change it to the selected CPU. Run only on a host where you have permission to create scopes and run FIFO jobs.

```sh
cd code
CPU=1
sudo ./host-bringup.sh "$CPU"
```

Retain the exact directory printed. Read host.txt, cyclictest.txt, cpp-suites.txt, e1-conformance.md, control.log, fit files and summary.md. Record host configuration and any interference in a separate session note. Check every mandatory test, including the Ada and C++ negative controls. The final timing tolerance is 2 ms. Each calibration uses 500 repetitions per input. The maximum relative fit residual must be at most 3%. After one warm-up job, the application median for each loaded task must agree within 3% with both its target and its stand-alone measurement.

**Stop on failure.** Inspect the failed test or calibration and preserve the rejected folder. Check CPU isolation, frequency changes, thermal drift, fit range, memory locking, scheduler policy and timer noise. Changing the calibration range requires updating the protocol and repeating it for both ports. Never relabel a rehearsal. QUICK=1 always produces development data. The strict gate is necessary even if all functional tests passed.

## Campaign and analysis

Only after a clean exit and BRING-UP PASSED, set SESSION to the single printed directory. Keep the same machine, boot, CPU and build. No wildcard selection.

```sh
SESSION=/absolute/path/to/the/printed/host-directory
sudo ./run-experiments.sh "$SESSION" "$CPU"
python3 -I ../analysis/report.py "$SESSION/experiments"
```

If root owns the session and prevents analysis, copy the complete session back into an owner-writable directory and run the last command there with the corrected path. Keep the original raw data unchanged. A partial campaign has no complete runs.json. Start a fresh bring-up after resolving any failure. Do not merge sessions.

The matrix comprises eight nominal runs and forty ramp runs. Each uses 151 s to score 150 producer releases. The overhead suite runs twice per language. Confirm that there are 48 rows in derived/summary.csv, 192 in tasks.csv, 32 in e3.csv, 16 in table16.csv and 380 in collisions.csv, excluding headers. Check each trace against its sidecars. Keep the last producer and interrupt as interference only. Check the first miss using the affected job's own release and deadline.

Read the load status before comparing languages. OUTSIDE points may show a phenomenon but do not support matched-demand claims. A miss at a valid point is a result. Report disagreements between repetitions, unmatched loads and any role of throttling or noise. Examine E3 gaps, action and probe cost before explaining a difference. Table 16 uses the first 19 release slots of the alternative full T15 runs. Check phase and counting conventions before comparing to the paper.

## Return

Bring back the entire session, its raw trace sidecars, generated files, environment notes and matching source manifest. Review the raw data before drawing conclusions. Keep machine identifiers and private logs out of the repository.

After validating a complete session, run the following from the repository root to generate the report tables and plot. The import rejects rehearsal data and refuses to replace results from a different session.

```sh
python3 -I analysis/import_results.py "$SESSION/experiments"
make report
```
