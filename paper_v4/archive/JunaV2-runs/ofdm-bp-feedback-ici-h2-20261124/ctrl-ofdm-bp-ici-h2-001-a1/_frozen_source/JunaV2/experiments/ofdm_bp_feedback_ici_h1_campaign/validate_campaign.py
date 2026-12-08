#!/usr/bin/env python3
"""Build and independently validate the complete IRIS-BP H1 campaign matrix."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import campaign
import validate_job


FRAME_COLUMNS = (
    "pilot_id", "capture", "hydrophone", "snr_db", "frame", "receiver",
    "evidence_source", "source_job_id", "acquired", "status", "payload_bits",
    "decoded_bits", "bit_errors", "frame_success", "decode_seconds",
    "decoder_calls", "decoder_iterations", "selected_round", "selected_reason",
    "decoder_syndrome", "decoder_valid", "fixed_known_coordinate_valid",
    "crc_valid", "strict", "raw_bit_errors", "raw_exact", "round0_bit_errors",
    "round0_exact", "feedback_updates", "fit_updates", "payload_sha256",
    "transmitted_sha256", "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256",
)
PAIR_COLUMNS = (
    "pilot_id", "capture", "hydrophone", "snr_db", "frame", "evidence_source",
    "source_job_id", "acquired", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256", "corrected_sha256",
    "all_sample_hashes_match", "standard_bit_errors", "standard_exact",
    "standard_bp32_bit_errors", "standard_bp32_exact",
    "ofdm_bp_feedback_ici_bit_errors", "ofdm_bp_feedback_ici_exact",
    "feedback_raw_bit_errors", "feedback_raw_exact", "feedback_round0_bit_errors",
    "feedback_round0_exact", "standard_decoder_iterations",
    "standard_bp32_decoder_iterations", "feedback_decoder_iterations",
    "feedback_selected_round", "feedback_selected_reason",
)
HASH_COLUMNS = validate_job.HASH_COLUMNS


class ValidationError(RuntimeError):
    """The campaign package is incomplete or inconsistent."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_json(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValidationError(f"expected JSON object in {path}")
    return value


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def atomic_write_json(path: Path, value: object) -> None:
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    with temporary.open("w", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, path)


def atomic_write_csv(path: Path, columns: tuple[str, ...], rows: list[dict[str, object]]) -> None:
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    with temporary.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow({column: row.get(column, "") for column in columns})
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, path)


def as_bool(value: str) -> bool:
    if value.lower() not in ("true", "false"):
        raise ValueError(f"invalid Boolean {value!r}")
    return value.lower() == "true"


def normalize_frame(row: dict[str, str], evidence_source: str, source_job_id: str) -> dict:
    normalized = {column: row.get(column, "") for column in FRAME_COLUMNS}
    normalized["evidence_source"] = evidence_source
    normalized["source_job_id"] = source_job_id
    normalized["acquired"] = row.get("acquired", "true")
    normalized["status"] = row.get("status", "decoded")
    return normalized


def normalize_pair(row: dict[str, str], evidence_source: str, source_job_id: str) -> dict:
    normalized = {column: row.get(column, "") for column in PAIR_COLUMNS}
    normalized["pilot_id"] = row.get("pilot_id", "p05")
    normalized["evidence_source"] = evidence_source
    normalized["source_job_id"] = source_job_id
    normalized["acquired"] = row.get("acquired", "true")
    return normalized


def verify_job_package(root: Path, job: dict) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    job_id = job["job_id"]
    output = root / "jobs" / job_id
    receipt_path = root / "receipts" / f"{job_id}.json"
    if not output.is_dir() or not receipt_path.is_file():
        raise ValidationError(f"missing completed job or receipt for {job_id}")
    errors, summary = validate_job.validate(output)
    if errors:
        raise ValidationError(f"job {job_id} failed independent validation: {errors[0]}")
    for field in ("contexts", "frame_rows", "paired_rows", "aggregate_rows"):
        if summary[field] != job["expected"][field]:
            raise ValidationError(f"job {job_id} {field} differs")
    campaign.parse_sha256s(output)
    receipt = read_json(receipt_path)
    if receipt.get("status") != "authenticated" or receipt.get("job_id") != job_id:
        raise ValidationError(f"controller receipt differs for {job_id}")
    checks = {
        "job_receipt_sha256": output / "receipt.json",
        "completion_sha256": output / "completion.json",
        "validation_sha256": output / "validation.json",
        "sha256sums_sha256": output / "SHA256SUMS",
    }
    for field, path in checks.items():
        if receipt.get(field) != sha256(path):
            raise ValidationError(f"controller receipt {field} differs for {job_id}")
    frames = read_csv(output / "frames.csv")
    pairs = read_csv(output / "paired.csv")
    return (
        [normalize_frame(row, "fresh_curve_execution", job_id) for row in frames],
        [normalize_pair(row, "fresh_curve_execution", job_id) for row in pairs],
    )


def verify_anchor_import(root: Path) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    import_dir = root / "imports" / "iris_anchor_red2_h1_p05_s16_s30"
    receipt = read_json(import_dir / "receipt.json")
    if receipt.get("status") != "authenticated" or receipt.get("benefit_gate") != "failed":
        raise ValidationError("anchor import receipt differs")
    if receipt.get("contexts") != 94 or receipt.get("receiver_rows") != 282:
        raise ValidationError("anchor import counts differ")
    if sha256(import_dir / "frames.csv") != receipt.get("frames_sha256") or \
            sha256(import_dir / "paired.csv") != receipt.get("paired_sha256"):
        raise ValidationError("anchor import hashes differ")
    frames = read_csv(import_dir / "frames.csv")
    pairs = read_csv(import_dir / "paired.csv")
    if len(frames) != 282 or len(pairs) != 94:
        raise ValidationError("anchor import row counts differ")
    source_job = "authenticated-anchor-red2-h1-p05-s16-s30"
    return (
        [normalize_frame(row, "authenticated_anchor_import", source_job) for row in frames],
        [normalize_pair(row, "authenticated_anchor_import", source_job) for row in pairs],
    )


def aggregate_frames(frames: list[dict[str, object]]) -> list[dict[str, object]]:
    groups: dict[tuple[str, int, int, str], list[dict[str, object]]] = defaultdict(list)
    for row in frames:
        key = (str(row["pilot_id"]), int(row["capture"]), int(float(row["snr_db"])),
               str(row["receiver"]))
        groups[key].append(row)
    result = []
    for pilot_id in campaign.PILOT_IDS:
        for capture in campaign.CAPTURES:
            for snr in campaign.SNRS:
                for receiver in campaign.RECEIVERS:
                    key = (pilot_id, capture, snr, receiver)
                    group = groups.get(key, [])
                    if len(group) != 47:
                        raise ValidationError(f"aggregate source count differs at {key}")
                    payload_bits = sum(int(row["payload_bits"]) for row in group)
                    decoded_bits = sum(int(row["decoded_bits"]) for row in group)
                    bit_errors = sum(int(row["bit_errors"]) for row in group if row["bit_errors"] != "")
                    exact_frames = sum(as_bool(str(row["frame_success"])) for row in group)
                    acquired = sum(as_bool(str(row["acquired"])) for row in group)
                    times = [float(row["decode_seconds"]) for row in group
                             if row["decode_seconds"] != ""]
                    ordered = sorted(times)
                    median = "" if not ordered else ordered[len(ordered) // 2] if len(ordered) % 2 else \
                        (ordered[len(ordered) // 2 - 1] + ordered[len(ordered) // 2]) / 2
                    imported = sum(row["evidence_source"] == "authenticated_anchor_import"
                                   for row in group)
                    result.append({
                        "pilot_id": pilot_id,
                        "capture": capture,
                        "hydrophone": 1,
                        "snr_db": snr,
                        "receiver": receiver,
                        "frames": 47,
                        "acquired_frames": acquired,
                        "decoded_frames": sum(row["status"] == "decoded" for row in group),
                        "scheduled_bits": payload_bits,
                        "decoded_bits": decoded_bits,
                        "bit_errors": bit_errors,
                        "decoded_ber": "" if decoded_bits == 0 else bit_errors / decoded_bits,
                        "ber_lower": bit_errors / payload_bits,
                        "ber_upper": (bit_errors + payload_bits - decoded_bits) / payload_bits,
                        "exact_frames": exact_frames,
                        "psr": exact_frames / 47,
                        "decode_seconds_mean": "" if not times else sum(times) / len(times),
                        "decode_seconds_median": median,
                        "decode_seconds_max": "" if not times else max(times),
                        "fresh_frames": 47 - imported,
                        "imported_frames": imported,
                    })
    return result


AGGREGATE_COLUMNS = (
    "pilot_id", "capture", "hydrophone", "snr_db", "receiver", "frames",
    "acquired_frames", "decoded_frames", "scheduled_bits", "decoded_bits",
    "bit_errors", "decoded_ber", "ber_lower", "ber_upper", "exact_frames", "psr",
    "decode_seconds_mean", "decode_seconds_median", "decode_seconds_max",
    "fresh_frames", "imported_frames",
)


def expected_context_keys() -> set[tuple[str, int, int, int]]:
    return {(pilot, capture, snr, frame) for pilot in campaign.PILOT_IDS
            for capture in campaign.CAPTURES for snr in campaign.SNRS
            for frame in campaign.FRAMES}


def validate_combined(frames: list[dict[str, str]], pairs: list[dict[str, str]],
                      aggregates: list[dict[str, str]]) -> list[str]:
    errors: list[str] = []
    if len(frames) != 27_072:
        errors.append(f"combined frame-row count is {len(frames)}, expected 27072")
    if len(pairs) != 9_024:
        errors.append(f"combined paired-row count is {len(pairs)}, expected 9024")
    if len(aggregates) != 576:
        errors.append(f"combined aggregate-row count is {len(aggregates)}, expected 576")
    groups: dict[tuple[str, int, int, int], list[dict[str, str]]] = defaultdict(list)
    try:
        for row in frames:
            key = (row["pilot_id"], int(row["capture"]), int(float(row["snr_db"])),
                   int(row["frame"]))
            groups[key].append(row)
        if set(groups) != expected_context_keys():
            errors.append("combined frame context keys differ")
        imported_keys = set()
        for key, rows in groups.items():
            if len(rows) != 3 or {row["receiver"] for row in rows} != set(campaign.RECEIVERS):
                errors.append(f"combined receiver set differs at {key}")
                continue
            if len({row["acquired"] for row in rows}) != 1:
                errors.append(f"acquisition status differs between arms at {key}")
            for column in HASH_COLUMNS:
                if len({row[column] for row in rows}) != 1:
                    errors.append(f"{column} differs between arms at {key}")
            sources = {row["evidence_source"] for row in rows}
            if sources == {"authenticated_anchor_import"}:
                imported_keys.add(key)
            elif sources != {"fresh_curve_execution"}:
                errors.append(f"evidence source differs at {key}")
        expected_imports = {("p05", 2, snr, frame) for snr in (16, 30)
                            for frame in campaign.FRAMES}
        if imported_keys != expected_imports:
            errors.append("authenticated import context set differs")
        pair_keys = []
        for row in pairs:
            key = (row["pilot_id"], int(row["capture"]), int(float(row["snr_db"])),
                   int(row["frame"]))
            pair_keys.append(key)
            if row["all_sample_hashes_match"].lower() != "true":
                errors.append(f"paired sample gate failed at {key}")
            arms = groups.get(key, [])
            for column in HASH_COLUMNS:
                if not all(arm[column] == row[column] for arm in arms):
                    errors.append(f"paired {column} differs at {key}")
        if len(pair_keys) != len(set(pair_keys)) or set(pair_keys) != expected_context_keys():
            errors.append("combined paired context keys differ")
        aggregate_keys = set()
        for row in aggregates:
            key = (row["pilot_id"], int(row["capture"]), int(float(row["snr_db"])),
                   row["receiver"])
            aggregate_keys.add(key)
            source = [item for item in frames if item["pilot_id"] == key[0] and
                      int(item["capture"]) == key[1] and int(float(item["snr_db"])) == key[2]
                      and item["receiver"] == key[3]]
            if len(source) != 47:
                errors.append(f"aggregate source count differs at {key}")
                continue
            bit_errors = sum(int(item["bit_errors"]) for item in source
                             if item["bit_errors"] != "")
            decoded_bits = sum(int(item["decoded_bits"]) for item in source)
            if int(row["bit_errors"]) != bit_errors or int(row["decoded_bits"]) != decoded_bits:
                errors.append(f"aggregate error or bit count differs at {key}")
            if decoded_bits and not math.isclose(float(row["decoded_ber"]),
                                                 bit_errors / decoded_bits,
                                                 rel_tol=0, abs_tol=1e-15):
                errors.append(f"aggregate BER differs at {key}")
        expected_aggregates = {(pilot, capture, snr, receiver)
                               for pilot in campaign.PILOT_IDS
                               for capture in campaign.CAPTURES
                               for snr in campaign.SNRS
                               for receiver in campaign.RECEIVERS}
        if aggregate_keys != expected_aggregates:
            errors.append("combined aggregate keys differ")
    except (KeyError, TypeError, ValueError) as error:
        errors.append(f"invalid combined row: {error}")
    return errors


def collect_sources(root: Path, plan: dict) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    all_frames: list[dict[str, str]] = []
    all_pairs: list[dict[str, str]] = []
    for job in plan["jobs"]:
        frames, pairs = verify_job_package(root, job)
        all_frames.extend(frames)
        all_pairs.extend(pairs)
    frames, pairs = verify_anchor_import(root)
    all_frames.extend(frames)
    all_pairs.extend(pairs)
    receiver_order = {name: index for index, name in enumerate(campaign.RECEIVERS)}
    pilot_order = {name: index for index, name in enumerate(campaign.PILOT_IDS)}
    all_frames.sort(key=lambda row: (
        pilot_order[row["pilot_id"]], int(row["capture"]), int(float(row["snr_db"])),
        int(row["frame"]), receiver_order[row["receiver"]],
    ))
    all_pairs.sort(key=lambda row: (
        pilot_order[row["pilot_id"]], int(row["capture"]), int(float(row["snr_db"])),
        int(row["frame"]),
    ))
    return all_frames, all_pairs


def write_checksums(root: Path) -> None:
    relative = [
        "plan.json", "contract.json", "preflight.json",
        "imports/iris_anchor_red2_h1_p05_s16_s30/frames.csv",
        "imports/iris_anchor_red2_h1_p05_s16_s30/paired.csv",
        "imports/iris_anchor_red2_h1_p05_s16_s30/receipt.json",
        *[f"receipts/{job['job_id']}.json" for job in campaign.build_plan()["jobs"]],
        *[f"jobs/{job['job_id']}/SHA256SUMS" for job in campaign.build_plan()["jobs"]],
        "frames.csv", "paired.csv", "aggregate.csv", "completion.json",
    ]
    lines = []
    for name in relative:
        path = root / name
        if not path.is_file():
            raise ValidationError(f"missing checksummed campaign evidence {name}")
        lines.append(f"{sha256(path)}  {name}\n")
    temporary = root / f".SHA256SUMS.tmp-{os.getpid()}"
    temporary.write_text("".join(lines), encoding="utf-8")
    os.replace(temporary, root / "SHA256SUMS")


def finalize(root: Path) -> None:
    plan = read_json(root / "plan.json")
    campaign.verify_plan(plan)
    if (root / "completion.json").exists():
        return
    frames, pairs = collect_sources(root, plan)
    aggregate_objects = aggregate_frames(frames)
    atomic_write_csv(root / "frames.csv", FRAME_COLUMNS, frames)
    atomic_write_csv(root / "paired.csv", PAIR_COLUMNS, pairs)
    atomic_write_csv(root / "aggregate.csv", AGGREGATE_COLUMNS, aggregate_objects)
    completion = {
        "schema_version": 1,
        "status": "complete",
        "attempt_id": campaign.ATTEMPT_ID,
        "finished_utc": utc_now(),
        "curve_jobs": 12,
        "snr_cells": 192,
        "logical_contexts": 9_024,
        "fresh_contexts": 8_930,
        "imported_contexts": 94,
        "frame_rows": 27_072,
        "paired_rows": 9_024,
        "aggregate_rows": 576,
        "integrity_errors": 0,
        "anchor_benefit_gate": "failed",
        "paper_claim_authorized": False,
        "plan_sha256": plan["plan_sha256"],
        "frames_sha256": sha256(root / "frames.csv"),
        "paired_sha256": sha256(root / "paired.csv"),
        "aggregate_sha256": sha256(root / "aggregate.csv"),
    }
    atomic_write_json(root / "completion.json", completion)
    write_checksums(root)


def verify_campaign(root: Path) -> tuple[list[str], dict]:
    errors: list[str] = []
    required = ("plan.json", "contract.json", "preflight.json", "frames.csv", "paired.csv",
                "aggregate.csv", "completion.json", "SHA256SUMS")
    for name in required:
        if not (root / name).is_file():
            errors.append(f"missing {name}")
    if errors:
        return errors, {"frame_rows": 0, "paired_rows": 0, "aggregate_rows": 0}
    try:
        plan = read_json(root / "plan.json")
        campaign.verify_plan(plan)
        completion = read_json(root / "completion.json")
        frames = read_csv(root / "frames.csv")
        pairs = read_csv(root / "paired.csv")
        aggregates = read_csv(root / "aggregate.csv")
        source_frames, source_pairs = collect_sources(root, plan)
        if frames != source_frames:
            errors.append("combined frame table differs from authenticated sources")
        if pairs != source_pairs:
            errors.append("combined paired table differs from authenticated sources")
        errors.extend(validate_combined(frames, pairs, aggregates))
        counts = {
            "curve_jobs": 12, "snr_cells": 192, "logical_contexts": 9_024,
            "fresh_contexts": 8_930, "imported_contexts": 94, "frame_rows": 27_072,
            "paired_rows": 9_024, "aggregate_rows": 576, "integrity_errors": 0,
        }
        if completion.get("status") != "complete" or \
                completion.get("attempt_id") != campaign.ATTEMPT_ID:
            errors.append("completion identity or status differs")
        for field, expected in counts.items():
            if completion.get(field) != expected:
                errors.append(f"completion {field} differs")
        if completion.get("anchor_benefit_gate") != "failed" or \
                completion.get("paper_claim_authorized") is not False:
            errors.append("completion claim boundary differs")
        for field, name in (("frames_sha256", "frames.csv"),
                            ("paired_sha256", "paired.csv"),
                            ("aggregate_sha256", "aggregate.csv")):
            if completion.get(field) != sha256(root / name):
                errors.append(f"completion {field} differs")
        listed = campaign.parse_sha256s(root)
    except (ValidationError, campaign.ContractError, OSError, csv.Error,
            json.JSONDecodeError, KeyError, TypeError, ValueError) as error:
        errors.append(str(error))
        listed = []
        frames, pairs, aggregates = [], [], []
    return errors, {
        "frame_rows": len(frames), "paired_rows": len(pairs),
        "aggregate_rows": len(aggregates), "checksummed_files": len(listed),
    }


def parse_arguments(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--finalize", action="store_true")
    parser.add_argument("root", type=Path)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_arguments(argv)
    root = args.root.resolve()
    try:
        if args.finalize:
            finalize(root)
        errors, summary = verify_campaign(root)
    except (ValidationError, campaign.ContractError, OSError, csv.Error,
            json.JSONDecodeError) as error:
        errors, summary = [str(error)], {"frame_rows": 0, "paired_rows": 0,
                                            "aggregate_rows": 0, "checksummed_files": 0}
    report = {
        "schema_version": 1,
        "attempt_id": campaign.ATTEMPT_ID,
        "status": "pass" if not errors else "fail",
        "errors": errors,
        **summary,
    }
    atomic_write_json(root / "validation.json", report)
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print(json.dumps(report, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
