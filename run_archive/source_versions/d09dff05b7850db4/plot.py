#!/usr/bin/env python3
"""Render decoded BER, payload-exact success, and delivered payload rate by Red path."""

from __future__ import annotations

import argparse
from pathlib import Path

from validate import RECEIVERS, validate
from report import write_report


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
    records, pooled, evidence = write_report(args.output, checked)
    snrs = evidence["matrix"]["snr_db"]
    frames_per_condition = int(records[0]["frames"])
    labels = dict(zip(RECEIVERS, ("Standard OFDM", "Partial FFT", "Receiver 3", "Receiver 4")))
    colors = ("#31688e", "#35b779", "#d95f02", "#984ea3")
    for field, ylabel, filename in (
        ("decoded_ber", "Decoded payload BER", "decoded_ber"),
        ("psr", "Exact payload success fraction", "payload_success"),
        ("payload_goodput_bps", "Delivered payload / transmit time (bit/s)", "payload_goodput"),
        ("payload_goodput_bps_per_hz", "Delivered payload goodput (bit/s/Hz)", "payload_goodput_per_hz"),
    ):
        fig, axes = plt.subplots(4, 3, figsize=(13, 12), sharex=True, constrained_layout=True)
        for capture in range(1, 5):
            for hydrophone in range(1, 4):
                ax = axes[capture - 1, hydrophone - 1]
                for receiver, color in zip(RECEIVERS, colors):
                    rows = sorted((r for r in records if int(r["capture"]) == capture and
                                   int(r["hydrophone"]) == hydrophone and r["receiver"] == receiver),
                                  key=lambda r: float(r["snr_db"]))
                    values = [float(r[field]) if r[field] is not None else float("nan") for r in rows]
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

    fig, axes = plt.subplots(1, 3, figsize=(14, 4.8), layout="constrained")
    for ax, field, label in zip(axes,
            ("decoded_ber", "psr", "payload_goodput_bps_per_hz"),
            ("Decoded payload BER", "Exact payload success fraction", "Delivered payload goodput (bit/s/Hz)")):
        for receiver, color in zip(RECEIVERS, colors):
            selected = [r for r in pooled if r["receiver"] == receiver]
            ax.plot(snrs, [r[field] for r in selected], "o-", color=color, label=labels[receiver], markersize=4)
            if field == "decoded_ber" and any(r["decode_errors"] for r in selected):
                ax.fill_between(snrs, [r["ber_lower"] for r in selected],
                                [r["ber_upper"] for r in selected], color=color, alpha=0.13)
        ax.set(xlabel="Received-waveform SNR (dB)", ylabel=label, xticks=snrs)
        ax.set_ylim(0, 1 if field in ("decoded_ber", "psr") else max(r["configured_rate_bps_per_hz"] for r in pooled)*1.05)
        ax.grid(alpha=0.25)
    axes[0].legend(fontsize=8)
    fig.suptitle(f"One configuration; 12 paths; {int(pooled[0]['frames'])} frames per receiver/SNR\n"
                 f"Bandwidth = {evidence['occupied_bandwidth_hz']:g} Hz; measured points only")
    for extension in ("pdf", "png"):
        fig.savefig(args.output / f"pooled_metrics.{extension}", dpi=180)
    plt.close(fig)


if __name__ == "__main__":
    main()
