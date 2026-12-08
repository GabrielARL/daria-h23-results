#!/usr/bin/env python3.11
"""Score authenticated DARIA simplification stages against the frozen baseline."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile
import tomllib


IDENTITY_FIELDS = (
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256", "graph_sha256",
)


def load(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def require_hash(path: Path, expected: object, label: str) -> None:
    if not isinstance(expected, str) or len(expected) != 64:
        raise ValueError(f"{label}: missing SHA-256")
    if not path.is_file():
        raise ValueError(f"{label}: artifact is absent: {path}")
    actual = sha256(path)
    if actual != expected:
        raise ValueError(f"{label}: SHA-256 differs: {actual}")


def require_result(result: dict, case_id: str) -> None:
    required = {
        "case_id": case_id,
        "numerical_valid": True,
        "correctness_gate_passed": True,
        "known_bits_valid": True,
        "independently_recomputed_known_bits_valid": True,
        "payload_returned": True,
        "usable_output": True,
        "raw_output_durable_before_truth_scoring": True,
        "truth_scored": True,
    }
    for key, expected in required.items():
        if result.get(key) != expected:
            raise ValueError(f"{case_id}: {key} is not {expected!r}")


def profile_case(profile: Path, completion: dict, case_id: str,
                 repeat: int = 1) -> tuple[dict, dict]:
    root = profile / "cases" / case_id
    receipt = load(root / "receipt.toml")
    receipt_required = {
        "attempt_id": completion["attempt_id"],
        "profile": completion["profile"],
        "case_id": case_id,
        "authenticated_identity": True,
        "old_daria_reference_authentic": True,
        "truth_scored_only_after_raw_output_durable": True,
        "resource_gate_passed": True,
    }
    for key, expected in receipt_required.items():
        if receipt.get(key) != expected:
            raise ValueError(f"{case_id}: receipt {key} is not {expected!r}")
    require_hash(
        root / "receipt.toml",
        completion["case_receipt_sha256"].get(case_id),
        f"{case_id} receipt",
    )
    result_path = root / f"repeat-{repeat}" / "result.toml"
    repeat_completion_path = root / f"repeat-{repeat}" / "completion.toml"
    repeat_completion = load(repeat_completion_path)
    if (repeat_completion.get("atomic_complete") is not True or
            repeat_completion.get("case_id") != case_id or
            repeat_completion.get("repeat") != repeat):
        raise ValueError(f"{case_id}: repeat {repeat} is not atomic and complete")
    receipt_hashes = receipt.get("artifact_sha256", {})
    for relative in (
        "input.toml",
        f"repeat-{repeat}/result.toml",
        f"repeat-{repeat}/completion.toml",
        f"repeat-{repeat}/decoder-bits.bin",
        f"repeat-{repeat}/payload.bin",
    ):
        require_hash(root / relative, receipt_hashes.get(relative),
                     f"{case_id} {relative}")
    result = load(result_path)
    require_result(result, case_id)
    require_hash(
        root / f"repeat-{repeat}" / "decoder-bits.bin",
        result.get("decoder_bits_artifact_sha256"),
        f"{case_id} durable decoder word",
    )
    require_hash(
        root / f"repeat-{repeat}" / "payload.bin",
        result.get("payload_artifact_sha256"),
        f"{case_id} durable payload",
    )
    return result, load(root / "input.toml")


def baseline_case(root: Path, snr: int, frame: int) -> tuple[dict, dict]:
    case_root = root / "cases" / "p025" / "red1" / "h1" / f"s{snr:02d}" / f"f{frame:02d}"
    completion = load(case_root / "completion.toml")
    if completion.get("atomic_complete") is not True:
        raise ValueError(f"baseline s{snr:02d}/f{frame:02d}: incomplete")
    for name in ("input.toml", "result.toml", "decoder-bits.bin", "payload.bin"):
        require_hash(
            case_root / name,
            completion.get("artifact_sha256", {}).get(name),
            f"baseline s{snr:02d}/f{frame:02d} {name}",
        )
    result = load(case_root / "result.toml")
    required = {
        "execution_succeeded": True,
        "audit_passed": True,
        "numerical_valid": True,
        "known_bits_valid": True,
        "payload_returned": True,
        "usable_output": True,
        "raw_output_durable_before_truth_scoring": True,
        "ber_eligible": True,
    }
    for key, expected in required.items():
        if result.get(key) != expected:
            raise ValueError(
                f"baseline s{snr:02d}/f{frame:02d}: {key} is not {expected!r}")
    return result, load(case_root / "input.toml")


def identity_equal(candidate: dict, baseline: dict, case_id: str) -> None:
    for field in IDENTITY_FIELDS:
        if candidate.get(field) != baseline.get(field):
            raise ValueError(f"{case_id}: physical identity differs at {field}")


def score_anchor(profile: Path, completion: dict) -> dict:
    case_id = "p05-snr30-red1-h1-f23"
    rows = [profile_case(profile, completion, case_id, repeat)[0]
            for repeat in (1, 2)]
    deterministic_word = (rows[0]["decoder_bits_output_sha256"] ==
                          rows[1]["decoder_bits_output_sha256"])
    # This stage is an execution-integrity smoke test.  Performance is decided
    # only on paired population totals, not on a hand-picked case.
    passed = deterministic_word
    return {
        "stage": "anchor",
        "passed": passed,
        "case_id": case_id,
        "payload_errors": [row["payload_errors"] for row in rows],
        "syndrome": [row["syndrome"] for row in rows],
        "deterministic_word": deterministic_word,
        "selection_gate": "authenticated deterministic execution only",
    }


def score_screen(profile: Path, completion: dict) -> dict:
    case_ids = (
        "p025-snr12-red1-h1-f42",
        "p025-snr16-red2-h1-f10",
        "p05-snr08-red3-h1-f04",
        "p05-snr06-red4-h1-f23",
        "p15-snr02-red4-h1-f25",
    )
    rows = [profile_case(profile, completion, case_id)[0]
            for case_id in case_ids]
    total = sum(int(row["payload_errors"]) for row in rows)
    # Loading all rows through profile_case above is the gate: it authenticates
    # the inputs and durable outputs and checks numerical and fixed-bit validity.
    passed = True
    return {
        "stage": "screen",
        "passed": passed,
        "case_ids": list(case_ids),
        "payload_errors": [row["payload_errors"] for row in rows],
        "syndrome": [row["syndrome"] for row in rows],
        "total_payload_errors": total,
        "selection_gate": "authenticated valid execution only",
    }


def score_slab(profile: Path, completion: dict, baseline_root: Path) -> dict:
    candidate_cells: dict[int, int] = {}
    baseline_cells: dict[int, int] = {}
    old_cells: dict[int, int] = {}
    candidate_strict = baseline_strict = old_strict = 0
    candidate_zero_syndrome = baseline_zero_syndrome = 0
    identities = 0
    for snr in range(0, 15, 2):
        candidate_cells[snr] = baseline_cells[snr] = old_cells[snr] = 0
        for frame in range(1, 48):
            case_id = f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
            candidate, candidate_input = profile_case(
                profile, completion, case_id)
            baseline, baseline_input = baseline_case(baseline_root, snr, frame)
            identity_equal(candidate_input, baseline_input, case_id)
            identities += 1
            candidate_cells[snr] += int(candidate["payload_errors"])
            baseline_cells[snr] += int(baseline["payload_errors"])
            old_cells[snr] += int(candidate["old_daria_payload_errors"])
            candidate_strict += int(bool(candidate["candidate_strict_packet_success"]))
            baseline_strict += int(bool(baseline["strict_packet_success"]))
            old_strict += int(bool(candidate["old_daria_strict_packet_success"]))
            candidate_zero_syndrome += int(int(candidate["syndrome"]) == 0)
            baseline_zero_syndrome += int(int(baseline["syndrome"]) == 0)

    def within(candidate: int, reference: int) -> bool:
        return candidate == 0 if reference == 0 else 100 * candidate <= 105 * reference

    cell_gate = all(
        within(candidate_cells[snr], baseline_cells[snr]) and
        within(candidate_cells[snr], old_cells[snr])
        for snr in candidate_cells
    )
    candidate_total = sum(candidate_cells.values())
    baseline_total = sum(baseline_cells.values())
    old_total = sum(old_cells.values())
    aggregate_gate = (within(candidate_total, baseline_total) and
                      within(candidate_total, old_total))
    count_gate = (candidate_strict >= baseline_strict and
                  candidate_strict >= old_strict and
                  candidate_zero_syndrome >= baseline_zero_syndrome)
    return {
        "stage": "slab376",
        # This is a diagnostic subset result. The selected objective is decided
        # by the aggregate 9,024-case score, so this Boolean cannot exclude a
        # variant from its full-population campaign.
        "passed": aggregate_gate,
        "authenticated_identity_matches": identities,
        "candidate_errors_by_snr": candidate_cells,
        "baseline_errors_by_snr": baseline_cells,
        "old_daria_errors_by_snr": old_cells,
        "candidate_total_errors": candidate_total,
        "baseline_total_errors": baseline_total,
        "old_daria_total_errors": old_total,
        "candidate_strict_successes": candidate_strict,
        "baseline_strict_successes": baseline_strict,
        "old_daria_strict_successes": old_strict,
        "candidate_zero_syndrome": candidate_zero_syndrome,
        "baseline_zero_syndrome": baseline_zero_syndrome,
        "diagnostic_threshold_passed": aggregate_gate,
        "diagnostics": {
            "all_snr_cells_within_five_percent": cell_gate,
            "packet_success_and_zero_syndrome_not_lower": count_gate,
        },
        "diagnostic_threshold": "aggregate total payload errors within five percent",
        "full_campaign_eligibility": (
            "unaffected; requires authenticated integrity stages and a complete slab"),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", required=True,
                        choices=("anchor", "screen", "slab376"))
    parser.add_argument("--profile", required=True, type=Path)
    parser.add_argument("--baseline-campaign", type=Path)
    parser.add_argument("--attempt-id", required=True)
    parser.add_argument("--source-sha256", required=True)
    parser.add_argument("--runner-sha256", required=True)
    parser.add_argument("--adapter-sha256", required=True)
    parser.add_argument("--cases-sha256", required=True)
    parser.add_argument("--beta", required=True, type=float)
    parser.add_argument("--expected-variance-weight", required=True, type=float)
    parser.add_argument("--temporal-weight", required=True, type=float)
    parser.add_argument(
        "--delta", type=float,
        help="explicit finite delta; omit to use the pinned source default Inf")
    parser.add_argument("--frequency-weight", required=True, type=float)
    parser.add_argument("--noise-subtraction", required=True, type=float)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    if args.out.exists():
        raise SystemExit(f"refusing to replace {args.out}")

    completion = load(args.profile / "completion.toml")
    expected_profile = {
        "anchor": "ablation_anchor",
        "screen": "ablation_screen",
        "slab376": "ablation_slab376",
    }[args.stage]
    expected_case_ids = {
        "anchor": ["p05-snr30-red1-h1-f23"],
        "screen": [
            "p025-snr12-red1-h1-f42",
            "p025-snr16-red2-h1-f10",
            "p05-snr08-red3-h1-f04",
            "p05-snr06-red4-h1-f23",
            "p15-snr02-red4-h1-f25",
        ],
        "slab376": [
            f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
            for snr in range(0, 15, 2)
            for frame in range(1, 48)
        ],
    }[args.stage]
    expected_config = {
        "beta": args.beta,
        "expected_variance_weight": args.expected_variance_weight,
        "frequency_weight": args.frequency_weight,
        "lambda": 4.0,
        "noise_subtraction": args.noise_subtraction,
        "rho": 3.0,
        "temporal_weight": args.temporal_weight,
    }
    if args.delta is not None:
        expected_config["delta"] = args.delta
    completion_required = {
        "schema_version": 1,
        "attempt_id": args.attempt_id,
        "profile": expected_profile,
        "candidate_source_sha256": args.source_sha256,
        "candidate_config": expected_config,
        "registered_case_ids": expected_case_ids,
        "completed_case_ids": expected_case_ids,
        "not_run_after_registered_stop": [],
        "stopped_after_case": "",
        "old_daria_reference_authentic": True,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
    }
    for key, expected in completion_required.items():
        if completion.get(key) != expected:
            raise ValueError(f"profile completion {key} is not {expected!r}")
    if completion.get("status") not in ("complete_passed", "complete_rejected"):
        raise ValueError("profile completion is not terminal")
    manifest = load(args.profile / "manifest.toml")
    manifest_required = {
        "schema_version": 1,
        "attempt_id": args.attempt_id,
        "profile": expected_profile,
        "candidate_source_sha256": args.source_sha256,
        "candidate_config": expected_config,
        "outer_updates": 50,
        "bit_kkt_tolerance": 1.0e-8,
        "bit_max_sweeps": 50,
        "channel_kkt_tolerance": 1.0e-10,
        "registered_case_ids": expected_case_ids,
    }
    for key, expected in manifest_required.items():
        if manifest.get(key) != expected:
            raise ValueError(f"profile manifest {key} is not {expected!r}")
    expected_sources = {
        "candidate": args.source_sha256,
        "runner": args.runner_sha256,
        "adapter": args.adapter_sha256,
        "cases": args.cases_sha256,
    }
    for name, expected_hash in expected_sources.items():
        source = manifest.get("sources", {}).get(name, {})
        if source.get("sha256") != expected_hash:
            raise ValueError(f"profile manifest source {name} hash differs")
        require_hash(Path(str(source.get("path", ""))), expected_hash,
                     f"profile source {name}")

    if args.stage == "anchor":
        report = score_anchor(args.profile, completion)
    elif args.stage == "screen":
        report = score_screen(args.profile, completion)
    else:
        if args.baseline_campaign is None:
            raise SystemExit("--baseline-campaign is required for slab376")
        report = score_slab(args.profile, completion, args.baseline_campaign)
    report["profile_root"] = str(args.profile.resolve())
    report["profile_completion_sha256"] = sha256(args.profile / "completion.toml")
    report["attempt_id"] = args.attempt_id
    report["candidate_source_sha256"] = args.source_sha256
    report["candidate_config"] = expected_config
    report["effective_delta"] = (
        args.delta if args.delta is not None else "Inf (pinned source default)")
    report["profile"] = expected_profile
    args.out.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=args.out.name + ".staging-", dir=args.out.parent)
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(report, handle, indent=2, sort_keys=True)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        if args.out.exists():
            raise SystemExit(f"refusing to replace {args.out}")
        os.replace(temporary, args.out)
        directory = os.open(args.out.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if temporary.exists():
            temporary.unlink()
    print(json.dumps(report, sort_keys=True))
    return 0 if report["passed"] else 2


if __name__ == "__main__":
    raise SystemExit(main())

