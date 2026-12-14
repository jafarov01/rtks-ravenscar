#!/usr/bin/env python3
"""Reconcile the hand RTA (analysis/rta.py, no overheads) with the MAST
results of Hu and Gobbo.

Provenance of the numbers (read from the page images of the report on
22 Nov 2026): MAST Rmax from Table 3 (p.21, nominal) and Table 6 (p.23,
factor 55): RP 20.434 / 485.492, OCP 26.592 / 798.039, ALR 30.195 / 997.454
ms. Overheads of the MAST model from Sec. 5.1.1-5.1.2 (pp. 12-13): ticker
3.844 us per 1 ms tick, worst context switch 3.090 us. The response times can be
recomputed with analysis/rta.py.

Model of the gap  MAST Rmax - hand R:
    1 ms tick jitter (RP only; tick scheduling, p.13)
  + ceil(MAST Rmax / 1 ms) ticks x 3.844 us      (ticker as a task of period 1 ms)
  + 2 context switches x 3.090 us per job in the busy window
    (RP: EES+RP = 2 jobs; OCP: 3; ALR: 4).
The model has no free parameter. Run to see how well it predicts.
"""
import math

TICK_OVH, CTX = 3.844e-3, 3.090e-3      # ms
# task: (hand R, MAST Rmax, release jitter, jobs in the busy window)
CASES = {
    "nominal  RP":  (19.345, 20.434, 1.0, 2),
    "nominal  OCP": (26.470, 26.592, 0.0, 3),
    "nominal  ALR": (30.051, 30.195, 0.0, 4),
    "factor55 RP":  (482.609, 485.492, 1.0, 2),
    "factor55 OCP": (794.949, 798.039, 0.0, 3),
    "factor55 ALR": (993.593, 997.454, 0.0, 4),
}
for name, (hand, mast, jit, jobs) in CASES.items():
    gap = mast - hand
    pred = jit + math.ceil(mast) * TICK_OVH + 2 * jobs * CTX
    print(f"{name:13s} gap {gap:7.3f} ms  predicted {pred:7.3f} ms  "
          f"error {1000*(gap-pred):6.1f} us  "
          f"({100*(gap-pred)/gap:5.1f} % of the gap)")
