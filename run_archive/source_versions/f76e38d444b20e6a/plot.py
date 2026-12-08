#!/usr/bin/env python3
"""Render decoded BER, payload-exact success, and delivered payload rate by Red path."""

from __future__ import annotations

import argparse
import csv
from pathlib import Path

from validate import RECEIVERS, validate


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    checked = validate(args.output)
    if checked["scope"] != "full":
        raise SystemExit("Twelve-panel figures require the full validated campaign; this is a smoke run.")
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    with (args.output / "aggregate.csv").open(newline="", encoding="utf-8") as stream:
        records = list(csv.DictReader(stream))
    frames_per_condition = int(records[0]["frames"])
    snrs = sorted({float(row["snr_db"]) for row in records})
    labels = dict(zip(RECEIVERS, ("Standard OFDM", "Partial FFT", "Receiver 3", "Receiver 4")))
    colors = ("#31688e", "#35b779", "#d95f02", "#984ea3")
    for field, ylabel, filename in (
        ("decoded_ber", "Decoded payload BER", "decoded_ber"),
        ("psr", "Exact payload success fraction", "payload_success"),
        ("payload_goodput_bps", "Delivered payload / transmit time (bit/s)", "payload_goodput"),
    ):
        fig, axes = plt.subplots(4, 3, figsize=(13, 12), sharex=True, constrained_layout=True)
        for capture in range(1, 5):
            for hydrophone in range(1, 4):
                ax = axes[capture - 1, hydrophone - 1]
                for receiver, color in zip(RECEIVERS, colors):
                    rows = sorted((r for r in records if int(r["capture"]) == capture and
                                   int(r["hydrophone"]) == hydrophone and r["receiver"] == receiver),
                                  key=lambda r: float(r["snr_db"]))
                    values = [float(r[field]) if r[field] else float("nan") for r in rows]
                    ax.plot([float(r["snr_db"]) for r in rows], values, "o-", markersize=3,
                            color=color, label=labels[receiver])
                    if field == "decoded_ber" and any(int(r["decode_errors"]) for r in rows):
                        ax.fill_between([float(r["snr_db"]) for r in rows],
                            [float(r["ber_lower"]) for r in rows], [float(r["ber_upper"]) for r in rows],
                            color=color, alpha=0.13)
                ax.set_title(f"Red {capture} / hydrophone {hydrophone}")
                ax.grid(alpha=0.25)
                ax.set_xticks(snrs)
                ax.set_ylim(bottom=0)
                if field in ("psr", "decoded_ber"):
                    ax.set_ylim(0, 1)
                if capture == 4:
                    ax.set_xlabel("Received-waveform SNR (dB)")
                if hydrophone == 1:
                    ax.set_ylabel(ylabel)
        axes[0, 0].legend(fontsize=8)
        fig.suptitle(f"{frames_per_condition} frames per SNR and path; complex AWGN; "
                     "shared received samples across receivers")
        for extension in ("pdf", "png"):
            fig.savefig(args.output / f"{filename}.{extension}", dpi=180)
        plt.close(fig)


if __name__ == "__main__":
    main()
