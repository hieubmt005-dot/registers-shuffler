#!/usr/bin/env python3
"""Summarize TVLA t-value files written by tb_rf_tvla.

Usage: python3 scripts/tvla_report.py tvla/t_*.txt
For each file and leakage model it prints max |t|, where it happens and how
many samples cross the 4.5 threshold. Optional: --plot writes one PNG per
file (needs matplotlib).
"""
import sys
from collections import defaultdict

TH = 4.5
MODELS = ["hw_all", "hd_all", "hw_e", "hd_e"]


def load(path):
    head, rows = "", []
    with open(path) as f:
        for line in f:
            if line.startswith("# B="):
                head = line[2:].strip()
            elif line.startswith("#") or not line.strip():
                continue
            else:
                m, c, e, t = line.split()
                rows.append((m, int(c), int(e), float(t)))
    return head, rows


def fmt_t(t):
    return ">1e6 (const)" if abs(t) >= 1e8 else f"{t:8.1f}"


def summarize(path):
    head, rows = load(path)
    by = defaultdict(list)
    for m, c, e, t in rows:
        by[m].append((abs(t), t, c, e))
    print(f"\n== {path}\n   {head}")
    print(f"   {'model':7s} {'max|t|':>14s} {'cycle':>6s} {'entry':>6s} {'#|t|>4.5':>9s} {'#samples':>9s}  verdict")
    for m in MODELS:
        v = by.get(m, [])
        if not v:
            continue
        a, t, c, e = max(v)
        n_leak = sum(1 for x in v if x[0] > TH)
        verdict = "LEAK" if n_leak else "pass"
        print(f"   {m:7s} {fmt_t(t):>14s} {c:6d} {e if e >= 0 else '-':>6} {n_leak:9d} {len(v):9d}  {verdict}")
    return head, by


def plot(path, head, by):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, axs = plt.subplots(4, 1, figsize=(10, 9), sharex=True)
    for ax, m in zip(axs, MODELS):
        per_cycle = defaultdict(float)
        for a, t, c, e in by.get(m, []):
            per_cycle[c] = max(per_cycle[c], min(a, 1e3))   # clip "const" for the plot
        xs = sorted(per_cycle)
        ax.plot(xs, [per_cycle[x] for x in xs], lw=0.8)
        ax.axhline(TH, color="r", ls="--", lw=0.8)
        ax.set_ylabel(f"{m}\nmax|t|")
        ax.set_yscale("symlog", linthresh=10)
    axs[-1].set_xlabel("cycle after reset")
    fig.suptitle(head, fontsize=9)
    out = path.rsplit(".", 1)[0] + ".png"
    fig.savefig(out, dpi=120)
    print(f"   plot: {out}")


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--plot"]
    for p in args:
        h, b = summarize(p)
        if "--plot" in sys.argv:
            plot(p, h, b)
