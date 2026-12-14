"""Check the two calibration logs at the same five inputs."""
import math
from pathlib import Path
import sys

LOADS = {100, 1000, 3000, 10000, 30000}

def read(path):
    data = {}
    clean = False
    for line in Path(path).read_text().splitlines():
        if line.startswith("E,"):
            _, k, x, y = line.split(",")
            k = int(k)
            pair = float(x), float(y)
            if k in data or not all(map(math.isfinite, pair)):
                raise ValueError(f"{path}: duplicate or nonfinite row K={k}")
            data[k] = pair
        if "(must be 0):" in line:
            if int(line.split(":")[-1]):
                raise ValueError(f"{path}: workload anomalies")
            clean = True
    if data.keys() != LOADS or not clean:
        raise ValueError(f"{path}: incomplete or unexpected workload set or missing anomaly counter")
    return data

def compare(left, right):
    a, b = read(left), read(right)
    for k in sorted(LOADS):
        if not all(math.isclose(x,y,rel_tol=1e-5) for x,y in zip(a[k],b[k])):
            raise ValueError(f"K={k}: {a[k]} differs from {b[k]}")
        print(f"K={k} sum and check agree: {a[k]} / {b[k]}")

if __name__ == "__main__":
    compare(*sys.argv[1:])
