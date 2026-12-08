#!/usr/bin/env python3.11
"""Pair-score the dedicated 9,024-case H1 run against both DARIA references."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import tempfile
import tomllib
from typing import Any


ATTEMPT_ID = "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001"
CONFIG = {
    "beta": 0.0,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.0,
    "lambda": 4.0,
    "noise_subtraction": 0.0,
    "rho": 3.0,
    "temporal_weight": 0.0,
}
BASELINE_SOURCE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
)
BASELINE_CONFIG = {
    "beta": 0.8,
    "delta": 0.926,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.2,
    "lambda": 4.0,
    "noise_subtraction": 1.0,
    "rho": 3.0,
    "temporal_weight": 1.0,
}
IDENTITY_FIELDS = (
    "case_id", "ordinal", "configuration", "pilot_id", "capture",
    "hydrophone", "snr_db", "frame", "snapshot", "payload_seed",
    "noise_seed", "payload_bits", "capture_sha256", "payload_sha256",
    "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "corrected_sha256", "graph_sha256",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def load_toml(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def parse_bool(value: str) -> bool:
    lowered = value.lower()
    if lowered == "true":
        return True
    if lowered == "false":
        return False
    raise ValueError(f"invalid Boolean {value!r}")


def final_artifacts(campaign: Path) -> tuple[dict[str, Any], list[dict[str, str]], str]:
    root = campaign / "aggregation" / "final"
    completion_path = root / "completion.json"
    completion = load_json(completion_path)
    if completion.get("status") not in ("complete_passed", "complete_failed"):
        raise ValueError(f"nonterminal aggregation: {campaign}")
    for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json"):
        if completion.get("artifact_sha256", {}).get(name) != sha256(root / name):
            raise ValueError(f"aggregation hash differs: {campaign}: {name}")
    summary = load_json(root / "summary.json")
    with (root / "frames.csv").open(newline="", encoding="utf-8") as handle:
        frames = list(csv.DictReader(handle))
    return summary, frames, sha256(completion_path)


def within(candidate: int, reference: int) -> bool:
    return candidate == 0 if reference == 0 else 100 * candidate <= 105 * reference


def input_path(campaign: Path, row: dict[str, str]) -> Path:
    return (
        campaign / "cases" / row["pilot"] /
        f"red{int(row['capture'])}" / "h1" /
        f"s{int(float(row['snr_db'])):02d}" /
        f"f{int(row['frame']):02d}" / "input.toml"
    )


def summary_integrity(
    summary: dict[str, Any], total: int, old_total: int,
    strict: int, old_strict: int,
) -> bool:
    return (
        summary.get("expected_cases") == 9024 and
        summary.get("atomic_cases") == 9024 and
        summary.get("scored_payloads") == 9024 and
        summary.get("missing_cases") == 0 and
        summary.get("invalid_cases") == 0 and
        summary.get("identity_failures") == 0 and
        summary.get("ineligible_cases") == 0 and
        summary.get("candidate_total_errors") == total and
        summary.get("old_total_errors") == old_total and
        summary.get("candidate_strict_successes") == strict and
        summary.get("old_strict_successes") == old_strict
    )


def write_json_atomic(path: Path, value: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=path.name + ".staging-", dir=path.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(value, handle, indent=2, sort_keys=True)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        if path.exists():
            raise SystemExit(f"refusing to replace {path}")
        os.replace(temporary, path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if temporary.exists():
            temporary.unlink()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--candidate-campaign", required=True, type=Path)
    parser.add_argument("--baseline-campaign", required=True, type=Path)
    parser.add_argument("--candidate-sha256", required=True)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    if args.out.exists():
        raise SystemExit(f"refusing to replace {args.out}")
    candidate_root = args.candidate_campaign.resolve(strict=True)
    baseline_root = args.baseline_campaign.resolve(strict=True)
    candidate_manifest = load_toml(candidate_root / "campaign.toml")
    baseline_manifest = load_toml(baseline_root / "campaign.toml")

    if candidate_manifest.get("attempt_id") != ATTEMPT_ID:
        raise ValueError("candidate campaign attempt ID differs")
    if candidate_manifest.get("candidate", {}).get("sha256") != args.candidate_sha256:
        raise ValueError("candidate campaign source identity differs")
    if candidate_manifest.get("candidate", {}).get("config") != CONFIG:
        raise ValueError("candidate campaign configuration differs")
    if sha256(Path(candidate_manifest["candidate"]["path"])) != args.candidate_sha256:
        raise ValueError("candidate source artifact differs")
    if baseline_manifest.get("candidate", {}).get("sha256") != BASELINE_SOURCE_SHA256:
        raise ValueError("baseline campaign source identity differs")
    if baseline_manifest.get("candidate", {}).get("config") != BASELINE_CONFIG:
        raise ValueError("baseline campaign configuration differs")
    if sha256(Path(baseline_manifest["candidate"]["path"])) != BASELINE_SOURCE_SHA256:
        raise ValueError("baseline source artifact differs")

    candidate_summary, candidate_rows, candidate_completion_sha = final_artifacts(
        candidate_root
    )
    baseline_summary, baseline_rows, baseline_completion_sha = final_artifacts(
        baseline_root
    )
    if len(candidate_rows) != 9024 or len(baseline_rows) != 9024:
        raise ValueError("paired full campaigns do not both contain 9,024 frames")
    baseline_by_id = {row["case_id"]: row for row in baseline_rows}
    if len(baseline_by_id) != 9024:
        raise ValueError("baseline case IDs are not unique")
    candidate_ids = [row["case_id"] for row in candidate_rows]
    if len(set(candidate_ids)) != 9024 or set(candidate_ids) != set(baseline_by_id):
        raise ValueError("candidate and baseline case populations differ")

    cells: dict[tuple[str, int, int], dict[str, int]] = {}
    candidate_strict = baseline_strict = old_strict = 0
    candidate_zero_syndrome = baseline_zero_syndrome = 0
    paired = 0
    for candidate in candidate_rows:
        case_id = candidate["case_id"]
        baseline = baseline_by_id[case_id]
        for field in ("ordinal", "pilot", "capture", "snr_db", "frame"):
            if candidate[field] != baseline[field]:
                raise ValueError(f"paired identity differs at {case_id}: {field}")
        for label, row in (("candidate", candidate), ("baseline", baseline)):
            for field in ("identity_match", "payload_scored", "ber_eligible"):
                if not parse_bool(row[field]):
                    raise ValueError(f"{label} {field} failed: {case_id}")
        if candidate["old_payload_errors"] != baseline["old_payload_errors"]:
            raise ValueError(f"old DARIA payload pairing differs: {case_id}")
        if candidate["old_strict_packet_success"] != baseline["old_strict_packet_success"]:
            raise ValueError(f"old DARIA success pairing differs: {case_id}")

        candidate_input = load_toml(input_path(candidate_root, candidate))
        baseline_input = load_toml(input_path(baseline_root, baseline))
        if candidate_input.get("candidate_config") != CONFIG:
            raise ValueError(f"candidate input configuration differs: {case_id}")
        if baseline_input.get("candidate_config") != BASELINE_CONFIG:
            raise ValueError(f"baseline input configuration differs: {case_id}")
        for field in IDENTITY_FIELDS:
            if candidate_input.get(field) != baseline_input.get(field):
                raise ValueError(f"raw paired identity differs: {case_id}: {field}")

        key = (candidate["pilot"], int(candidate["capture"]), int(float(candidate["snr_db"])))
        cell = cells.setdefault(key, {"candidate": 0, "baseline": 0, "old": 0})
        cell["candidate"] += int(candidate["payload_errors"])
        cell["baseline"] += int(baseline["payload_errors"])
        cell["old"] += int(candidate["old_payload_errors"])
        candidate_strict += int(parse_bool(candidate["strict_packet_success"]))
        baseline_strict += int(parse_bool(baseline["strict_packet_success"]))
        old_strict += int(parse_bool(candidate["old_strict_packet_success"]))
        candidate_zero_syndrome += int(int(candidate["syndrome"]) == 0)
        baseline_zero_syndrome += int(int(baseline["syndrome"]) == 0)
        paired += 1

    if len(cells) != 192:
        raise ValueError(f"expected 192 paired cells, got {len(cells)}")
    cell_failures = []
    for key in sorted(cells):
        value = cells[key]
        baseline_pass = within(value["candidate"], value["baseline"])
        old_pass = within(value["candidate"], value["old"])
        if not baseline_pass or not old_pass:
            cell_failures.append({
                "pilot": key[0], "capture": key[1], "snr_db": key[2],
                **value, "baseline_gate": baseline_pass, "old_gate": old_pass,
            })

    candidate_total = sum(value["candidate"] for value in cells.values())
    baseline_total = sum(value["baseline"] for value in cells.values())
    old_total = sum(value["old"] for value in cells.values())
    aggregate_baseline_gate = within(candidate_total, baseline_total)
    aggregate_old_gate = within(candidate_total, old_total)
    aggregate_gate = aggregate_baseline_gate and aggregate_old_gate
    candidate_integrity = summary_integrity(
        candidate_summary, candidate_total, old_total,
        candidate_strict, old_strict,
    )
    baseline_integrity = summary_integrity(
        baseline_summary, baseline_total, old_total,
        baseline_strict, old_strict,
    )
    passed = paired == 9024 and aggregate_gate and candidate_integrity and baseline_integrity
    report = {
        "schema_version": 1,
        "passed": passed,
        "paired_cases": paired,
        "paired_cells": len(cells),
        "candidate_campaign": str(candidate_root),
        "baseline_campaign": str(baseline_root),
        "attempt_id": ATTEMPT_ID,
        "candidate_source_sha256": args.candidate_sha256,
        "candidate_config": CONFIG,
        "effective_delta": "Inf (candidate default)",
        "candidate_completion_sha256": candidate_completion_sha,
        "baseline_completion_sha256": baseline_completion_sha,
        "candidate_total_errors": candidate_total,
        "baseline_total_errors": baseline_total,
        "old_daria_total_errors": old_total,
        "candidate_strict_successes": candidate_strict,
        "baseline_strict_successes": baseline_strict,
        "old_daria_strict_successes": old_strict,
        "candidate_zero_syndrome": candidate_zero_syndrome,
        "baseline_zero_syndrome": baseline_zero_syndrome,
        "selection_gate": {
            "criterion": (
                "aggregate total payload errors within five percent of both "
                "current full-objective DARIA and historical old DARIA"
            ),
            "baseline_passed": aggregate_baseline_gate,
            "old_daria_passed": aggregate_old_gate,
            "passed": aggregate_gate,
        },
        "diagnostics": {
            "all_cells_within_five_percent": not cell_failures,
            "cell_failures": cell_failures,
            "packet_success_count_not_lower_than_both": (
                candidate_strict >= baseline_strict and candidate_strict >= old_strict
            ),
            "zero_syndrome_count_not_lower_than_baseline": (
                candidate_zero_syndrome >= baseline_zero_syndrome
            ),
        },
        "integrity": {
            "candidate_aggregation_integrity": candidate_integrity,
            "baseline_aggregation_integrity": baseline_integrity,
        },
    }
    write_json_atomic(args.out, report)
    print(json.dumps(report, sort_keys=True))
    return 0 if passed else 2


if __name__ == "__main__":
    raise SystemExit(main())
