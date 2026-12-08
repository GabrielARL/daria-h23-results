#!/usr/bin/env python3.11
"""Authenticate the sole two-repeat integrity gate for the dedicated run."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile
import tomllib
from typing import Any


ATTEMPT_ID = "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001"
PROFILE = "dedicated_anchor"
CASE_ID = "p05-snr30-red1-h1-f23"
CONFIG = {
    "beta": 0.0,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.0,
    "lambda": 4.0,
    "noise_subtraction": 0.0,
    "rho": 3.0,
    "temporal_weight": 0.0,
}
IDENTITY_FIELDS = (
    "case_id", "configuration", "pilot_id", "capture", "hydrophone",
    "snr_db", "frame", "snapshot", "payload_seed", "noise_seed",
    "payload_bits", "capture_sha256", "payload_sha256",
    "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "corrected_sha256", "graph_sha256",
)


class AnchorError(RuntimeError):
    """Anchor evidence is incomplete, invalid, or unauthenticated."""


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def require_hash(path: Path, expected: object, label: str) -> None:
    if not isinstance(expected, str) or len(expected) != 64:
        raise AnchorError(f"{label}: missing SHA-256")
    if not path.is_file() or sha256(path) != expected:
        raise AnchorError(f"{label}: artifact is absent or changed: {path}")


def verify_repeat(
    root: Path, receipt: dict[str, Any], repeat: int
) -> tuple[dict[str, Any], list[str]]:
    repeat_root = root / f"repeat-{repeat}"
    completion_path = repeat_root / "completion.toml"
    result_path = repeat_root / "result.toml"
    completion = load_toml(completion_path)
    if completion.get("atomic_complete") is not True:
        raise AnchorError(f"repeat {repeat} is not atomically complete")
    if completion.get("case_id") != CASE_ID or completion.get("repeat") != repeat:
        raise AnchorError(f"repeat {repeat} identity differs")
    hashes = receipt.get("artifact_sha256", {})
    for relative in (
        f"repeat-{repeat}/completion.toml",
        f"repeat-{repeat}/result.toml",
        f"repeat-{repeat}/trace.bin",
        f"repeat-{repeat}/decoder-bits.bin",
        f"repeat-{repeat}/payload.bin",
        f"repeat-{repeat}/posterior.bin",
        f"repeat-{repeat}/terminal-channel.bin",
    ):
        require_hash(root / relative, hashes.get(relative), f"repeat {repeat} {relative}")
    result = load_toml(result_path)
    required_identity = {
        "case_id": CASE_ID,
        "repeat": repeat,
    }
    for key, expected in required_identity.items():
        if result.get(key) != expected:
            raise AnchorError(f"repeat {repeat}: {key} differs")
    integrity_requirements = {
        "numerical_valid": True,
        "correctness_gate_passed": True,
        "known_bits_valid": True,
        "independently_recomputed_known_bits_valid": True,
        "payload_returned": True,
        "usable_output": True,
        "raw_output_durable_before_truth_scoring": True,
        "truth_scored": True,
    }
    failures = [
        f"repeat-{repeat}:{key}"
        for key, expected in integrity_requirements.items()
        if result.get(key) != expected
    ]
    require_hash(
        repeat_root / "decoder-bits.bin",
        result.get("decoder_bits_artifact_sha256"),
        f"repeat {repeat} decoder word",
    )
    require_hash(
        repeat_root / "payload.bin",
        result.get("payload_artifact_sha256"),
        f"repeat {repeat} payload",
    )
    return result, failures


def baseline_input(campaign: Path) -> dict[str, Any]:
    root = campaign / "cases" / "p05" / "red1" / "h1" / "s30" / "f23"
    completion = load_toml(root / "completion.toml")
    if completion.get("atomic_complete") is not True:
        raise AnchorError("matched baseline anchor is not atomically complete")
    for name in ("input.toml", "result.toml", "decoder-bits.bin", "payload.bin"):
        require_hash(
            root / name,
            completion.get("artifact_sha256", {}).get(name),
            f"baseline anchor {name}",
        )
    result = load_toml(root / "result.toml")
    for key in (
        "execution_succeeded", "audit_passed", "numerical_valid",
        "known_bits_valid", "payload_returned", "usable_output",
        "raw_output_durable_before_truth_scoring", "ber_eligible",
    ):
        if result.get(key) is not True:
            raise AnchorError(f"matched baseline anchor {key} is not true")
    return load_toml(root / "input.toml")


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
    parser.add_argument("--profile", required=True, type=Path)
    parser.add_argument("--baseline-campaign", required=True, type=Path)
    parser.add_argument("--candidate-sha256", required=True)
    parser.add_argument("--queue-manifest", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    if args.out.exists():
        raise SystemExit(f"refusing to replace {args.out}")

    profile = args.profile.resolve(strict=True)
    completion_path = profile / "completion.toml"
    completion = load_toml(completion_path)
    required_completion = {
        "attempt_id": ATTEMPT_ID,
        "profile": PROFILE,
        "candidate_source_sha256": args.candidate_sha256,
        "candidate_config": CONFIG,
        "registered_case_ids": [CASE_ID],
        "completed_case_ids": [CASE_ID],
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
        "old_daria_reference_authentic": True,
    }
    for key, expected in required_completion.items():
        if completion.get(key) != expected:
            raise AnchorError(f"profile completion {key} differs")
    if completion.get("status") not in ("complete_passed", "complete_rejected"):
        raise AnchorError("anchor profile is not terminal")

    case_root = profile / "cases" / CASE_ID
    receipt_path = case_root / "receipt.toml"
    require_hash(
        receipt_path,
        completion.get("case_receipt_sha256", {}).get(CASE_ID),
        "anchor case receipt",
    )
    receipt = load_toml(receipt_path)
    receipt_required = {
        "attempt_id": ATTEMPT_ID,
        "profile": PROFILE,
        "case_id": CASE_ID,
        "repeats": 2,
        "authenticated_identity": True,
        "old_daria_reference_authentic": True,
        "truth_scored_only_after_raw_output_durable": True,
    }
    for key, expected in receipt_required.items():
        if receipt.get(key) != expected:
            raise AnchorError(f"anchor receipt {key} differs")
    require_hash(
        case_root / "input.toml",
        receipt.get("artifact_sha256", {}).get("input.toml"),
        "anchor input",
    )
    candidate_input = load_toml(case_root / "input.toml")
    if candidate_input.get("candidate_config") != CONFIG:
        raise AnchorError("anchor input candidate configuration differs")
    if candidate_input.get("candidate_source_sha256") != args.candidate_sha256:
        raise AnchorError("anchor input candidate source differs")
    reference_input = baseline_input(args.baseline_campaign.resolve(strict=True))
    for field in IDENTITY_FIELDS:
        if candidate_input.get(field) != reference_input.get(field):
            raise AnchorError(f"physical anchor identity differs at {field}")

    verified = [verify_repeat(case_root, receipt, repeat) for repeat in (1, 2)]
    rows = [row for row, _ in verified]
    integrity_failures = [failure for _, failures in verified for failure in failures]
    resource_gate = receipt.get("resource_gate_passed")
    if not isinstance(resource_gate, bool):
        raise AnchorError("anchor receipt resource gate is not Boolean")
    if not resource_gate:
        integrity_failures.append("resource_gate_passed")
    deterministic_word = (
        rows[0].get("decoder_bits_output_sha256") ==
        rows[1].get("decoder_bits_output_sha256")
    )
    deterministic_payload = (
        rows[0].get("payload_output_sha256") ==
        rows[1].get("payload_output_sha256")
    )
    queue_manifest_sha = sha256(args.queue_manifest.resolve(strict=True))
    if not deterministic_word:
        integrity_failures.append("deterministic_word")
    if not deterministic_payload:
        integrity_failures.append("deterministic_payload")
    passed = not integrity_failures
    report = {
        "schema_version": 1,
        "stage": "anchor",
        "passed": passed,
        "selection_gate": (
            "authenticated numerical integrity, fixed-coordinate validity, "
            "resource bound, and deterministic repeats; performance diagnostic only"
        ),
        "attempt_id": ATTEMPT_ID,
        "profile": PROFILE,
        "profile_root": str(profile),
        "profile_completion_sha256": sha256(completion_path),
        "candidate_source_sha256": args.candidate_sha256,
        "candidate_config": CONFIG,
        "effective_delta": "Inf (candidate default)",
        "queue_manifest_sha256": queue_manifest_sha,
        "case_id": CASE_ID,
        "authenticated_identity_matches": 1,
        "payload_errors": [int(row["payload_errors"]) for row in rows],
        "syndrome": [int(row["syndrome"]) for row in rows],
        "deterministic_word": deterministic_word,
        "deterministic_payload": deterministic_payload,
        "resource_gate_passed": resource_gate,
        "integrity_failures": integrity_failures,
        "performance_is_diagnostic_only": True,
    }
    write_json_atomic(args.out, report)
    print(json.dumps(report, sort_keys=True))
    return 0 if passed else 2


if __name__ == "__main__":
    raise SystemExit(main())
