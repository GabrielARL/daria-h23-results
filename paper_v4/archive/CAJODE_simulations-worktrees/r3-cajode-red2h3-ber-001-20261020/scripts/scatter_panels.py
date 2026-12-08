"""Five-column frame-error panels for the CAJODE p0 slide reproduction.

The visual grammar is adapted from JadeJcade's ``scatter_parts.py``: frame
payload BER above and the exact-payload share over the registered denominator
below. For CAJODE in attempt 003, that denominator is all 47 attempts per cell.
CAJODE is a fifth receiver column; it never replaces or relabels a baseline.
"""
from __future__ import annotations

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import matplotlib.ticker  # noqa: E402
import numpy as np  # noqa: E402

BLUE, ORANGE, INK = "#003D7C", "#EF7C00", "#000000"
WIDTH, HEADER, ROW, MIN_FOOTER = 5.58, 0.22, 1.0, 0.62
FOOTER_LINE_HEIGHT, FOOTER_PADDING = 0.085, 0.18
SNRS = tuple(float(value) for value in range(0, 31, 2))
LABELS = {
    "standard": "Standard",
    "partial_fft": "Partial FFT",
    "receiver6": "JADE",
    "joint_cwz": "JADE-P",
    "cajode": "CAJODE",
}
ZERO_LINE_NOTE = (
    "Orange: scored frames with errors at their BER; blue points at 0: scored frames without errors. "
    "The blue curve uses all CAJODE attempts and each cached baseline's plotted rows."
)


def style() -> None:
    matplotlib.rcParams.update(
        {
            "font.family": "serif",
            "font.serif": ["Times New Roman"],
            "mathtext.fontset": "stix",
            "font.size": 11,
            "text.color": INK,
            "axes.labelcolor": INK,
            "xtick.color": INK,
            "ytick.color": INK,
            "axes.edgecolor": INK,
            "axes.linewidth": 0.6,
            "axes.spines.top": False,
            "axes.spines.right": False,
            "pdf.fonttype": 42,
        }
    )


def footer_height(note: str) -> float:
    return max(MIN_FOOTER, FOOTER_PADDING + FOOTER_LINE_HEIGHT * len(note.splitlines()))


def footer_axis_clearance(fig) -> float:
    """Return the rendered vertical gap between the footer and x-axis labels."""
    fig.canvas.draw()
    renderer = fig.canvas.get_renderer()
    footer_box = fig.texts[-1].get_window_extent(renderer=renderer)
    label_boxes = [
        axis.xaxis.label.get_window_extent(renderer=renderer)
        for axis in fig.axes
        if axis.get_xlabel()
    ]
    if not label_boxes:
        raise ValueError("figure has no x-axis labels above the footer")
    return min(box.y0 for box in label_boxes) - footer_box.y1


def slide_figure(*, n, pilots, receivers, errors, payload, cells, part, note):
    """Return a slide-sized five-column panel and its cell summaries.

    ``errors[(receiver, pilot, snr)]`` contains the payload-error count for
    every scored frame.  ``cells`` records scored coverage; CAJODE cells also
    carry attempted and unscored counts so missing hard words remain visible
    without being converted into invented bit-error values.
    """
    style()
    height = HEADER + ROW * len(pilots) + footer_height(note)
    fig = plt.figure(figsize=(WIDTH, height))
    left, right = 0.105, 0.995
    rng = np.random.default_rng(260101 + n + part)
    floor = min(1 / payload[(receiver, pilot)] for receiver in receivers for pilot in pilots)
    zero = floor / 2.2
    ylim = (zero / 1.6, 0.85)
    coverage_notes: list[str] = []
    lines: list[str] = []

    for row_index, pilot in enumerate(pilots):
        top = 1 - (HEADER + ROW * row_index) / height
        for column_index, receiver in enumerate(receivers):
            width = (right - left) / len(receivers)
            x0 = left + column_index * width + 0.009
            axes_width = width - 0.018
            ax = fig.add_axes([x0, top - 0.58 / height, axes_width, 0.56 / height])
            good = fig.add_axes([x0, top - 0.85 / height, axes_width, 0.24 / height], sharex=ax)
            cell = cells[f"{pilot:g}/{receiver}"]
            bits = payload[(receiver, pilot)]
            shares: list[float] = []
            counts: list[int] = []
            denominators: list[int] = []
            unscored: list[int] = []

            for snr in SNRS:
                values = np.asarray(errors[(receiver, pilot, snr)], dtype=int)
                scored = int(cell["scored_frames_per_snr"][f"{snr:g}"])
                if len(values) != scored:
                    raise ValueError(
                        f"histogram/metadata mismatch for {receiver}, {pilot:g}%, {snr:g} dB: "
                        f"{len(values)} != {scored}"
                    )
                bad = values[values > 0] / bits
                ax.scatter(
                    snr + rng.uniform(-0.32, 0.32, len(bad)),
                    bad,
                    s=0.9,
                    alpha=0.35,
                    color=ORANGE,
                    edgecolors="none",
                    rasterized=True,
                )
                none = int(np.sum(values == 0))
                ax.scatter(
                    snr + rng.uniform(-0.32, 0.32, none),
                    np.full(none, zero),
                    s=0.9,
                    alpha=0.35,
                    color=BLUE,
                    edgecolors="none",
                    rasterized=True,
                )
                denominator = int(cell["share_denominator_per_snr"][f"{snr:g}"])
                if denominator < scored:
                    raise ValueError(
                        f"invalid exact-payload denominator for {receiver}, {pilot:g}%, {snr:g} dB: "
                        f"{denominator} < {scored}"
                    )
                shares.append(100 * none / denominator)
                counts.append(scored)
                denominators.append(denominator)
                unscored.append(int(cell["unscored_frames_per_snr"][f"{snr:g}"]))

            count_text = str(counts[0]) if len(set(counts)) == 1 else f"{min(counts)}-{max(counts)}"
            sample_16 = f" (n={counts[len(SNRS) // 2]})" if len(set(counts)) > 1 else ""
            sample_30 = f" (n={counts[-1]})" if len(set(counts)) > 1 else ""
            lines.append(
                f"N = {n}, {LABELS[receiver]}, {pilot:g} % pilots, {bits:,} payload bits: "
                f"scored frames per SNR {count_text}; exact-payload share over the registered denominator "
                f"{shares[0]:.1f} % at 0 dB, {shares[len(SNRS) // 2]:.1f} %{sample_16} at 16 dB, "
                f"{shares[-1]:.1f} %{sample_30} at 30 dB; denominator range "
                f"{min(denominators)}-{max(denominators)}"
            )
            ax.axhline(zero, color="#BBBBBB", lw=0.4, linestyle=(0, (1, 2.5)), zorder=0)
            ax.set_yscale("log")
            ax.set_ylim(*ylim)
            ax.set_xlim(-1, 31)
            ax.set_yticks([zero, 1e-3, 1e-2, 1e-1])
            ax.set_yticklabels(["0", "0.001", "0.01", "0.1"] if column_index == 0 else [])
            ax.yaxis.set_minor_locator(matplotlib.ticker.NullLocator())
            ax.grid(axis="y", color="#DDDDDD", linewidth=0.4)
            ax.set_axisbelow(True)
            ax.tick_params(axis="x", labelbottom=False, length=0)
            ax.tick_params(labelsize=5.6, length=2, pad=1)
            if row_index == 0:
                ax.set_title(LABELS[receiver], fontsize=7.5, pad=3, weight="bold")
            if column_index == 0:
                if len({payload[(candidate, pilot)] for candidate in receivers}) != 1:
                    raise ValueError(f"payload length differs across receivers at {pilot:g}% pilots")
                ax.set_ylabel("BER", fontsize=6.3, labelpad=1)
                fig.text(
                    0.012,
                    top - 0.45 / height,
                    f"{pilot:g}% pilots",
                    rotation=90,
                    ha="center",
                    va="center",
                    fontsize=7.3,
                    weight="bold",
                )
                fig.text(
                    0.034,
                    top - 0.45 / height,
                    f"{bits:,} bits",
                    rotation=90,
                    ha="center",
                    va="center",
                    fontsize=5.8,
                )

            flags: list[str] = []
            if int(cell["paths"]) < 12:
                flags.append(f"{cell['paths']}/12 paths")
            total_unscored = sum(unscored)
            if total_unscored:
                flags.append(f"{total_unscored} unscored")
                coverage_notes.append(
                    f"{LABELS[receiver]}, {pilot:g}%: {total_unscored} attempted frames had no payload-error score"
                )
            omitted = int(cell.get("unexecuted_rows_left_out", 0))
            if omitted:
                flags.append(f"{omitted} not run")
                coverage_notes.append(f"{LABELS[receiver]}, {pilot:g}%: {omitted} early-stop rows were not run")
            if flags:
                ax.text(
                    0.98,
                    0.96,
                    "\n".join(flags),
                    transform=ax.transAxes,
                    ha="right",
                    va="top",
                    fontsize=4.3,
                    weight="bold",
                    bbox=dict(facecolor="white", edgecolor="none", alpha=0.9, pad=0.4),
                )

            good.plot(SNRS, shares, "-", color=BLUE, lw=1.0)
            good.fill_between(SNRS, shares, color=BLUE, alpha=0.10, linewidth=0)
            good.set_ylim(-5, 110)
            good.set_yticks([0, 100])
            good.set_yticklabels(["0", "100"] if column_index == 0 else [])
            good.set_xticks([0, 10, 20, 30])
            good.tick_params(labelsize=5.6, length=2, pad=1)
            count_note = f"\nn={counts[-1]}" if len(set(counts)) > 1 else ""
            good.text(
                0.97,
                0.12,
                f"{shares[-1]:.1f}% at 30 dB{count_note}",
                ha="right",
                va="bottom",
                color=INK,
                transform=good.transAxes,
                fontsize=5.8,
                bbox=dict(facecolor="white", edgecolor="none", alpha=0.85, pad=0.6),
            )
            if column_index == 0:
                good.set_ylabel("exact payload\n(%)", fontsize=5.3, labelpad=1, linespacing=0.9)
            if row_index == len(pilots) - 1:
                good.set_xlabel("SNR (dB)", fontsize=6.3, labelpad=1)
            else:
                good.tick_params(labelbottom=False)

    fig.text(left, 0.012, note, fontsize=5.0, va="bottom", linespacing=1.2)
    return fig, lines, coverage_notes
