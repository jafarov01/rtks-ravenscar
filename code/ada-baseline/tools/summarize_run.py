#!/usr/bin/env python3
"""One CSV line per run for the E2/E4 summaries.
usage: summarize_run.py TRACE EXP LANG SHAPE SCALE   (prints one line; --header prints the header)
Columns: experiment, language, ocp_every, shape, scale, loads, jobs RP/OCP/ALR/EES,
misses RP/OCP/ALR/EES, max response ms RP/OCP/ALR/EES, median CPU ms RP/OCP/ALR,
status (OK or REJECTED:<reason>), trace.
"""
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import analyze_trace as a  # noqa: E402

HEADER = ("experiment,language,ocp_every,shape,scale,loads_rp_ocp_alr,"
          "jobs_rp,jobs_ocp,jobs_alr,jobs_ees,miss_rp,miss_ocp,miss_alr,miss_ees,"
          "maxresp_ms_rp,maxresp_ms_ocp,maxresp_ms_alr,maxresp_ms_ees,"
          "cpu_med_ms_rp,cpu_med_ms_ocp,cpu_med_ms_alr,status,trace")


def main():
    if "--header" in sys.argv:
        print(HEADER)
        return 0
    trace, exp, lang, shape, scale = sys.argv[1:6]
    with open(trace) as fh:
        header, jobs, rels, summary = a.parse(fh)
    w = summary.get("W", (0, 0, 0, 0))
    every = summary.get("P", 5)
    status = "OK"
    try:
        a.pair_releases(jobs, rels)
    except a.TraceError as e:
        status = "REJECTED:" + str(e).replace(",", ";")
    n = {t: len(jobs[t]) for t in a.ORDER}
    res = a.analyse(jobs) if status == "OK" else None
    def g(k, t, f):
        return f(res[t][k]) if res and res[t][k] else ""
    miss = [res[t]["misses"] if res else "" for t in ("RP", "OCP", "ALR", "EES")]
    mx = [f"{max(res[t]['resp']):.3f}" if res and res[t]["resp"] else "" for t in ("RP", "OCP", "ALR", "EES")]
    cpu = [f"{statistics.median(res[t]['cpu']):.3f}" if res and res[t]["cpu"] else "" for t in ("RP", "OCP", "ALR")]
    print(",".join(str(x) for x in [exp, lang, every, shape, scale, "/".join(map(str, w[:3])),
                                    n["RP"], n["OCP"], n["ALR"], n["EES"], *miss, *mx, *cpu,
                                    status, os.path.basename(trace)]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
