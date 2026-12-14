#!/usr/bin/env python3
"""Exact fixed-priority schedule of the example, with the precedence between
tasks (offset-based view). The model assumes constant execution times (WCETs),
no overheads, no EES, one CPU.

Model (Hu and Gobbo Sec. 2, 6.2.1; the code of the example):
  RP  cyclic, T = 1 s, D = 0.5 s, priority 3 (highest of the three)
  OCP released at the END of the RP job that deposits a request, D = 0.8 s, prio 2
  ALR released at the END of the RP job that signals it,          D = 1.0 s, prio 1
Release patterns (which RP job k = 1, 2, ... releases what):
  paper : inferred comparison pattern, OCP at k = 2 mod 3, ALR at k = 0 mod 3   (3 transactions A, B, C of period 3 s;
          OCP and ALR never released by the same RP job)
  code  : OCP at k = 2 mod 5, ALR at k = 0 mod 3   (Auxiliary.Due_Activation(2) and
          Check_Due of the archive; hyperperiod 15 s; k = 12 releases BOTH)
Deadlines are relative to the task's own release (the Guide's task set).

usage: offset_sim.py            prints the tables
       offset_sim.py --selftest
"""
import math
import sys

D = {"RP": 0.5, "OCP": 0.8, "ALR": 1.0}
PRIO = {"RP": 3, "OCP": 2, "ALR": 1}
PATTERNS = {
    "paper": (lambda k: k % 3 == 2, lambda k: k % 3 == 0),
    "code": (lambda k: k % 5 == 2, lambda k: k % 3 == 0),
}
EPS = 1e-12


def simulate(C, pattern, rp_jobs=30):
    """Return {task: [(release, finish), ...]} for rp_jobs RP jobs (job k is
    released at k-1 seconds)."""
    ocp_rule, alr_rule = PATTERNS[pattern]
    ready = []       # [prio, seq, task, remaining, release, rp_index]
    seq = 0
    out = {"RP": [], "OCP": [], "ALR": []}
    t = 0.0
    next_rp = 1                      # index of the next RP job to release
    horizon_end = rp_jobs            # RP job rp_jobs is released at rp_jobs-1
    while True:
        # release RP jobs due
        while next_rp <= rp_jobs and next_rp - 1 <= t + EPS:
            seq += 1
            ready.append([PRIO["RP"], seq, "RP", C["RP"], float(next_rp - 1), next_rp])
            next_rp += 1
        if not ready:
            if next_rp > rp_jobs:
                break
            t = float(next_rp - 1)
            continue
        ready.sort(key=lambda j: (-j[0], j[1]))
        job = ready[0]
        next_release = float(next_rp - 1) if next_rp <= rp_jobs else math.inf
        run = min(job[3], next_release - t)
        t += run
        job[3] -= run
        if job[3] <= EPS:
            ready.pop(0)
            out[job[2]].append((job[4], t))
            if job[2] == "RP":
                k = job[5]
                if ocp_rule(k):
                    seq += 1
                    ready.append([PRIO["OCP"], seq, "OCP", C["OCP"], t, k])
                if alr_rule(k):
                    seq += 1
                    ready.append([PRIO["ALR"], seq, "ALR", C["ALR"], t, k])
    return out


def responses(sim):
    return {t: [(f - r) for r, f in jobs] for t, jobs in sim.items()}


def worst(sim):
    return {t: (max(v) if v else float("nan")) for t, v in responses(sim).items()}


def misses(sim):
    return {t: sum(1 for x in v if x > D[t] + 1e-9)
            for t, v in responses(sim).items()}


WCET_SETS = {
    # Hu and Gobbo Table 3 (nominal), Table 6 (factor 55, classic maximum),
    # Table 15 (offset-based maximum); seconds.
    "T3 nominal":        {"RP": 0.019333, "OCP": 0.007126, "ALR": 0.003582},
    "T6 classic max":    {"RP": 0.482597, "OCP": 0.312341, "ALR": 0.198645},
    "T15 offset max":    {"RP": 0.496961, "OCP": 0.497936, "ALR": 0.497844},
}


def selftest():
    ok = True

    def check(name, got, want, tol):
        nonlocal ok
        good = abs(got - want) <= tol
        ok &= good
        print(f"  {'ok  ' if good else 'FAIL'} {name}: {got:.6f} (expected {want:.6f})")

    C = WCET_SETS["T6 classic max"]
    s = simulate(C, "paper", 3)
    # Table 7 of the paper, best-case response times (BCET = WCET), measured
    # from the external event of each 3 s transaction: b RP 1.483, b OCP 1.795,
    # c RP 2.483, c ALR 2.681
    fin = {k: v for k, v in
           [("b RP", s["RP"][1][1]), ("b OCP", s["OCP"][0][1]),
            ("c RP", s["RP"][2][1]), ("c ALR", s["ALR"][0][1])]}
    print("Table 7 (Rmin) reproduced from the deterministic chain:")
    check("transaction_b RP", fin["b RP"], 1.483, 5e-4)
    check("transaction_b OCP", fin["b OCP"], 1.795, 5e-4)
    check("transaction_c RP", fin["c RP"], 2.483, 5e-4)
    check("transaction_c ALR", fin["c ALR"], 2.681, 1e-3)
    # classic RTA: all three released together at the critical instant (no EES,
    # no blocking, no overheads) -> R_ALR = sum of the three C
    print("Classic critical instant (independent tasks), Table 6 WCETs:")
    ind = {"RP": C["RP"], "OCP": C["RP"] + C["OCP"],
           "ALR": C["RP"] + C["OCP"] + C["ALR"]}
    check("R_ALR classic = C_RP + C_OCP + C_ALR", ind["ALR"], 0.993583, 1e-6)
    # the code pattern puts OCP and ALR behind the same RP job at k = 12: ALR
    # is released when RP completes, OCP (higher priority) runs first, and no
    # RP job is released inside that window with the Table 6 WCETs, so
    # R_ALR (from its own release) = C_OCP + C_ALR
    s = simulate(C, "code", 30)
    rA = [f - r for r, f in s["ALR"]]
    print("Code pattern, Table 6 WCETs: ALR released with OCP behind the same RP job (k = 12):")
    check("max R_ALR (code) = C_OCP + C_ALR", max(rA), C["OCP"] + C["ALR"], 1e-9)
    # with the Table 15 WCETs the same collision pushes ALR across the next RP
    # release, so a further RP job preempts ALR.
    s = simulate(WCET_SETS["T15 offset max"], "code", 30)
    rA = [f - r for r, f in s["ALR"]]
    C15 = WCET_SETS["T15 offset max"]
    hand = C15["OCP"] + C15["ALR"] + C15["RP"]       # one RP job preempts ALR
    print("Code pattern, Table 15 WCETs: the collision at k = 12 makes ALR miss its deadline:")
    check("max R_ALR (code) = C_OCP + C_ALR + C_RP", max(rA), hand, 1e-9)
    ok &= max(rA) > D["ALR"]
    print("SELFTEST", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def scale_search(base, pattern):
    """Search for a feasible scale by bisection, up to 4 times the input costs."""
    lo, hi = 0.0, 4.0
    for _ in range(60):
        mid = (lo + hi) / 2
        C = {k: v * mid for k, v in base.items()}
        if C["RP"] >= 1.0:
            hi = mid
            continue
        m = sum(misses(simulate(C, pattern, 30)).values())
        if m == 0:
            lo = mid
        else:
            hi = mid
    return lo


def main():
    if "--selftest" in sys.argv:
        return selftest()
    for name, C in WCET_SETS.items():
        print(f"\n== {name}: C_RP={C['RP']:.6f} C_OCP={C['OCP']:.6f} C_ALR={C['ALR']:.6f}")
        print(f"   U (paper rates 1,3,3 s) = {100*(C['RP'] + C['OCP']/3 + C['ALR']/3):.2f} %   "
              f"U (code rates 1,5,3 s) = {100*(C['RP'] + C['OCP']/5 + C['ALR']/3):.2f} %")
        for pat in ("paper", "code"):
            sim = simulate(C, pat, 30)
            w = worst(sim)
            m = misses(sim)
            print(f"   pattern {pat:5s}: worst response RP {w['RP']:.4f}  OCP {w['OCP']:.4f}  "
                  f"ALR {w['ALR']:.4f} s   deadline misses RP {m['RP']} OCP {m['OCP']} ALR {m['ALR']}"
                  f"   (jobs: {len(sim['RP'])}/{len(sim['OCP'])}/{len(sim['ALR'])} in 30 s)")
    print("\nFeasible uniform scaling over 30 s (search capped at 4x):")
    for name, C in WCET_SETS.items():
        for pat in ("paper", "code"):
            s = scale_search(C, pat)
            Cs = {k: v * s for k, v in C.items()}
            print(f"   {name:16s} {pat:5s}: x{s:.4f}  -> C = {Cs['RP']:.4f} / {Cs['OCP']:.4f} / {Cs['ALR']:.4f}  "
                  f"U paper-rates {100*(Cs['RP']+Cs['OCP']/3+Cs['ALR']/3):.2f} %")
    return 0


if __name__ == "__main__":
    sys.exit(main())
