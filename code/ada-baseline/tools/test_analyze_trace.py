#!/usr/bin/env python3
"""Self-test of analyze_trace.py on a hand-made trace with known answers.
Run: python3 -I tools/test_analyze_trace.py   (exit 0 = pass)"""
import io
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import analyze_trace as a  # noqa: E402

MS = 1_000_000
TRACE = f"""# synthetic
H,1,test,CLOCK_MONOTONIC,1
J,RP,1,{100*MS},{101*MS},{140*MS},{30*MS}
J,RP,2,{1100*MS},{1100*MS},{1700*MS},{600*MS}
J,OCP,1,-1,{120*MS},{150*MS},{10*MS}
J,EES,1,-1,{130*MS},{135*MS},{2*MS}
R,OCP,1,{110*MS}
R,EES,1,{125*MS}
S,RP,2,0,0,0
S,OCP,1,0,1,0
S,ALR,0,0,0,0
S,EES,1,0,1,0
"""


def main():
    header, jobs, rels, summary = a.parse(io.StringIO(TRACE))
    a.pair_releases(jobs, rels)
    res = a.analyse(jobs)
    # RP job 1: response 40 ms, start latency 1 ms, not missed;
    # job 2: response 600 ms > D=500 ms -> one miss
    assert res["RP"]["jobs"] == 2
    assert res["RP"]["misses"] == 1, res["RP"]["misses"]
    assert abs(res["RP"]["resp"][0] - 40.0) < 1e-9
    assert abs(res["RP"]["jit"][0] - 1.0) < 1e-9
    # OCP: released 110, started 120, ended 150 -> response 40, latency 10;
    # EES (prio 11) started at 130 inside [120,150] -> 1 preemption.
    # RP (prio 7) started at 101, before OCP started: not a preemption.
    assert abs(res["OCP"]["resp"][0] - 40.0) < 1e-9
    assert abs(res["OCP"]["jit"][0] - 10.0) < 1e-9
    assert res["OCP"]["pre"] == [1], res["OCP"]["pre"]
    # RP job 1 [101,140]: OCP started at 120 but has lower priority;
    # EES (higher) started at 130 -> 1 preemption.
    assert res["RP"]["pre"][0] == 1, res["RP"]["pre"]
    assert abs(res["EES"]["resp"][0] - 10.0) < 1e-9
    assert res["EES"]["misses"] == 0
    # unknown record kind must be rejected, not silently ignored
    try:
        a.parse(io.StringIO("H,1,x,y,1\nX,1\n"))
    except ValueError:
        pass
    else:
        raise AssertionError("bad record accepted")
    # --- pairing: merged ALR releases (two requests, one job) -----------
    t2 = (f"H,1,t,C,1,0\nJ,ALR,1,-1,{300*MS},{310*MS},0\n"
          f"R,ALR,1,{200*MS}\nR,ALR,2,{250*MS}\n")
    h, j2, r2, _ = a.parse(io.StringIO(t2))
    w = a.pair_releases(j2, r2)
    assert j2["ALR"][0]["release"] == 200 * MS      # first of the merged
    assert any("merged" in x for x in w), w
    # --- pairing: FIFO count mismatch must be rejected (OCP) ------------
    t3 = (f"H,1,t,C,1,0\nJ,OCP,1,-1,{300*MS},{310*MS},0\n"
          f"R,OCP,1,{200*MS}\nR,OCP,2,{250*MS}\nR,OCP,3,{260*MS}\n")
    h, j3, r3, _ = a.parse(io.StringIO(t3))
    try:
        a.pair_releases(j3, r3)
    except a.TraceError:
        pass
    else:
        raise AssertionError("OCP count mismatch accepted")
    # --- a release after its job's start must be rejected ---------------
    t4 = (f"H,1,t,C,1,0\nJ,OCP,1,-1,{100*MS},{110*MS},0\n"
          f"R,OCP,1,{200*MS}\n")
    h, j4, r4, _ = a.parse(io.StringIO(t4))
    try:
        a.pair_releases(j4, r4)
    except a.TraceError:
        pass
    else:
        raise AssertionError("release after start accepted")
    # --- send-to-handler latency: epoch + stamp - send ------------------
    lat = a.irq_latency({"EES": [100 * MS]}, [5_000_000_000 + 99 * MS],
                        5_000_000_000)
    assert abs(lat[0] - 1.0) < 1e-9, lat
    print("analyze_trace self-test: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
