"""Measured one-configuration metrics with an explicit occupied-bandwidth denominator."""
from __future__ import annotations

import csv
import json
import math
from pathlib import Path

from compare import pool_rows
from validate import RECEIVERS, digest, require, rows


def bandwidth_hz(manifest: dict) -> float:
    # JunaCore/src/juna/common.jl: _occupied_bandwidth_hz = bw * 24_000.
    # The reference manuscript Figure 6 uses 9.6 kHz; bw=0.4 gives the same width.
    width = manifest["configuration"]["modem"]["bw"]
    require(type(width) in (float, int) and math.isfinite(width) and width > 0,
            "modem.bw must be positive and finite")
    return width * 24000.0


def summarize_group(records: list[dict], bandwidth: float) -> dict:
    result = pool_rows(records)
    return dict(**result, occupied_bandwidth_hz=bandwidth,
                configured_rate_bps_per_hz=result["configured_rate_bps"] / bandwidth,
                payload_goodput_bps_per_hz=result["payload_goodput_bps"] / bandwidth)


def write_report(root: Path, checked: dict) -> tuple[list[dict], list[dict], dict]:
    """Called only after plot.py has independently validated the complete campaign."""
    require(checked["scope"] == "full", "report requires a full campaign")
    manifest = json.loads((root / "manifest.json").read_text())
    bandwidth = bandwidth_hz(manifest)
    matrix = manifest["matrix"]
    records = rows(root / "frames.csv")
    identities = dict(configuration_sha256=manifest["configuration_sha256"],
                      manifest_sha256=digest(root / "manifest.json"))
    pooled, per_path = [], []
    for snr in matrix["snr_db"]:
        for receiver in RECEIVERS:
            selected = [r for r in records if float(r["snr_db"]) == snr and r["receiver"] == receiver]
            pooled.append(dict(**identities, snr_db=snr, receiver=receiver,
                               **summarize_group(selected, bandwidth)))
            for capture in matrix["captures"]:
                for hydrophone in matrix["hydrophones"]:
                    group = [r for r in selected if int(r["capture"]) == capture and int(r["hydrophone"]) == hydrophone]
                    per_path.append(dict(**identities, capture=capture, hydrophone=hydrophone,
                                         snr_db=snr, receiver=receiver, **summarize_group(group, bandwidth)))
    for name, values in (("pooled_summary.csv", pooled), ("per_path_summary.csv", per_path)):
        with (root / name).open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=list(values[0]))
            writer.writeheader()
            writer.writerows(values)
    evidence = dict(**identities, validation=checked, matrix=matrix,
        occupied_bandwidth_hz=bandwidth, bandwidth_convention="modem.bw * 24000 Hz reference RF width",
        metric="exactly delivered payload bits / all scheduled transmit seconds / occupied bandwidth in Hz",
        reference="paper/juna_joint_ieee.pdf, Figure 6 and Section VIII.A use 9600 Hz",
        interpretation="One configuration pooled over twelve paths; not the reference average of 39 configurations. "
                       "Measured SNR points only. No inference about acquisition or pilot mismatch is established.",
        pooled_rows=len(pooled), per_path_rows=len(per_path),
        source_sha256=digest(Path(__file__)),
        files={name: digest(root/name) for name in ("pooled_summary.csv", "per_path_summary.csv")})
    (root / "metric_report.json").write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")
    return per_path, pooled, evidence
