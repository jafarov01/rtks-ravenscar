#!/usr/bin/env python3
"""Analyse a trace dump (format version 1) written by the Ada baseline
(src/trace.adb) or, later, by the C++ port. Same script for both.

usage: analyze_trace.py TRACE.csv [--skip-ms N] [--csv]

Per task it reports: jobs, deadline misses, response time, release jitter,
CPU time per job (execution time without preemption), preemptions.

Definitions (stated so that the TR can cite them):
  release      RP: planned release instant (periodic grid).
               OCP, ALR, EES: instant of the release request, taken by the
               releaser just before the releasing call (EES: inside the
               interrupt handler). The k-th release is paired with the
               k-th job (FIFO).
  start        first instruction of the job body (after the wake-up).
  end          after the last instruction of the job body.
  response     end - release.
  release jitter (start latency)  start - release.
  deadline miss  response > D   (D from the Ravenscar Guide task set).
  preemptions  number of jobs of higher-priority tasks that START inside
               [start, end] of the job. Valid because the whole program
               runs on one CPU. Interrupt-handler bursts are not counted.
  cpu          CPU time consumed by the job (Ada.Execution_Time /
               CLOCK_THREAD_CPUTIME_ID); 0 if the platform has none.
All values come from measurements: maxima are observed maxima, not WCETs.
"""
import argparse
import statistics
import sys

# Task set of the Ravenscar Guide example (deadline-monotonic priorities).
TASKS = {
    #        priority, deadline ms
    "EES": (11, 100.0),
    "RP": (7, 500.0),
    "OCP": (5, 800.0),
    "ALR": (3, 1000.0),
}
ORDER = ["RP", "OCP", "ALR", "EES"]


def parse(lines):
    jobs = {t: [] for t in TASKS}
    rels = {t: [] for t in TASKS}
    summary = {}
    header = None
    for n, line in enumerate(lines, 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        f = line.split(",")
        kind = f[0]
        if kind == "H":
            header = f
        elif kind == "J":
            jobs[f[1]].append(dict(seq=int(f[2]), release=int(f[3]),
                                   start=int(f[4]), end=int(f[5]),
                                   cpu=int(f[6])))
        elif kind == "R":
            rels[f[1]].append(int(f[3]))
        elif kind == "P":
            summary["P"] = int(f[2])
        elif kind == "W":
            summary["W"] = tuple(int(x) for x in f[2:6])
        elif kind == "S":
            summary[f[1]] = tuple(int(x) for x in f[2:6])
        else:
            raise ValueError(f"line {n}: unknown record kind {kind!r}")
    if header is None:
        raise ValueError("no H line: not a trace dump")
    return header, jobs, rels, summary


# Releases of these tasks MERGE when a second request arrives before the
# first one has been consumed (Suspension_Object Set_True; boolean barrier
# of the interrupt handler): two requests, one job. OCP is a queue (request
# five indices, four usable slots): every accepted request is one job.
MERGING = {"ALR", "EES"}


class TraceError(Exception):
    """The trace is inconsistent: do not use it for results."""


def pair_releases(jobs, rels):
    """Fill job['release'] for the sporadic tasks.

    FIFO tasks (OCP): k-th release with k-th job; the counts must agree
    (one request may still be queued at the end of the run).
    MERGING tasks (ALR, EES): a job takes the first unconsumed release; all
    other unconsumed releases stamped before that job started were merged
    into it. Returns a list of warnings (merged releases are reported).
    Raises TraceError when a release is later than the start of the job it
    was paired with, or when FIFO counts disagree by more than one.
    """
    warnings = []
    for t in TASKS:
        if t == "RP":
            continue
        js = sorted(jobs[t], key=lambda j: j["start"])
        rs = sorted(rels[t])
        if t in MERGING:
            p = 0
            merged = 0
            for j in js:
                if p >= len(rs):
                    raise TraceError(f"{t}: job {j['seq']} has no release")
                j["release"] = rs[p]
                p += 1
                while p < len(rs) and rs[p] < j["start"]:
                    p += 1
                    merged += 1
            if len(rs) - p > 1:
                raise TraceError(f"{t}: {len(rs) - p} releases never served")
            if merged:
                warnings.append(f"{t}: {merged} release(s) merged into an "
                                f"earlier pending job (jobs {len(js)}, "
                                f"releases {len(rs)})")
        else:
            if not (0 <= len(rs) - len(js) <= 1):
                raise TraceError(f"{t}: {len(rs)} releases but {len(js)} "
                                 f"jobs: pairing would be wrong")
            for j, r in zip(js, rs):
                j["release"] = r
    for t in TASKS:
        for j in jobs[t]:
            if j["release"] > j["start"]:
                raise TraceError(f"{t} job {j['seq']}: release "
                                 f"{j['release']} is after start "
                                 f"{j['start']}")
    return warnings


def irq_latency(rels, irq_abs_ns, epoch_ns):
    """Send-to-handler latency (ms) per interrupt: handler stamp (EES
    release) minus the absolute send instant read by irq_source just before
    kill(). Both are CLOCK_MONOTONIC, so this is a check of the clock base
    as well: a value that is not small and positive means the axes differ."""
    out = []
    for sent, rel in zip(irq_abs_ns, sorted(rels["EES"])):
        out.append((epoch_ns + rel - sent) / 1e6)
    return out


def quantile(xs, q):
    xs = sorted(xs)
    if not xs:
        return float("nan")
    i = min(len(xs) - 1, int(round(q * (len(xs) - 1))))
    return xs[i]


def analyse(jobs, skip_ns=0, guard=()):
    res = {}
    for t in ORDER:
        js = [j for j in jobs[t] if j["release"] >= skip_ns]
        prio, dl_ms = TASKS[t]
        higher = [u for u in TASKS if TASKS[u][0] > prio]
        resp = [(j["end"] - j["release"]) / 1e6 for j in js]
        jit = [(j["start"] - j["release"]) / 1e6 for j in js]
        cpu = [j["cpu"] / 1e6 for j in js]
        pre = []
        for j in js:
            c = 0
            for u in higher:
                c += sum(1 for k in jobs[u]
                         if j["start"] < k["start"] < j["end"])
            c += sum(1 for u,k in guard if u in higher and j["start"] < k["start"] < j["end"])
            pre.append(c)
        res[t] = dict(jobs=len(js), misses=sum(1 for r in resp if r > dl_ms),
                      deadline_ms=dl_ms, resp=resp, jit=jit, cpu=cpu,
                      pre=pre)
    return res


def fmt(xs, unit=""):
    if not xs:
        return "n/a"
    return (f"min {min(xs):.3f} / med {statistics.median(xs):.3f} / "
            f"p99 {quantile(xs, .99):.3f} / max {max(xs):.3f}{unit}")


def report(header, res, summary, out=sys.stdout):
    print(f"implementation={header[2]} clock={header[3]}", file=out)
    if "P" in summary:
        print(f"release rule: OCP released by every {summary['P']}-th RP job "
              f"({'archive' if summary['P'] == 5 else 'NON-ARCHIVE: deviation'})",
              file=out)
    if "W" in summary:
        w = summary["W"]
        print(f"workload (kilo-whets) RP/OCP/ALR = {w[0]}/{w[1]}/{w[2]}; "
              f"exceptions swallowed by the workload: {w[3]}", file=out)
        if w[3]:
            print("WARNING: the workload swallowed exceptions: its job "
                  "times are not valid", file=sys.stderr)
    for t in ORDER:
        r = res[t]
        s = summary.get(t)
        print(f"\n{t}  (D = {r['deadline_ms']:.0f} ms)", file=out)
        print(f"  jobs {r['jobs']}   deadline misses {r['misses']}   "
              f"preemptions (total) {sum(r['pre'])}", file=out)
        if s and (s[1] or s[3]):
            print(f"  WARNING: dropped jobs {s[1]}, dropped releases {s[3]}",
                  file=out)
        print(f"  response  [ms] {fmt(r['resp'])}", file=out)
        print(f"  start lat [ms] {fmt(r['jit'])}", file=out)
        print(f"  cpu/job   [ms] {fmt(r['cpu'])}", file=out)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("trace")
    ap.add_argument("--skip-ms", type=float, default=0.0,
                    help="ignore jobs released before this time (warm-up)")
    ap.add_argument("--irq", help="stderr file of irq_source (IRQ,n,abs_ns "
                    "lines): also report send-to-handler latency")
    a = ap.parse_args(argv)
    with open(a.trace) as fh:
        header, jobs, rels, summary = parse(fh)
    try:
        warns = pair_releases(jobs, rels)
    except TraceError as e:
        print(f"TRACE REJECTED: {e}", file=sys.stderr)
        return 3
    for w in warns:
        print(f"WARNING: {w}", file=sys.stderr)
    res = analyse(jobs, int(a.skip_ms * 1e6))
    report(header, res, summary)
    if a.irq:
        if len(header) < 6:
            print("trace has no epoch_ns in the H line", file=sys.stderr)
            return 3
        irq = []
        with open(a.irq) as fh:
            for line in fh:
                if line.startswith("IRQ,"):
                    irq.append(int(line.split(",")[2]))
        lat = irq_latency(rels, irq, int(header[5]))
        print(f"\nsend-to-handler latency [ms] {fmt(lat)}")
        if lat and (min(lat) < 0 or max(lat) > 50):
            print("TRACE REJECTED: send-to-handler latency negative or "
                  "> 50 ms: the two clocks are not on the same base",
                  file=sys.stderr)
            return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
