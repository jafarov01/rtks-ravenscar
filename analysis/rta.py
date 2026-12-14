#!/usr/bin/env python3
"""
Classic fixed-priority response-time analysis (Joseph & Pandya / Audsley,
with blocking under the Immediate Priority Ceiling Protocol). Times in milliseconds.

    w(n+1) = C_i + B_i + sum_{j in hp(i)} ceil(w(n) / T_j) * C_j

Tasks are treated as independent, sporadic ones at their minimum
inter-arrival time (the "Rate Monotonic"/classic analysis of Hu & Gobbo,
Tables 3 and 6). This model omits release jitter. The Linux value requires
measurement on the selected host.

2026-11-08, M. Jafarov.
"""
import math

# Activation_Log critical sections (Read by ALR, Write by EES) and the
# Request_Buffer ones (Deposit by RP, Extract by OCP): Hu & Gobbo's MAST
# model, rb_extract 2 us, al read 1 us (their blocking terms).
CS = {"rb_extract": 0.002, "rb_deposit": 0.002, "al_read": 0.001, "al_write": 0.001}

# priority, T (period / MIT), D, and the blocking term:
# B_i = longest critical section of a lower-priority task in a protected
# object whose ceiling is >= priority of task i.
# Ceilings after the 8 Nov fix: Request_Buffer 9, Activation_Log 11.
TASKS = [
    # name, prio, T, D, B
    ("External_Event_Server", 11, 5000, 100, CS["al_read"]),
    ("Regular_Producer", 7, 1000, 500, max(CS["rb_extract"], CS["al_read"])),
    ("On_Call_Producer", 5, 3000, 800, CS["al_read"]),
    ("Activation_Log_Reader", 3, 3000, 1000, 0.0),
]

CASES = {
    # Hu & Gobbo, Table 3 (nominal workload) and Table 6 (factor 55),
    # WCET in ms; EES = 10 us from their interrupt_transaction Rmin.
    "nominal (H&G Table 3)": {"External_Event_Server": 0.010, "Regular_Producer": 19.333,
                              "On_Call_Producer": 7.126, "Activation_Log_Reader": 3.582},
    "factor 55 (H&G Table 6)": {"External_Event_Server": 0.010, "Regular_Producer": 482.597,
                                "On_Call_Producer": 312.341, "Activation_Log_Reader": 198.645},
}
HG_RMAX = {
    "nominal (H&G Table 3)": {"External_Event_Server": 0.02102, "Regular_Producer": 20.434,
                              "On_Call_Producer": 26.592, "Activation_Log_Reader": 30.195},
    "factor 55 (H&G Table 6)": {"External_Event_Server": 0.02102, "Regular_Producer": 485.492,
                                "On_Call_Producer": 798.039, "Activation_Log_Reader": 997.454},
}


def rta(C, *, blocking=None, overhead=None, jitter=None, ocp_period=3000):
    """Independent-task sensitivity. All inputs in ms. Stop at first deadline exceedance."""
    tasks = [(n,p,ocp_period if p==5 else t,d,b if blocking is None else blocking[n])
             for n,p,t,d,b in TASKS]
    C = {n:C[n]+(overhead or {}).get(n,0.) for n,p,t,d,b in tasks}
    jitter = jitter or {}
    if not all(math.isfinite(x) and x >= 0 for x in [*C.values(),*jitter.values(),*(b for n,p,t,d,b in tasks)]) or ocp_period<=0:
        raise ValueError("invalid timing model")
    out = []
    for name, prio, T, D, B in tasks:
        hp = [(n, t) for (n, p, t, _, _) in tasks if p > prio]
        w = C[name] + B + sum(C[n] for n, _ in hp)
        steps = [w]
        while True:
            nxt = C[name] + B + sum(math.ceil((w+jitter.get(n,0.)) / t) * C[n] for n, t in hp)
            if nxt == w or nxt > D:
                w = nxt
                break
            w = nxt
            steps.append(w)
        out.append((name, C[name], B, w, D, steps))
    return out


if __name__=="__main__":
    for case, C in CASES.items():
        U = sum(C[n] / T for (n, _, T, _, _) in TASKS)
        print(f"\n== {case}: U = {100*U:.3f} % (H&G MAST, with overheads: "
              f"{'2.68' if 'nominal' in case else '65.68'} %)")
        print(f"{'task':24}{'C':>10}{'B':>8}{'R (ours)':>12}{'D':>7}{'R (MAST)':>12}  ok  iterations")
        for name, c, b, r, d, steps in rta(C):
            print(f"{name:24}{c:10.3f}{b:8.3f}{r:12.3f}{d:7d}{HG_RMAX[case][name]:12.3f}  "
                  f"{'yes' if r <= d else 'NO '}  {' -> '.join(f'{s:.3f}' for s in steps)}")
