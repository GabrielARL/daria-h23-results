#!/usr/bin/env python3
"""Static H1-H3 plots from the current EXP-04 derived BER table."""
import csv
from pathlib import Path
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

output = Path(sys.argv[1])
with (output / "ber_by_snr.csv").open(newline="") as f:
    rows = list(csv.DictReader(f))
fig, axes = plt.subplots(3, 3, figsize=(12, 9), sharex=True, sharey=True, layout="constrained")
for ri, (n, rate) in enumerate(((1024, "1/2"), (2048, "1/4"), (2048, "1/2"))):
    for ci, h in enumerate((1,2,3)):
        ax = axes[ri,ci]
        subset = [r for r in rows if int(r["fft_length"]) == n and r["code_rate"] == rate and int(r["hydrophone"]) == h]
        for pilot, color in ((2.5,"#2768a5"), (5.,"#ba5c1e"), (15.,"#268363")):
            curve = sorted([r for r in subset if float(r["pilot_percent"]) == pilot], key=lambda r: float(r["snr_db"]))
            if curve:
                ax.plot([float(r["snr_db"]) for r in curve], [float(r["ber"]) for r in curve], "o-",
                        markersize=3, color=color, label=f"{pilot:g}% pilots")
        count = sum(int(r["cases"]) for r in subset)
        ax.set_title(f"N={n}, rate {rate}, H{h}\n{count:,}/9,024 eligible cases", fontsize=10)
        if not subset:
            ax.text(.5,.5,"Pending",transform=ax.transAxes,ha="center",va="center",color="0.5")
        ax.set(yscale="symlog", ylim=(0,.6), xlim=(0,30))
        ax.set_yscale("symlog", linthresh=1e-5)
        ax.grid(alpha=.2)
        if ci == 0: ax.set_ylabel("Payload BER")
        if ri == 2: ax.set_xlabel("SNR (dB)")
        if curve or subset: ax.legend(fontsize=7)
fig.suptitle("Paper DARIA EXP-04: current published cases; missing cases omitted", fontsize=13)
fig.savefig(output / "ber_h123.png", dpi=170)
fig.savefig(output / "ber_h123.pdf")
plt.close(fig)
