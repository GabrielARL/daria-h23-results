#!/usr/bin/env python3
"""Authenticate and aggregate the standalone rate-1/4 N=2048 campaign."""

from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import tomllib


CONFIGURATIONS = (
    ("n2048-p025", "p025", 2744),
    ("n2048-p05", "p05", 2432),
    ("n2048-p15", "p15", 1208),
)
CAPTURES = range(1, 5)
SNRS = tuple(float(value) for value in range(0, 31, 2))
FRAMES = range(1, 48)
EXPECTED_CASES = 9024
EXPECTED_CELLS = 192
CASES_PER_CHUNK = 188
EXPECTED_CHUNKS = 48
ARTIFACTS = {
    "input.toml",
    "lfm_trace.bin",
    "trace.bin",
    "payload.bin",
    "decoder-bits.bin",
    "posterior.bin",
    "terminal-channel.bin",
    "result.toml",
}
OUTPUT_ARTIFACTS = (
    "summary.json",
    "frames.csv",
    "cells.csv",
    "ber_vs_snr.csv",
    "diagnostics.json",
)


@dataclass(frozen=True)
class CaseSpec:
    ordinal: int
    case_id: str
    configuration: str
    pilot_id: str
    payload_bits: int
    capture: int
    hydrophone: int
    snr_db: float
    frame: int

    @property
    def relative_directory(self) -> Path:
        return Path(
            "cases",
            self.pilot_id,
            f"red{self.capture}",
            f"h{self.hydrophone}",
            f"s{int(self.snr_db):02d}",
            f"f{self.frame:02d}",
        )


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def expected_specs(hydrophone: int) -> list[CaseSpec]:
    result: list[CaseSpec] = []
    ordinal = 0
    for configuration, pilot, payload_bits in CONFIGURATIONS:
        for capture in CAPTURES:
            for snr in SNRS:
                for frame in FRAMES:
                    ordinal += 1
                    result.append(
                        CaseSpec(
                            ordinal=ordinal,
                            case_id=(
                                f"{pilot}-snr{int(snr):02d}-red{capture}-"
                                f"h{hydrophone}-f{frame:02d}"
                            ),
                            configuration=configuration,
                            pilot_id=pilot,
                            payload_bits=payload_bits,
                            capture=capture,
                            hydrophone=hydrophone,
                            snr_db=snr,
                            frame=frame,
                        )
                    )
    if len(result) != EXPECTED_CASES:
        raise RuntimeError("internal case population differs")
    return result


def verify_case(campaign: Path, spec: CaseSpec, attempt_id: str) -> dict:
    root = campaign / spec.relative_directory
    completion = load_toml(root / "completion.toml")
    if completion.get("atomic_complete") is not True:
        raise RuntimeError("atomic_complete is false")
    if completion.get("case_id") != spec.case_id:
        raise RuntimeError("completion case identity differs")
    hashes = completion.get("artifact_sha256")
    if not isinstance(hashes, dict) or set(hashes) != ARTIFACTS:
        raise RuntimeError("completion artifact set differs")
    for name, expected in hashes.items():
        artifact = root / name
        if not artifact.is_file() or sha256(artifact) != expected:
            raise RuntimeError(f"artifact hash differs: {name}")
    input_record = load_toml(root / "input.toml")
    result = load_toml(root / "result.toml")
    expected_input = {
        "case_id": spec.case_id,
        "configuration": spec.configuration,
        "pilot_id": spec.pilot_id,
        "capture": spec.capture,
        "hydrophone": spec.hydrophone,
        "snr_db": spec.snr_db,
        "frame": spec.frame,
        "payload_bits": spec.payload_bits,
        "ordinal": spec.ordinal,
        "campaign_attempt_id": attempt_id,
        "reference_match": True,
    }
    for name, expected in expected_input.items():
        if input_record.get(name) != expected:
            raise RuntimeError(f"input {name} differs")
    if result.get("case_id") != spec.case_id:
        raise RuntimeError("result case identity differs")
    if result.get("campaign_attempt_id") != attempt_id:
        raise RuntimeError("result attempt identity differs")
    if result.get("ordinal") != spec.ordinal:
        raise RuntimeError("result ordinal differs")
    eligible = result.get("ber_eligible") is True
    if eligible:
        if result.get("status") != "decoded_usable":
            raise RuntimeError("eligible result status differs")
        if result.get("decoded_bits") != spec.payload_bits:
            raise RuntimeError("eligible decoded bit count differs")
        errors = result.get("payload_errors")
        if not isinstance(errors, int) or not 0 <= errors <= spec.payload_bits:
            raise RuntimeError("eligible payload error count differs")
    return result


def csv_bytes(rows: list[dict], fieldnames: list[str]) -> bytes:
    from io import StringIO

    stream = StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=fieldnames, lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return stream.getvalue().encode("utf-8")


def write_bytes(path: Path, data: bytes) -> None:
    with path.open("xb") as handle:
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())


def aggregate(campaign: Path, output: Path) -> int:
    manifest = load_toml(campaign / "campaign.toml")
    population = manifest.get("population", {})
    hydrophone = int(population.get("hydrophone", 0))
    if hydrophone not in (1, 2, 3):
        raise RuntimeError("campaign hydrophone differs")
    if population.get("configurations") != [item[0] for item in CONFIGURATIONS]:
        raise RuntimeError("campaign configurations differ")
    attempt_id = str(manifest.get("attempt_id", ""))
    specs = expected_specs(hydrophone)
    frame_rows: list[dict] = []
    missing: list[str] = []
    invalid: list[dict] = []
    ineligible: list[str] = []
    statuses: dict[str, int] = {}
    completion_digest = hashlib.sha256()
    for spec in specs:
        root = campaign / spec.relative_directory
        if not (root / "completion.toml").is_file():
            missing.append(spec.case_id)
            continue
        try:
            result = verify_case(campaign, spec, attempt_id)
            completion_sha = sha256(root / "completion.toml")
            completion_digest.update(spec.case_id.encode("utf-8") + b"\0")
            completion_digest.update(completion_sha.encode("ascii") + b"\n")
        except Exception as error:
            invalid.append({"case_id": spec.case_id, "error": str(error)})
            continue
        status = str(result.get("status", ""))
        statuses[status] = statuses.get(status, 0) + 1
        eligible = result.get("ber_eligible") is True
        if not eligible:
            ineligible.append(spec.case_id)
        errors = int(result.get("payload_errors", -1)) if eligible else -1
        decoded = int(result.get("decoded_bits", 0)) if eligible else 0
        frame_rows.append(
            {
                "case_id": spec.case_id,
                "ordinal": spec.ordinal,
                "configuration": spec.configuration,
                "pilot_id": spec.pilot_id,
                "capture": spec.capture,
                "hydrophone": spec.hydrophone,
                "snr_db": f"{spec.snr_db:.1f}",
                "frame": spec.frame,
                "status": status,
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
        )

    cell_rows: list[dict] = []
    snr_rows: list[dict] = []
    eligible_rows = [row for row in frame_rows if row["ber_eligible"] == "true"]
    for configuration, pilot, _ in CONFIGURATIONS:
        for capture in CAPTURES:
            for snr in SNRS:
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
                        "bit_errors": errors,
                        "decoded_bits": bits,
                        "payload_ber": f"{errors / bits:.17g}" if bits else "",
                    }
                )
        for snr in SNRS:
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
                    "bit_errors": errors,
                    "decoded_bits": bits,
                    "payload_ber": f"{errors / bits:.17g}" if bits else "",
                }
            )

    missing_chunks = []
    invalid_chunks = []
    for index in range(EXPECTED_CHUNKS):
        start = index * CASES_PER_CHUNK + 1
        stop = start + CASES_PER_CHUNK - 1
        label = f"ordinal-{start:04d}-{stop:04d}"
        path = campaign / "chunks" / f"{label}.toml"
        if not path.is_file():
            missing_chunks.append(label)
            continue
        try:
            record = load_toml(path)
            if (
                record.get("status") != "finished"
                or record.get("attempt_id") != attempt_id
                or record.get("ordinal_start") != start
                or record.get("ordinal_stop") != stop
            ):
                raise RuntimeError("chunk receipt identity differs")
        except Exception as error:
            invalid_chunks.append({"chunk": label, "error": str(error)})

    atomic_cases = len(frame_rows)
    scored = len(eligible_rows)
    integrity = (
        atomic_cases == EXPECTED_CASES
        and scored == EXPECTED_CASES
        and not missing
        and not invalid
        and not ineligible
        and not missing_chunks
        and not invalid_chunks
    )
    total_errors = sum(int(row["bit_errors"]) for row in eligible_rows)
    total_bits = sum(int(row["decoded_bits"]) for row in eligible_rows)
    strict_successes = sum(
        row["strict_packet_success"] == "true" for row in eligible_rows
    )
    generated = datetime.now(timezone.utc).isoformat()
    summary = {
        "schema_version": 1,
        "status": "complete_integrity_passed" if integrity else "integrity_failed",
        "attempt_id": attempt_id,
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "ldpc_k": 3060,
        "ldpc_n": 12240,
        "configurations": [item[0] for item in CONFIGURATIONS],
        "expected_cases": EXPECTED_CASES,
        "atomic_cases": atomic_cases,
        "scored_payloads": scored,
        "missing_cases": len(missing),
        "invalid_cases": len(invalid),
        "ineligible_cases": len(ineligible),
        "candidate_total_errors": total_errors,
        "decoded_bits": total_bits,
        "payload_ber": total_errors / total_bits if total_bits else None,
        "candidate_strict_successes": strict_successes,
        "integrity_complete": integrity,
        "performance_gate_evaluated": False,
        "comparison_scope": "standalone_n2048_no_matched_baseline",
        "status_counts": statuses,
        "campaign_manifest_sha256": sha256(campaign / "campaign.toml"),
        "case_completion_digest_sha256": completion_digest.hexdigest(),
        "candidate_sha256": manifest.get("candidate", {}).get("sha256"),
        "generated_utc": generated,
    }
    diagnostics = {
        "schema_version": 1,
        "missing": missing,
        "invalid": invalid,
        "ineligible": ineligible,
        "missing_chunks": missing_chunks,
        "invalid_chunks": invalid_chunks,
    }

    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise RuntimeError(f"aggregate output already exists: {output}")
    temporary = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        write_bytes(
            temporary / "summary.json",
            (json.dumps(summary, indent=2, sort_keys=True) + "\n").encode(),
        )
        write_bytes(
            temporary / "frames.csv",
            csv_bytes(frame_rows, list(frame_rows[0]) if frame_rows else ["case_id"]),
        )
        write_bytes(
            temporary / "cells.csv",
            csv_bytes(cell_rows, list(cell_rows[0])),
        )
        write_bytes(
            temporary / "ber_vs_snr.csv",
            csv_bytes(snr_rows, list(snr_rows[0])),
        )
        write_bytes(
            temporary / "diagnostics.json",
            (json.dumps(diagnostics, indent=2, sort_keys=True) + "\n").encode(),
        )
        completion = {
            "schema_version": 1,
            "status": summary["status"],
            "attempt_id": attempt_id,
            "hydrophone": hydrophone,
            "artifact_sha256": {
                name: sha256(temporary / name) for name in OUTPUT_ARTIFACTS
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
    print(json.dumps(summary, sort_keys=True), flush=True)
    return 0 if integrity else 3


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaign", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    return aggregate(args.campaign.resolve(strict=True), args.out.resolve())


if __name__ == "__main__":
    raise SystemExit(main())
