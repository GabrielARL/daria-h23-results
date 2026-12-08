#!/usr/bin/env python3
"""Reduce atomic REBECCA cases into frame and complete-cell BER tables."""

from __future__ import annotations

import argparse
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
import statistics

from campaign_io import (
    EXPECTED_CASES,
    atomic_text,
    audit_campaign,
    csv_text,
    flat_toml,
    load_toml,
    sha256,
)


FRAME_FIELDS = [
    "case_id",
    "configuration",
    "pilot_id",
    "capture",
    "hydrophone",
    "snr_db",
    "frame",
    "snapshot",
    "payload_seed",
    "noise_seed",
    "payload_bits",
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
    "graph_sha256",
    "status",
    "execution_succeeded",
    "audit_passed",
    "numerical_valid",
    "usable_output",
    "payload_returned",
    "certificate_valid",
    "ber_eligible",
    "strict_accepted",
    "payload_errors",
    "decoded_bits",
    "syndrome",
    "known_bits_valid",
    "crc_valid",
    "decode_seconds",
    "allocated_bytes",
    "bp_calls",
    "minsum_calls",
    "decoder_derivative_calls",
    "decoder_attempt_id",
]


def frame_rows(audit: dict) -> list[dict]:
    rows = []
    for identifier, pilot, capture, snr, frame, path, _ in audit["complete"]:
        input_record = load_toml(path / "input.toml")
        result = load_toml(path / "result.toml")
        merged = {**input_record, **result}
        rows.append({field: merged.get(field, "") for field in FRAME_FIELDS})
    pilot_order = {"p025": 0, "p05": 1, "p15": 2}
    rows.sort(
        key=lambda row: (
            pilot_order[row["pilot_id"]],
            int(row["capture"]),
            float(row["snr_db"]),
            int(row["frame"]),
        )
    )
    return rows


def aggregate_rows(rows: list[dict]) -> list[dict]:
    groups: dict[tuple, list[dict]] = defaultdict(list)
    for row in rows:
        key = (row["configuration"], row["pilot_id"], int(row["capture"]), float(row["snr_db"]))
        groups[key].append(row)
    result = []
    pilot_order = {"p025": 0, "p05": 1, "p15": 2}
    for key in sorted(groups, key=lambda value: (pilot_order[value[1]], value[2], value[3])):
        configuration, pilot, capture, snr = key
        group = groups[key]
        eligible = [row for row in group if row["ber_eligible"] is True]
        complete_cell = len(group) == 47 and len(eligible) == 47
        errors = sum(int(row["payload_errors"]) for row in eligible)
        bits = sum(int(row["decoded_bits"]) for row in eligible)
        times = [float(row["decode_seconds"]) for row in group if float(row["decode_seconds"]) >= 0]
        allocations = [int(row["allocated_bytes"]) for row in group if int(row["allocated_bytes"]) >= 0]
        result.append(
            {
                "configuration": configuration,
                "pilot_id": pilot,
                "capture": capture,
                "hydrophone": int(group[0]["hydrophone"]),
                "snr_db": snr,
                "completed_frames": len(group),
                "eligible_frames": len(eligible),
                "expected_frames": 47,
                "complete_cell": complete_cell,
                "payload_bit_errors": errors,
                "decoded_bits": bits,
                "payload_ber": errors / bits if complete_cell and bits else "",
                "certificate_valid_frames": sum(row["certificate_valid"] is True for row in group),
                "strict_accepted_frames": sum(row["strict_accepted"] is True for row in group),
                "ineligible_frames": len(group) - len(eligible),
                "decode_seconds_mean": statistics.fmean(times) if times else "",
                "decode_seconds_median": statistics.median(times) if times else "",
                "allocated_bytes_mean": statistics.fmean(allocations) if allocations else "",
                "allocated_bytes_median": statistics.median(allocations) if allocations else "",
            }
        )
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("campaign", type=Path)
    args = parser.parse_args()
    audit = audit_campaign(args.campaign)
    if audit["frozen_errors"] or audit["corrupt"]:
        raise RuntimeError("campaign integrity failed; aggregation refused")
    rows = frame_rows(audit)
    aggregates = aggregate_rows(rows)
    root = audit["root"]
    frames_path = root / "frames.csv"
    aggregate_path = root / "aggregate.csv"
    atomic_text(frames_path, csv_text(FRAME_FIELDS, rows))
    aggregate_fields = list(aggregates[0]) if aggregates else [
        "configuration", "pilot_id", "capture", "hydrophone", "snr_db",
        "completed_frames", "eligible_frames", "expected_frames", "complete_cell",
        "payload_bit_errors", "decoded_bits", "payload_ber",
        "certificate_valid_frames", "strict_accepted_frames", "ineligible_frames", "decode_seconds_mean",
        "decode_seconds_median", "allocated_bytes_mean", "allocated_bytes_median",
    ]
    atomic_text(aggregate_path, csv_text(aggregate_fields, aggregates))
    execution_complete = len(rows) == EXPECTED_CASES
    ber_complete = execution_complete and all(row["complete_cell"] for row in aggregates) and len(aggregates) == 192
    completion = {
        "schema_version": 1,
        "status": "complete" if ber_complete else (
            "complete_with_ineligible_cases" if execution_complete else "partial"
        ),
        "finished_utc": datetime.now(timezone.utc).isoformat(),
        "expected_cases": EXPECTED_CASES,
        "completed_cases": len(rows),
        "eligible_cases": sum(row["ber_eligible"] is True for row in rows),
        "execution_complete": execution_complete,
        "ber_complete": ber_complete,
        "complete_cells": sum(row["complete_cell"] for row in aggregates),
        "expected_cells": 192,
        "frames_sha256": sha256(frames_path),
        "aggregate_sha256": sha256(aggregate_path),
        "frozen_lock_sha256": audit["campaign"]["provenance"]["frozen_lock_sha256"],
    }
    completion_path = root / "campaign_completion.toml"
    atomic_text(completion_path, flat_toml(completion))
    print(
        f"aggregated {len(rows)}/{EXPECTED_CASES} cases; "
        f"eligible={completion['eligible_cases']}; complete_cells={completion['complete_cells']}/192"
    )
    print(f"status={completion['status']}")
    return 0 if not execution_complete or ber_complete else 4


if __name__ == "__main__":
    raise SystemExit(main())

