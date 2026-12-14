# From Ravenscar Ada to C++

Real-Time Kernels and Systems · University of Padova · Makhlug Jafarov

Can a task miss its deadline when the processor has **less** work to do?

In the Ravenscar example, a producer runs once a second. Every third run it wakes a log reader. It also calls a second producer on runs 2, 7, 12 and so on. On run 12 both tasks wake up together. The log reader has lower priority, so it has to wait.

This project ports the Ada application to C++17 on Linux and compares two release patterns under fixed priorities. In the second pattern, the on-call producer is requested on runs 2, 5, 8 and so on. It runs more often but never wakes up alongside the reader. This pattern is consistent with the model in Hu and Gobbo’s report. Their exact implementation is unknown.

**Status** · Both implementations passed functional checks in a Linux VM. Neither met the workload calibration criterion there. The deadline comparison in the [report draft](technical-report/main.tex) is a prediction. Measurements on a dedicated Linux machine are pending.

## Explore the project

- [Ada baseline](code/ada-baseline) and [changes to the course example](references/changes.txt)
- [C++ port](code/cpp-port) and [how it maps Ravenscar features to POSIX](code/cpp-port/src/rt.hpp)
- [Response-time analysis](analysis/rta.py) and [schedule simulation](analysis/offset_sim.py)
- [Measurement procedure](code/HOST-SESSION.md) and [trace analysis](analysis/report.py)
- [LaTeX source](technical-report) and [bibliography](technical-report/references.bib)

## Reproduce the predictions

Run these commands from the repository root with Python 3.10 or later. They need no extra packages or real-time privileges.

```sh
make check
python3 -I analysis/rta.py
python3 -I analysis/offset_sim.py
```

Look for the Table 15 workload in the simulation. The model predicts a maximum log reader response of 1.493 seconds with the original pattern and 0.498 seconds with the alternative. The deadline is one second from the reader’s own release.

## Build

On Linux with GNAT, GPRbuild, GCC, G++ and GNU Make, run `make build`. This compiles both implementations. Read the [host instructions](code/HOST-SESSION.md) before running the real-time experiments.

To build the report with [Tectonic](https://tectonic-typesetting.github.io/), run `make report`. The first build downloads the required LaTeX packages.

## Sources

The Ada baseline adapts the University of Padova’s [Guide Extended Example](https://www.math.unipd.it/~tullio/RTS/2019/GEE.zip), described in chapter 7 of the [Ravenscar Guide](https://www.open-std.org/jtc1/sc22/wg9/n424.pdf) by Alan Burns, Brian Dobbing and Tullio Vardanega (2003).

The comparison uses the fixed-priority results from Giovanni Jiayi Hu and Alessio Gobbo, *MAST analysis of a Ravenscar precedence-constrained application with FPS and EDF scheduling* (University of Padova, 2020). Tables 3 and 6 give the independent-task cases. Tables 15 and 16 provide the high-load case and execution counts.

To inspect the Ada changes, save the original archive as `references/GEE.zip` and run `python3 -I analysis/archive_diff.py`. The script verifies the archive’s SHA-256 digest and writes `references/baseline.diff`.
