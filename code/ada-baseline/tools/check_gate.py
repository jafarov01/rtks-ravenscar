#!/usr/bin/env python3
"""Acceptance gate before E2 (spec 4.3, report Sec. 5): inside the application,
the median CPU time per job of each task must be within TOL (default 3 %) of
(a) the target job time of the predecessors (Table 3: RP 19.333, OCP 7.126,
ALR 3.582 ms) and (b) the median of the stand-alone `calibrate` at the same
load on the same host. If not, stop before E2: the host or the calibration
is not good enough.

usage: check_gate.py TRACE --standalone CALIBRATE_OUTPUT [--tol 0.03]
The loads come from the W record of the trace.
"""
import argparse
from pathlib import Path
import statistics
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import analyze_trace as a  # noqa: E402

TARGET_MS = {"RP": 19.333, "OCP": 7.126, "ALR": 3.582}


def standalone_medians(path):
    d = {}
    for line in Path(path).read_text().splitlines():
        if line.startswith("C,"):
            f = line.strip().split(",")
            d[int(f[1])] = int(f[7]) / 1e6     # cpu median, ms
    return d


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("--standalone", required=True)
    ap.add_argument("--tol", type=float, default=0.03)
    ap.add_argument("--skip-jobs", type=int, default=1,
                    help="jobs ignored at the start of each task (warm-up)")
    n = ap.parse_args(argv)
    with open(n.trace) as fh:
        header, jobs, rels, summary = a.parse(fh)
    if "W" not in summary:
        print("trace has no W record")
        return 3
    loads = dict(zip(("RP", "OCP", "ALR"), summary["W"][:3]))
    sa = standalone_medians(n.standalone)
    bad = 0
    print(f"{'task':4} {'load':>8} {'app median ms':>14} {'target ms':>10} "
          f"{'dev':>7} {'standalone ms':>14} {'dev':>7}  jobs  gate")
    for t in ("RP", "OCP", "ALR"):
        cpu = [j["cpu"] / 1e6 for j in jobs[t]][n.skip_jobs:]
        if len(cpu) < 3:
            print(f"{t}: only {len(cpu)} jobs, run longer")
            bad += 1
            continue
        med = statistics.median(cpu)
        tgt = TARGET_MS[t]
        st = sa.get(loads[t])
        d1 = med / tgt - 1
        d2 = (med / st - 1) if st else float("nan")
        ok = abs(d1) <= n.tol and st is not None and abs(d2) <= n.tol
        bad += not ok
        print(f"{t:4} {loads[t]:>8} {med:>14.3f} {tgt:>10.3f} {d1*100:>6.1f}% "
              f"{(st or float('nan')):>14.3f} {d2*100:>6.1f}%  {len(cpu):>4}  "
              f"{'PASS' if ok else 'FAIL'}")
    print("GATE " + ("PASSED" if not bad else "FAILED: stop before E2"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
