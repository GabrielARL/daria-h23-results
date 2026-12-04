#!/usr/bin/env python3
"""Create an authenticated, explicitly non-terminal campaign snapshot."""

from __future__ import annotations

import argparse
import csv
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile


PAYLOAD_BITS = 2284
EXPECTED_CASES = 9_024
EXPECTED_FRAMES_PER_CELL = 47


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def write_json(path: Path, value: object) -> None:
    path.write_text(
        json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )


def write_csv(path: Path, rows: list[dict[str, object]]) -> None:
    if not rows:
        raise RuntimeError(f"refusing to write empty partial table: {path.name}")
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def load_aggregator(campaign: Path):
    path = campaign / "source-snapshot" / "campaign_aggregate.py"
    spec = importlib.util.spec_from_file_location("daria_partial_aggregate", path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to load pinned aggregator: {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def selected_specs(aggregate, campaign: Path, hydrophone: int):
    return tuple(
        item
        for item in aggregate.expected_specs(hydrophone)
        if (campaign / item.relative_directory / "completion.toml").is_file()
    )


def neutral_cell_rows(frames: list[dict[str, object]]) -> list[dict[str, object]]:
    groups: dict[tuple[str, int, int], list[dict[str, object]]] = {}
    for frame in frames:
        key = (str(frame["pilot"]), int(frame["capture"]), int(frame["snr_db"]))
        groups.setdefault(key, []).append(frame)

    rows: list[dict[str, object]] = []
    for (pilot, capture, snr), group in sorted(groups.items()):
        scored = [item for item in group if item["payload_scored"] is True]
        candidate_errors = sum(int(item["payload_errors"]) for item in scored)
        old_errors = sum(int(item["old_payload_errors"]) for item in scored)
        candidate_bits = len(scored) * PAYLOAD_BITS
        old_bits = len(scored) * PAYLOAD_BITS
        rows.append(
            {
                "pilot": pilot,
                "capture": capture,
                "snr_db": snr,
                "expected_frames_in_final_cell": EXPECTED_FRAMES_PER_CELL,
                "atomic_frames_in_snapshot": len(group),
                "coverage_fraction": len(group) / EXPECTED_FRAMES_PER_CELL,
                "candidate_frames_scored": len(scored),
                "candidate_total_bits": candidate_bits,
                "candidate_errors": candidate_errors,
                "candidate_ber": candidate_errors / candidate_bits if candidate_bits else "",
                "matched_old_frames": len(scored),
                "matched_old_total_bits": old_bits,
                "matched_old_errors": old_errors,
                "matched_old_ber": old_errors / old_bits if old_bits else "",
                "candidate_ineligible": sum(
                    item["ber_eligible"] is not True for item in group
                ),
            }
        )
    return rows


def snr_rows(cells: list[dict[str, object]]) -> list[dict[str, object]]:
    groups: dict[int, list[dict[str, object]]] = {}
    for cell in cells:
        groups.setdefault(int(cell["snr_db"]), []).append(cell)
    rows: list[dict[str, object]] = []
    for snr, group in sorted(groups.items()):
        candidate_bits = sum(int(item["candidate_total_bits"]) for item in group)
        candidate_errors = sum(int(item["candidate_errors"]) for item in group)
        old_bits = sum(int(item["matched_old_total_bits"]) for item in group)
        old_errors = sum(int(item["matched_old_errors"]) for item in group)
        rows.append(
            {
                "snr_db": snr,
                "represented_cells": len(group),
                "atomic_frames_in_snapshot": sum(
                    int(item["atomic_frames_in_snapshot"]) for item in group
                ),
                "candidate_frames_scored": sum(
                    int(item["candidate_frames_scored"]) for item in group
                ),
                "candidate_total_bits": candidate_bits,
                "candidate_errors": candidate_errors,
                "candidate_ber": candidate_errors / candidate_bits if candidate_bits else "",
                "matched_old_frames": sum(
                    int(item["matched_old_frames"]) for item in group
                ),
                "matched_old_total_bits": old_bits,
                "matched_old_errors": old_errors,
                "matched_old_ber": old_errors / old_bits if old_bits else "",
                "candidate_ineligible": sum(
                    int(item["candidate_ineligible"]) for item in group
                ),
            }
        )
    return rows


def create_snapshot(campaign: Path, destination: Path) -> dict[str, object]:
    campaign = campaign.resolve(strict=True)
    aggregate = load_aggregator(campaign)
    manifest = aggregate.load_toml(campaign / "campaign.toml")
    hydrophone = int(manifest["population"]["hydrophone"])
    specs = selected_specs(aggregate, campaign, hydrophone)
    if not specs:
        raise RuntimeError("no atomic cases are available for a partial snapshot")

    sources = aggregate.old_sources_from_manifest(manifest, hydrophone)
    old = aggregate.load_old_reference(
        sources=sources, specs=specs, enforce_registered_totals=False
    )
    report = aggregate.aggregate_campaign(
        campaign, old, specs=specs, verify_hashes=True
    )
    if report["missing"] or report["invalid"] or report["identity_failures"]:
        raise RuntimeError(
            "selected partial population did not pass atomic identity authentication"
        )

    frames = report["frames"]
    cells = neutral_cell_rows(frames)
    by_snr = snr_rows(cells)
    scored = [item for item in frames if item["payload_scored"] is True]
    candidate_errors = sum(int(item["payload_errors"]) for item in scored)
    old_errors = sum(int(item["old_payload_errors"]) for item in scored)
    bits = len(scored) * PAYLOAD_BITS
    generated = utc_now()
    pinned_summary = report["summary"]
    summary = {
        "schema_version": 1,
        "status": "authenticated_partial_nonterminal",
        "terminal": False,
        "snapshot_kind": "all_atomic_cases_observed_at_snapshot_start",
        "generated_utc": generated,
        "hydrophone": hydrophone,
        "attempt_id": manifest["attempt_id"],
        "candidate_sha256": manifest["candidate"]["sha256"],
        "campaign_manifest_sha256": pinned_summary["campaign_manifest_sha256"],
        "case_completion_digest_sha256": pinned_summary[
            "case_completion_digest_sha256"
        ],
        "verified_provenance": pinned_summary["verified_provenance"],
        "campaign_expected_cases": EXPECTED_CASES,
        "atomic_cases_in_snapshot": len(specs),
        "campaign_coverage_fraction": len(specs) / EXPECTED_CASES,
        "remaining_cases_at_snapshot": EXPECTED_CASES - len(specs),
        "scored_payloads": len(scored),
        "unscored_atomic_cases": len(report["unscored"]),
        "ineligible_cases": len(report["ineligible"]),
        "candidate_total_bits": bits,
        "candidate_total_errors": candidate_errors,
        "candidate_ber_over_scored_snapshot": (
            candidate_errors / bits if bits else None
        ),
        "matched_old_total_bits": bits,
        "matched_old_total_errors": old_errors,
        "matched_old_ber_over_same_frames": old_errors / bits if bits else None,
        "status_counts": pinned_summary["status_counts"],
        "performance_gate_evaluated": False,
        "claim_boundary": (
            "NON-TERMINAL PARTIAL SNAPSHOT. BER values cover only the atomically "
            "completed frames present at snapshot start and are not final campaign "
            "results. No performance gate or completion claim is evaluated."
        ),
    }
    diagnostics = {
        "missing_within_selected_population": report["missing"],
        "invalid_within_selected_population": report["invalid"],
        "identity_failures_within_selected_population": report[
            "identity_failures"
        ],
        "unscored_atomic_cases": report["unscored"],
        "ineligible_cases": report["ineligible"],
    }

    destination = destination.absolute()
    if destination.exists():
        raise FileExistsError(f"refusing to replace snapshot: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(
        tempfile.mkdtemp(prefix=destination.name + ".staging-", dir=destination.parent)
    )
    try:
        write_json(staging / "summary.json", summary)
        write_csv(staging / "frames.csv", frames)
        write_csv(staging / "cells.csv", cells)
        write_csv(staging / "ber_vs_snr_by_cell.csv", cells)
        write_csv(staging / "ber_vs_snr.csv", by_snr)
        write_json(staging / "diagnostics.json", diagnostics)
        shutil.copy2(campaign / "campaign.toml", staging / "campaign.toml")
        artifact_names = (
            "summary.json",
            "frames.csv",
            "cells.csv",
            "ber_vs_snr_by_cell.csv",
            "ber_vs_snr.csv",
            "diagnostics.json",
            "campaign.toml",
        )
        artifacts = {name: sha256_file(staging / name) for name in artifact_names}
        snapshot = {
            "schema_version": 1,
            "status": "authenticated_partial_nonterminal",
            "terminal": False,
            "generated_utc": generated,
            "hydrophone": hydrophone,
            "attempt_id": manifest["attempt_id"],
            "candidate_sha256": manifest["candidate"]["sha256"],
            "atomic_cases_in_snapshot": len(specs),
            "campaign_expected_cases": EXPECTED_CASES,
            "case_completion_digest_sha256": summary[
                "case_completion_digest_sha256"
            ],
            "artifact_sha256": artifacts,
        }
        write_json(staging / "snapshot.json", snapshot)
        os.replace(staging, destination)
        return snapshot
    except BaseException:
        raise


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaign", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    snapshot = create_snapshot(args.campaign, args.out)
    print(json.dumps({"path": str(args.out), **snapshot}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
