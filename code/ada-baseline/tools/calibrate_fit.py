#!/usr/bin/env python3
"""Turn the output of `calibrate` into Whetstone loads (Kilo_Whets) that
give the predecessors' job times on THIS host and THIS language.

usage: calibrate_fit.py CALIBRATE_OUTPUT [--scale S]

Method (spec 9.4: match utilisation, not iteration count): job time is
linear in Kilo_Whets, so ns_per_kwhet = least-squares slope of the MEDIAN
wall times (with a fixed offset for the clock reads);
load = round((target - offset) / ns_per_kwhet).
The medians are used because the maxima of a noisy host would calibrate
the load to the noise. The report states the observed spread so the
reader can judge. Targets are the nominal execution times of Hu and Gobbo
(Table 3): RP 19.333 ms, OCP 7.126 ms, ALR 3.582 ms. --scale multiplies
all three (utilisation ramp, E4).
"""
import argparse
from pathlib import Path
import sys

# Target job times (ms) of the predecessors: T3 = nominal (Table 3), T6 = the
# highest load of the classic analysis (Table 6), T15 = the offset-based
# maximum (Table 15). --shape picks one, --scale multiplies it (E4 ramp).
SHAPES = {
    "T3": {"RP": 19.333, "OCP": 7.126, "ALR": 3.582},
    "T6": {"RP": 482.597, "OCP": 312.341, "ALR": 198.645},
    "T15": {"RP": 496.961, "OCP": 497.936, "ALR": 497.844},
}
TARGET_MS = SHAPES["T3"]


def read(path):
    pts = []
    for line in Path(path).read_text().splitlines():
        if line.startswith("C,"):
            f = line.strip().split(",")
            k, reps, mn, med, p99, mx, cpu = (int(x) for x in f[1:8])
            pts.append(dict(k=k, reps=reps, min=mn, med=med, p99=p99,
                            max=mx, cpu=cpu))
    if len(pts) < 2:
        raise SystemExit("need at least two K values in the input")
    return pts


def fit(pts):
    """Least squares line  median = offset + slope * K.  The offset is the
    cost of the two clock reads around the call (a few microseconds) and
    must not be attributed to the workload."""
    n = len(pts)
    sk = sum(p["k"] for p in pts)
    sm = sum(p["med"] for p in pts)
    skk = sum(p["k"] * p["k"] for p in pts)
    skm = sum(p["k"] * p["med"] for p in pts)
    slope = (n * skm - sk * sm) / (n * skk - sk * sk)   # ns per kilo-whet
    offset = (sm - slope * sk) / n
    worst = max(abs(p["med"] - (offset + slope * p["k"])) / p["med"]
                for p in pts)
    return slope, offset, worst


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("calibrate_output")
    ap.add_argument("--scale", type=float, default=1.0)
    ap.add_argument("--shape", choices=sorted(SHAPES), default="T3")
    a = ap.parse_args(argv)
    pts = read(a.calibrate_output)
    slope, offset, worst = fit(pts)
    print(f"ns per kilo-whet: {slope:.1f}, fixed offset {offset:.0f} ns "
          f"(clock reads)  (worst relative deviation of a median from the "
          f"line {worst*100:.2f} %)")
    for p in pts:
        print(f"  K={p['k']:>6}  median {p['med']/1e6:8.3f} ms  "
              f"max {p['max']/1e6:8.3f} ms  (max/median {p['max']/p['med']:.2f})")
    loads = {t: max(1, round((ms * a.scale * 1e6 - offset) / slope))
             for t, ms in SHAPES[a.shape].items()}
    print("loads for the targets (x%.2f): RP=%d OCP=%d ALR=%d"
          % (a.scale, loads["RP"], loads["OCP"], loads["ALR"]))
    print("run:  gee SECONDS %d %d %d" % (loads["RP"], loads["OCP"],
                                          loads["ALR"]))
    if worst > 0.03:
        print("WARNING: not linear within 3 %: host too noisy or K range "
              "too small; do not trust these loads", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
