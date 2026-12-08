#!/usr/bin/env python3
"""Plot authenticated DARIA campaign results available at one checkpoint.

The two baseline curves come from the pinned paper reduction.  The current
DARIA curve is reconstructed only from case ranges covered by authenticated
chunk receipts.  Active, uncheckpointed cases are deliberately ignored.
"""

from __future__ import annotations

import csv
import hashlib
import json
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

try:
    import tomllib  # Python 3.11+
except ModuleNotFoundError:
    import tomli as tomllib  # Python 3.10 plotting environment

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D


CAMPAIGN = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/"
    "execution-001/campaign-exec-002"
)
BASELINE_GRID = Path(
    "/home/gabiel/Documents/GitHub/joint/"
    "short_paper_cajode_coral_assets/data/plotted_grid.csv"
)
OUT = Path(__file__).resolve().parent

PILOTS = ("p025", "p05", "p15")
PILOT_PERCENT = {"p025": 2.5, "p05": 5.0, "p15": 15.0}
PILOT_FROM_PERCENT = {value: key for key, value in PILOT_PERCENT.items()}
REDS = (1, 2, 3, 4)
SNRS = tuple(range(0, 31, 2))
FRAMES = 47
HYDROPHONE = 1
RECEIVERS = ("standard", "partial_fft", "daria")
LABELS = {
    "standard": "Standard",
    "partial_fft": "Partial FFT",
    "daria": "Full-objective DARIA",
}
COLORS = {"standard": "#2166ac", "partial_fft": "#e08214", "daria": "#7b3294"}
MARKERS = {"standard": "o", "partial_fft": "s", "daria": "^"}
LINESTYLES = {"standard": "-", "partial_fft": "-", "daria": "--"}
BER_YMIN = 1e-5
ZERO_LINE_ANCHOR = BER_YMIN / 10


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path):
    with path.open("rb") as handle:
        return tomllib.load(handle)


def authenticated_ranges(status: dict) -> tuple[list[tuple[int, int]], list[dict]]:
    receipts = []
    for path in sorted((CAMPAIGN / "chunks").glob("ordinal-*.toml")):
        data = load_toml(path)
        if data.get("status") != "finished":
            raise SystemExit(f"non-finished chunk receipt: {path}")
        if not data.get("scaffold_verified_after_chunk"):
            raise SystemExit(f"scaffold identity failed: {path}")
        if not data.get("source_identity_verified_after_chunk"):
            raise SystemExit(f"source identity failed: {path}")
        start, stop = int(data["ordinal_start"]), int(data["ordinal_stop"])
        expected = stop - start + 1
        counts = data.get("status_counts", {})
        if int(data.get("completed_new", -1)) != expected:
            raise SystemExit(f"incomplete chunk receipt: {path}")
        if int(data.get("skipped_valid", -1)) != 0:
            raise SystemExit(f"unexpected skipped cases: {path}")
        if int(counts.get("decoded_usable", -1)) != expected:
            raise SystemExit(f"unusable case in chunk receipt: {path}")
        receipts.append(
            {
                "path": str(path),
                "sha256": sha256(path),
                "start": start,
                "stop": stop,
            }
        )

    expected_start = 1
    for receipt in receipts:
        if receipt["start"] != expected_start:
            raise SystemExit("chunk receipts are not contiguous")
        expected_start = receipt["stop"] + 1
    receipt_stop = expected_start - 1
    if len(receipts) != int(status["completed_chunks"]):
        raise SystemExit("receipt count disagrees with controller checkpoint")
    if receipt_stop != int(status["completed_cases"]):
        raise SystemExit("receipt coverage disagrees with controller checkpoint")
    return [(item["start"], item["stop"]) for item in receipts], receipts


def baseline_rows() -> list[dict]:
    rows = []
    with BASELINE_GRID.open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            if row["figure"] != "replay_n1024_h1":
                continue
            if row["receiver"] not in ("standard", "partial_fft"):
                continue
            percent = float(row["pilot_percent"])
            if percent not in PILOT_FROM_PERCENT:
                continue
            rows.append(
                {
                    "receiver": row["receiver"],
                    "pilot_id": PILOT_FROM_PERCENT[percent],
                    "pilot_percent": percent,
                    "red": int(row["red"]),
                    "hydrophone": int(row["hydrophone"]),
                    "snr_db": int(float(row["snr_db"])),
                    "bit_errors": int(row["bit_errors"]),
                    "total_bits": int(row["total_bits"]),
                    "frames": int(row["frames"]),
                    "availability": "complete_pinned_baseline",
                }
            )
    expected = 2 * len(PILOTS) * len(REDS) * len(SNRS)
    if len(rows) != expected:
        raise SystemExit(f"expected {expected} baseline points, found {len(rows)}")
    return rows


def current_daria_rows(ranges: list[tuple[int, int]], candidate_sha: str) -> list[dict]:
    authenticated = set()
    for start, stop in ranges:
        authenticated.update(range(start, stop + 1))

    grouped: dict[tuple[str, int, int], list[tuple[int, int, int]]] = defaultdict(list)
    cases_root = CAMPAIGN / "cases"
    for completion_path in sorted(cases_root.glob("**/completion.toml")):
        completion = load_toml(completion_path)
        ordinal = int(completion["ordinal"])
        if ordinal not in authenticated:
            continue
        if not completion.get("atomic_complete") or not completion.get("ber_eligible"):
            raise SystemExit(f"ineligible authenticated case: {completion_path}")
        if completion.get("status") != "decoded_usable":
            raise SystemExit(f"unusable authenticated case: {completion_path}")

        case_dir = completion_path.parent
        result_path = case_dir / "result.toml"
        input_path = case_dir / "input.toml"
        expected_result_sha = completion["artifact_sha256"]["result.toml"]
        if sha256(result_path) != expected_result_sha:
            raise SystemExit(f"result hash mismatch: {result_path}")
        result = load_toml(result_path)
        inputs = load_toml(input_path)
        if inputs.get("candidate_source_sha256") != candidate_sha:
            raise SystemExit(f"candidate source mismatch: {input_path}")
        if not inputs.get("reference_match"):
            raise SystemExit(f"reference identity mismatch: {input_path}")
        if result.get("status") != "decoded_usable" or not result.get("ber_eligible"):
            raise SystemExit(f"result eligibility mismatch: {result_path}")

        pilot = str(inputs["pilot_id"])
        red = int(inputs["capture"])
        hydrophone = int(inputs["hydrophone"])
        snr = int(float(inputs["snr_db"]))
        frame = int(inputs["frame"])
        if pilot not in PILOTS or red not in REDS or hydrophone != HYDROPHONE or snr not in SNRS:
            raise SystemExit(f"case outside requested plot scope: {input_path}")
        grouped[(pilot, red, snr)].append(
            (frame, int(result["payload_errors"]), int(inputs["payload_bits"]))
        )

    rows = []
    for (pilot, red, snr), records in sorted(grouped.items()):
        frames = sorted(record[0] for record in records)
        if frames != list(range(1, FRAMES + 1)):
            # A point is not plotted until all 47 frames are authenticated.
            continue
        bits = {record[2] for record in records}
        if len(bits) != 1:
            raise SystemExit(f"payload size changed within {pilot}, Red {red}, {snr} dB")
        rows.append(
            {
                "receiver": "daria",
                "pilot_id": pilot,
                "pilot_percent": PILOT_PERCENT[pilot],
                "red": red,
                "hydrophone": HYDROPHONE,
                "snr_db": snr,
                "bit_errors": sum(record[1] for record in records),
                "total_bits": FRAMES * next(iter(bits)),
                "frames": FRAMES,
                "availability": "authenticated_current_campaign",
            }
        )
    return rows


def write_points(rows: list[dict]) -> Path:
    path = OUT / "daria_available_n1024_h1_points.csv"
    fields = (
        "receiver",
        "pilot_id",
        "pilot_percent",
        "red",
        "hydrophone",
        "snr_db",
        "bit_errors",
        "total_bits",
        "frames",
        "availability",
    )
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    return path


def render(rows: list[dict], completed_cases: int, expected_cases: int) -> tuple[Path, Path]:
    series = defaultdict(list)
    for row in rows:
        series[(row["pilot_id"], row["red"], row["receiver"])].append(row)

    with plt.rc_context(
        {
            "font.family": "serif",
            "font.size": 7.5,
            "axes.titlesize": 8.5,
            "axes.labelsize": 7.5,
            "xtick.labelsize": 7,
            "ytick.labelsize": 7,
            "pdf.fonttype": 42,
        }
    ):
        fig, axes = plt.subplots(3, 4, figsize=(7.2, 4.75), sharex=True, sharey=True)
        for row_index, pilot in enumerate(PILOTS):
            for column_index, red in enumerate(REDS):
                ax = axes[row_index, column_index]
                for receiver in RECEIVERS:
                    values = sorted(
                        series[(pilot, red, receiver)], key=lambda item: item["snr_db"]
                    )
                    if not values:
                        continue
                    snrs = [item["snr_db"] for item in values]
                    bers = [item["bit_errors"] / item["total_bits"] for item in values]
                    line = [ber if ber > 0 else ZERO_LINE_ANCHOR for ber in bers]
                    visible = [index for index, ber in enumerate(bers) if ber >= BER_YMIN]
                    ax.plot(
                        snrs,
                        line,
                        color=COLORS[receiver],
                        linewidth=0.8,
                        linestyle=LINESTYLES[receiver],
                        clip_on=True,
                    )
                    ax.plot(
                        [snrs[index] for index in visible],
                        [bers[index] for index in visible],
                        linestyle="none",
                        marker=MARKERS[receiver],
                        markersize=2.8,
                        color=COLORS[receiver],
                        markeredgewidth=0.55,
                    )

                available = len(series[(pilot, red, "daria")])
                if available < len(SNRS):
                    message = "DARIA pending" if available == 0 else f"DARIA: {available}/16 SNRs"
                    ax.text(
                        0.97,
                        0.06,
                        message,
                        transform=ax.transAxes,
                        ha="right",
                        va="bottom",
                        color="#666666",
                        fontsize=6.2,
                        bbox={"facecolor": "white", "edgecolor": "none", "alpha": 0.78, "pad": 1.1},
                    )
                ax.set_yscale("log", nonpositive="mask")
                ax.set_ylim(BER_YMIN, 1)
                ax.set_xlim(-0.6, 30.6)
                ax.set_yticks([1e-1, 1e-3, 1e-5])
                ax.set_xticks([0, 10, 20, 30])
                ax.tick_params(length=2, pad=2)
                ax.grid(True, alpha=0.25, linewidth=0.4)
                if row_index == 0:
                    ax.set_title(f"Red {red}", pad=5)
                if column_index == 0:
                    ax.set_ylabel(f"{PILOT_PERCENT[pilot]:g}% pilots\nPayload BER")
                if row_index == len(PILOTS) - 1:
                    ax.set_xlabel("SNR (dB)", labelpad=3)

        handles = [
            Line2D(
                [0],
                [0],
                color=COLORS[receiver],
                marker=MARKERS[receiver],
                linestyle=LINESTYLES[receiver],
                linewidth=0.8,
                markersize=3,
                label=LABELS[receiver],
            )
            for receiver in RECEIVERS
        ]
        fig.legend(
            handles=handles,
            loc="upper center",
            ncol=len(RECEIVERS),
            frameon=False,
            bbox_to_anchor=(0.53, 0.999),
            columnspacing=1.6,
            handletextpad=0.5,
        )
        fig.text(
            0.53,
            0.925,
            f"Provisional full-objective campaign: {completed_cases:,}/{expected_cases:,} authenticated cases",
            ha="center",
            va="center",
            fontsize=6.8,
            color="#555555",
        )
        fig.subplots_adjust(left=0.092, right=0.994, bottom=0.09, top=0.855, hspace=0.25, wspace=0.13)
        pdf = OUT / "daria_available_n1024_h1.pdf"
        png = OUT / "daria_available_n1024_h1.png"
        fig.savefig(pdf, metadata={"CreationDate": None, "ModDate": None})
        fig.savefig(png, dpi=180)
        plt.close(fig)
    return pdf, png


def main() -> None:
    status_path = CAMPAIGN / "controller/status.json"
    status = json.loads(status_path.read_text(encoding="utf-8"))
    if status.get("completed_cases_basis") != "authenticated_at_last_checkpoint":
        raise SystemExit("controller status is not an authenticated checkpoint")
    ranges, receipts = authenticated_ranges(status)
    campaign = load_toml(CAMPAIGN / "campaign.toml")
    candidate_sha = campaign["candidate"]["sha256"]

    rows = baseline_rows()
    daria = current_daria_rows(ranges, candidate_sha)
    rows.extend(daria)
    rows.sort(key=lambda row: (PILOTS.index(row["pilot_id"]), row["red"], row["receiver"], row["snr_db"]))

    points_path = write_points(rows)
    pdf_path, png_path = render(rows, int(status["completed_cases"]), int(status["expected_cases"]))
    complete_points = {(row["pilot_id"], row["red"], row["snr_db"]) for row in daria}
    complete_panels = [
        {"pilot_id": pilot, "red": red}
        for pilot in PILOTS
        for red in REDS
        if all((pilot, red, snr) in complete_points for snr in SNRS)
    ]
    pending_panels = [
        {"pilot_id": pilot, "red": red, "available_snr_points": sum((pilot, red, snr) in complete_points for snr in SNRS)}
        for pilot in PILOTS
        for red in REDS
        if not all((pilot, red, snr) in complete_points for snr in SNRS)
    ]
    receipt = {
        "schema_version": 1,
        "generated_utc": datetime.now(timezone.utc).isoformat(),
        "provisional": True,
        "selection_result": False,
        "campaign": str(CAMPAIGN),
        "campaign_attempt_id": status["attempt_id"],
        "candidate_source_sha256": candidate_sha,
        "authenticated_completed_cases": int(status["completed_cases"]),
        "expected_cases": int(status["expected_cases"]),
        "authenticated_completed_chunks": int(status["completed_chunks"]),
        "chunk_receipts": receipts,
        "baseline_grid": str(BASELINE_GRID),
        "baseline_grid_sha256": sha256(BASELINE_GRID),
        "current_daria_complete_snr_points": len(daria),
        "complete_daria_panels": complete_panels,
        "pending_daria_panels": pending_panels,
        "points_csv": str(points_path),
        "points_csv_sha256": sha256(points_path),
        "pdf": str(pdf_path),
        "pdf_sha256": sha256(pdf_path),
        "png": str(png_path),
        "png_sha256": sha256(png_path),
        "note": "Active uncheckpointed cases are excluded; this plot cannot select an ablation winner.",
    }
    receipt_path = OUT / "daria_available_n1024_h1_receipt.json"
    receipt_path.write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(receipt, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
