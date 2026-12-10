#!/usr/bin/env python3
"""Create a fail-closed, nonterminal snapshot of an active N=2048 campaign."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile

import campaign_aggregate as aggregate


CANDIDATE_SHA256 = (
    "7b037d402c10d364520f4075c2da403a0def39fe20e489de4b605b738676e42c"
)
OUTPUT_ARTIFACTS = (
    "snapshot.json",
    "frames.csv",
    "cells.csv",
    "ber_vs_snr.csv",
    "diagnostics.json",
    "campaign.toml",
)


def write_bytes(path: Path, payload: bytes) -> None:
    with path.open("xb") as handle:
        handle.write(payload)
        handle.flush()
        os.fsync(handle.fileno())


def frame_row(spec: aggregate.CaseSpec, result: dict) -> dict:
    eligible = result.get("ber_eligible") is True
    errors = int(result.get("payload_errors", -1)) if eligible else -1
    decoded = int(result.get("decoded_bits", 0)) if eligible else 0
    return {
        "case_id": spec.case_id,
        "ordinal": spec.ordinal,
        "configuration": spec.configuration,
        "pilot_id": spec.pilot_id,
        "capture": spec.capture,
        "hydrophone": spec.hydrophone,
        "snr_db": f"{spec.snr_db:.1f}",
        "frame": spec.frame,
        "status": str(result.get("status", "")),
        "ber_eligible": str(eligible).lower(),
        "bit_errors": errors,
        "decoded_bits": decoded,
        "payload_ber": f"{errors / decoded:.17g}" if eligible else "",
        "strict_packet_success": str(
            result.get("strict_packet_success") is True
        ).lower(),
        "solver_seconds": result.get("solver_seconds", -1.0),
        "allocated_bytes": result.get("allocated_bytes", -1),
    }


def aggregate_rows(frame_rows: list[dict], hydrophone: int) -> tuple[list[dict], list[dict]]:
    eligible_rows = [row for row in frame_rows if row["ber_eligible"] == "true"]
    cell_rows: list[dict] = []
    snr_rows: list[dict] = []
    for configuration, pilot, _ in aggregate.CONFIGURATIONS:
        for capture in aggregate.CAPTURES:
            for snr in aggregate.SNRS:
                group = [
                    row
                    for row in eligible_rows
                    if row["pilot_id"] == pilot
                    and row["capture"] == capture
                    and float(row["snr_db"]) == snr
                ]
                errors = sum(int(row["bit_errors"]) for row in group)
                bits = sum(int(row["decoded_bits"]) for row in group)
                cell_rows.append(
                    {
                        "configuration": configuration,
                        "pilot_id": pilot,
                        "capture": capture,
                        "hydrophone": hydrophone,
                        "snr_db": f"{snr:.1f}",
                        "eligible_frames": len(group),
                        "expected_frames": 47,
                        "coverage_fraction": f"{len(group) / 47:.17g}",
                        "bit_errors": errors,
                        "decoded_bits": bits,
                        "payload_ber": f"{errors / bits:.17g}" if bits else "",
                        "cell_complete": str(len(group) == 47).lower(),
                    }
                )
        for snr in aggregate.SNRS:
            group = [
                row
                for row in eligible_rows
                if row["pilot_id"] == pilot and float(row["snr_db"]) == snr
            ]
            errors = sum(int(row["bit_errors"]) for row in group)
            bits = sum(int(row["decoded_bits"]) for row in group)
            snr_rows.append(
                {
                    "configuration": configuration,
                    "pilot_id": pilot,
                    "hydrophone": hydrophone,
                    "snr_db": f"{snr:.1f}",
                    "eligible_frames": len(group),
                    "expected_frames": 188,
                    "coverage_fraction": f"{len(group) / 188:.17g}",
                    "bit_errors": errors,
                    "decoded_bits": bits,
                    "payload_ber": f"{errors / bits:.17g}" if bits else "",
                    "snr_complete": str(len(group) == 188).lower(),
                }
            )
    return cell_rows, snr_rows


def finished_chunks(campaign: Path, attempt_id: str) -> tuple[list[str], list[dict]]:
    finished: list[str] = []
    invalid: list[dict] = []
    for index in range(aggregate.EXPECTED_CHUNKS):
        start = index * aggregate.CASES_PER_CHUNK + 1
        stop = start + aggregate.CASES_PER_CHUNK - 1
        label = f"ordinal-{start:04d}-{stop:04d}"
        path = campaign / "chunks" / f"{label}.toml"
        if not path.is_file():
            continue
        try:
            record = aggregate.load_toml(path)
            if (
                record.get("status") != "finished"
                or record.get("attempt_id") != attempt_id
                or record.get("ordinal_start") != start
                or record.get("ordinal_stop") != stop
            ):
                raise RuntimeError("chunk receipt identity differs")
            finished.append(label)
        except Exception as error:
            invalid.append({"chunk": label, "error": str(error)})
    return finished, invalid


def create_snapshot(campaign: Path, output: Path) -> dict:
    manifest_path = campaign / "campaign.toml"
    manifest = aggregate.load_toml(manifest_path)
    population = manifest.get("population", {})
    hydrophone = int(population.get("hydrophone", 0))
    attempt_id = str(manifest.get("attempt_id", ""))
    candidate_sha = manifest.get("candidate", {}).get("sha256")
    expected_attempt = (
        f"DARIA-SIMP-NORMALIZED-ERROR-RED-H{hydrophone}-"
        "N2048-ALGOPT-ACTIVESET-SINGLE-005"
    )
    if hydrophone not in (1, 2, 3):
        raise RuntimeError("campaign hydrophone differs")
    if attempt_id != expected_attempt:
        raise RuntimeError("campaign attempt identity differs")
    if candidate_sha != CANDIDATE_SHA256:
        raise RuntimeError("campaign candidate identity differs")
    if population.get("expected_cases") != aggregate.EXPECTED_CASES:
        raise RuntimeError("campaign expected case count differs")
    if population.get("configurations") != [
        item[0] for item in aggregate.CONFIGURATIONS
    ]:
        raise RuntimeError("campaign configurations differ")

    # Freeze the membership before reading any cases. Completed case directories are
    # atomically renamed into place and immutable, so later completions are omitted.
    specs = aggregate.expected_specs(hydrophone)
    included = [
        spec
        for spec in specs
        if (campaign / spec.relative_directory / "completion.toml").is_file()
    ]
    if not included:
        raise RuntimeError("campaign has no completed cases to snapshot")

    frame_rows: list[dict] = []
    invalid: list[dict] = []
    ineligible: list[str] = []
    statuses: dict[str, int] = {}
    completion_digest = hashlib.sha256()
    for spec in included:
        root = campaign / spec.relative_directory
        try:
            result = aggregate.verify_case(campaign, spec, attempt_id)
            completion_sha = aggregate.sha256(root / "completion.toml")
            completion_digest.update(spec.case_id.encode("utf-8") + b"\0")
            completion_digest.update(completion_sha.encode("ascii") + b"\n")
        except Exception as error:
            invalid.append({"case_id": spec.case_id, "error": str(error)})
            continue
        status = str(result.get("status", ""))
        statuses[status] = statuses.get(status, 0) + 1
        if result.get("ber_eligible") is not True:
            ineligible.append(spec.case_id)
        frame_rows.append(frame_row(spec, result))

    finished, invalid_chunks = finished_chunks(campaign, attempt_id)
    if invalid or invalid_chunks or len(frame_rows) != len(included):
        raise RuntimeError(
            "partial snapshot authentication failed: "
            f"invalid_cases={len(invalid)}, ineligible={len(ineligible)}, "
            f"invalid_chunks={len(invalid_chunks)}"
        )

    cell_rows, snr_rows = aggregate_rows(frame_rows, hydrophone)
    eligible_rows = [row for row in frame_rows if row["ber_eligible"] == "true"]
    errors = sum(int(row["bit_errors"]) for row in eligible_rows)
    bits = sum(int(row["decoded_bits"]) for row in eligible_rows)
    ordinals = [int(row["ordinal"]) for row in frame_rows]
    generated = datetime.now(timezone.utc).isoformat()
    snapshot = {
        "schema_version": 1,
        "status": "authenticated_partial_nonterminal",
        "terminal": False,
        "attempt_id": attempt_id,
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "ldpc_k": 3060,
        "ldpc_n": 12240,
        "configurations": [item[0] for item in aggregate.CONFIGURATIONS],
        "expected_cases": aggregate.EXPECTED_CASES,
        "atomic_cases_in_snapshot": len(frame_rows),
        "scored_payloads_in_snapshot": len(eligible_rows),
        "remaining_cases_at_snapshot": aggregate.EXPECTED_CASES - len(frame_rows),
        "case_ordinal_min": min(ordinals),
        "case_ordinal_max": max(ordinals),
        "finished_chunks_at_snapshot": len(finished),
        "expected_chunks": aggregate.EXPECTED_CHUNKS,
        "candidate_total_errors_in_snapshot": errors,
        "decoded_bits_in_snapshot": bits,
        "payload_ber_in_snapshot": errors / bits if bits else None,
        "integrity_verified_for_included_cases": True,
        "invalid_cases": 0,
        "ineligible_cases": len(ineligible),
        "performance_gate_evaluated": False,
        "comparison_scope": "standalone_n2048_no_matched_baseline",
        "scientific_scope": (
            "nonterminal progress snapshot; BER values cover only completed cases"
        ),
        "status_counts": statuses,
        "campaign_manifest_sha256": aggregate.sha256(manifest_path),
        "case_completion_digest_sha256": completion_digest.hexdigest(),
        "candidate_sha256": candidate_sha,
        "generated_utc": generated,
    }
    diagnostics = {
        "schema_version": 1,
        "included_case_ids": [spec.case_id for spec in included],
        "finished_chunks": finished,
        "invalid": invalid,
        "ineligible": ineligible,
        "invalid_chunks": invalid_chunks,
        "note": "Cases completed after membership freeze are intentionally absent.",
    }

    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise RuntimeError(f"partial snapshot output already exists: {output}")
    temporary = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        write_bytes(
            temporary / "snapshot.json",
            (json.dumps(snapshot, indent=2, sort_keys=True) + "\n").encode(),
        )
        write_bytes(
            temporary / "frames.csv",
            aggregate.csv_bytes(frame_rows, list(frame_rows[0])),
        )
        write_bytes(
            temporary / "cells.csv",
            aggregate.csv_bytes(cell_rows, list(cell_rows[0])),
        )
        write_bytes(
            temporary / "ber_vs_snr.csv",
            aggregate.csv_bytes(snr_rows, list(snr_rows[0])),
        )
        write_bytes(
            temporary / "diagnostics.json",
            (json.dumps(diagnostics, indent=2, sort_keys=True) + "\n").encode(),
        )
        write_bytes(temporary / "campaign.toml", manifest_path.read_bytes())
        completion = {
            "schema_version": 1,
            "status": "authenticated_partial_nonterminal",
            "attempt_id": attempt_id,
            "hydrophone": hydrophone,
            "atomic_cases_in_snapshot": len(frame_rows),
            "artifact_sha256": {
                name: aggregate.sha256(temporary / name)
                for name in OUTPUT_ARTIFACTS
            },
            "finished_utc": generated,
        }
        write_bytes(
            temporary / "completion.json",
            (json.dumps(completion, indent=2, sort_keys=True) + "\n").encode(),
        )
        os.replace(temporary, output)
    except BaseException:
        shutil.rmtree(temporary, ignore_errors=True)
        raise
    return snapshot


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaign", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    snapshot = create_snapshot(args.campaign.resolve(strict=True), args.out.resolve())
    print(json.dumps(snapshot, sort_keys=True), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
