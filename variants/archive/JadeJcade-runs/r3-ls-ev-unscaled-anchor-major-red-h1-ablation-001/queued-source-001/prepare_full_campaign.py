#!/usr/bin/env python3.11
"""Freeze the integrity-qualified exact objective into a 9,024-case campaign."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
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
HARNESS_FILES = (
    "run_campaign_worker.jl",
    "run_profile.jl",
    "receiver_adapter.jl",
    "cases.toml",
    "campaign_controller.py",
    "campaign_aggregate.py",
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


def verify_final_aggregation(campaign: Path) -> tuple[Path, str]:
    completion_path = campaign / "aggregation" / "final" / "completion.json"
    completion = load_json(completion_path)
    if completion.get("status") not in ("complete_passed", "complete_failed"):
        raise SystemExit("baseline final aggregation is not terminal")
    for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json"):
        expected = completion.get("artifact_sha256", {}).get(name)
        if expected != sha256(completion_path.parent / name):
            raise SystemExit(f"baseline final aggregation hash differs: {name}")
    return completion_path, sha256(completion_path)


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def scalar(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return quote(value)
    raise TypeError(f"unsupported TOML scalar: {type(value)}")


def emit_table(lines: list[str], name: str, values: dict[str, Any]) -> None:
    lines.append(f"[{name}]")
    for key, value in values.items():
        encoded = (
            "[" + ", ".join(scalar(item) for item in value) + "]"
            if isinstance(value, list) else scalar(value)
        )
        lines.append(f"{quote(str(key))} = {encoded}")
    lines.append("")


def fsync_file(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def copy_checked(source: Path, destination: Path) -> None:
    shutil.copy2(source, destination)
    if sha256(source) != sha256(destination):
        raise RuntimeError(f"snapshot copy differs: {source}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline-campaign", required=True, type=Path)
    parser.add_argument("--anchor-root", required=True, type=Path)
    parser.add_argument("--anchor-score", required=True, type=Path)
    parser.add_argument("--queue-root", required=True, type=Path)
    parser.add_argument("--candidate", required=True, type=Path)
    parser.add_argument("--candidate-sha256", required=True)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    baseline = args.baseline_campaign.resolve(strict=True)
    anchor_root = args.anchor_root.resolve(strict=True)
    anchor_score_path = args.anchor_score.resolve(strict=True)
    queue_root = args.queue_root.resolve(strict=True)
    candidate = args.candidate.resolve(strict=True)
    out = args.out.absolute()
    if out.exists():
        raise SystemExit(f"refusing to replace existing campaign: {out}")
    if sha256(candidate) != args.candidate_sha256:
        raise SystemExit("candidate source differs from the registered SHA-256")

    baseline_completion, baseline_completion_sha = verify_final_aggregation(baseline)
    baseline_manifest = load_toml(baseline / "campaign.toml")
    baseline_snapshot = baseline / "source-snapshot"
    queue_harness = queue_root / "harness"
    anchor_score = load_json(anchor_score_path)
    required_anchor = {
        "passed": True,
        "attempt_id": ATTEMPT_ID,
        "profile": "dedicated_anchor",
        "profile_root": str(anchor_root),
        "candidate_source_sha256": args.candidate_sha256,
        "candidate_config": CONFIG,
        "deterministic_word": True,
        "deterministic_payload": True,
    }
    for key, expected in required_anchor.items():
        if anchor_score.get(key) != expected:
            raise SystemExit(f"anchor score {key} differs")
    anchor_completion = anchor_root / "completion.toml"
    if anchor_score.get("profile_completion_sha256") != sha256(anchor_completion):
        raise SystemExit("anchor score does not authenticate its completion")

    harness = baseline_manifest["harness"]
    expected_hashes = {
        "run_campaign_worker.jl": harness["campaign_worker_sha256"],
        "run_profile.jl": harness["profile_runner_sha256"],
        "receiver_adapter.jl": harness["adapter_sha256"],
        "cases.toml": harness["cases_sha256"],
        "campaign_controller.py": harness["campaign_controller_sha256"],
        "campaign_aggregate.py": harness["campaign_aggregate_sha256"],
    }
    for name, expected in expected_hashes.items():
        if sha256(baseline_snapshot / name) != expected:
            raise SystemExit(f"baseline harness snapshot differs: {name}")
        if sha256(queue_harness / name) != expected:
            raise SystemExit(f"queued frozen harness differs: {name}")

    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=out.name + ".staging-", dir=out.parent))
    try:
        for name in ("cases", "chunks", "logs"):
            (staging / name).mkdir()
        snapshot = staging / "source-snapshot"
        snapshot.mkdir()
        for name in HARNESS_FILES:
            copy_checked(queue_harness / name, snapshot / name)
        copy_checked(candidate, snapshot / "candidate.jl")
        copy_checked(Path(__file__).resolve(), snapshot / "prepare_campaign.py")
        evidence = {
            "anchor-completion.toml": anchor_completion,
            "anchor-score.json": anchor_score_path,
            "experiment-card.md": queue_root /
                "work/daria-minimal-search-20261201/exact_ev_unscaled_anchor/EXPERIMENT_CARD.md",
            "scientific-validation.json": queue_root / "scientific-validation.json",
            "queue-manifest.json": queue_root / "queue-manifest.json",
            "baseline-completion.json": baseline_completion,
        }
        for name, source in evidence.items():
            copy_checked(source, snapshot / name)

        authorization = {
            "schema_version": 1,
            "status": "full_campaign_authorized",
            "authorization_basis": (
                "authenticated two-repeat integrity anchor; anchor payload errors "
                "and syndrome are diagnostics"
            ),
            "attempt_id": ATTEMPT_ID,
            "candidate_source_sha256": args.candidate_sha256,
            "candidate_config": CONFIG,
            "effective_delta": "Inf (candidate default)",
            "anchor_score_sha256": sha256(anchor_score_path),
            "anchor_completion_sha256": sha256(anchor_completion),
            "queue_manifest_sha256": sha256(queue_root / "queue-manifest.json"),
            "scientific_validation_sha256": sha256(
                queue_root / "scientific-validation.json"
            ),
            "baseline_completion_sha256": baseline_completion_sha,
            "full_cases": 9024,
            "paired_error_multiplier_numerator": 105,
            "paired_error_multiplier_denominator": 100,
            "selection_gate": (
                "aggregate candidate payload errors no greater than 1.05 times "
                "both current full-objective DARIA and historical old DARIA"
            ),
        }
        authorization_path = snapshot / "full-launch-authorization.json"
        with authorization_path.open("x", encoding="utf-8") as handle:
            json.dump(authorization, handle, indent=2, sort_keys=True)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())

        for path in snapshot.iterdir():
            path.chmod(0o444)
            fsync_file(path)

        base_candidate = baseline_manifest["candidate"]
        lines = [
            "schema_version = 1",
            f"attempt_id = {quote(ATTEMPT_ID)}",
            'status = "prepared"',
            f'prepared_utc = "{datetime.now(timezone.utc).isoformat()}"',
            "",
        ]
        emit_table(lines, "candidate", {
            "path": str(out / "source-snapshot" / "candidate.jl"),
            "sha256": args.candidate_sha256,
            "outer_updates": int(base_candidate["outer_updates"]),
            "time_limit_seconds": float(base_candidate["time_limit_seconds"]),
            "bit_kkt_tolerance": float(base_candidate["bit_kkt_tolerance"]),
            "bit_max_sweeps": int(base_candidate["bit_max_sweeps"]),
            "channel_kkt_tolerance": float(base_candidate["channel_kkt_tolerance"]),
        })
        emit_table(lines, "candidate.config", CONFIG)
        emit_table(lines, "scaffold", dict(baseline_manifest["scaffold"]))
        emit_table(lines, "anchor", {
            "original_path": str(anchor_score_path),
            "original_root": str(anchor_root),
            "sha256": sha256(snapshot / "anchor-score.json"),
            "path": str(out / "source-snapshot" / "anchor-score.json"),
            "anchor_gate_passed": True,
            "fixed_case_count": 1,
        })
        emit_table(lines, "screen", {
            "original_path": str(anchor_score_path),
            "original_root": str(anchor_root),
            "sha256": sha256(authorization_path),
            "path": str(out / "source-snapshot" / "full-launch-authorization.json"),
            "campaign_launch_authorized": True,
            "fixed_case_count": 1,
            "authorization_basis": "sole two-repeat integrity anchor",
        })
        prepare_sha = sha256(Path(__file__).resolve())
        emit_table(lines, "harness", {
            "campaign_worker": str(out / "source-snapshot" / "run_campaign_worker.jl"),
            "campaign_worker_sha256": expected_hashes["run_campaign_worker.jl"],
            "profile_runner": str(out / "source-snapshot" / "run_profile.jl"),
            "profile_runner_sha256": expected_hashes["run_profile.jl"],
            "adapter": str(out / "source-snapshot" / "receiver_adapter.jl"),
            "adapter_sha256": expected_hashes["receiver_adapter.jl"],
            "cases": str(out / "source-snapshot" / "cases.toml"),
            "cases_sha256": expected_hashes["cases.toml"],
            "prepare_campaign": str(out / "source-snapshot" / "prepare_campaign.py"),
            "prepare_campaign_sha256": prepare_sha,
            "campaign_controller": str(out / "source-snapshot" / "campaign_controller.py"),
            "campaign_controller_sha256": expected_hashes["campaign_controller.py"],
            "campaign_aggregate": str(out / "source-snapshot" / "campaign_aggregate.py"),
            "campaign_aggregate_sha256": expected_hashes["campaign_aggregate.py"],
        })
        for name in ("population", "execution", "full_performance_gate"):
            emit_table(lines, name, dict(baseline_manifest[name]))
        emit_table(lines, "dedicated_ablation", {
            "baseline_campaign": str(baseline),
            "baseline_completion_sha256": baseline_completion_sha,
            "candidate_scientific_objective": (
                "expected residual energy divided by v_s plus 4 times the "
                "unscaled full-array Frobenius anchor"
            ),
            "effective_delta": "Inf (candidate default)",
            "sole_integrity_gate": "two-repeat p05-snr30-red1-h1-f23 anchor",
            "anchor_score_sha256": sha256(anchor_score_path),
            "queue_manifest_sha256": sha256(queue_root / "queue-manifest.json"),
            "full_launch_authorization_sha256": sha256(authorization_path),
            "paired_error_multiplier_numerator": 105,
            "paired_error_multiplier_denominator": 100,
            "selection_gate": (
                "aggregate candidate payload errors no greater than 1.05 times "
                "both current baseline and old DARIA"
            ),
        })

        campaign_toml = staging / "campaign.toml"
        with campaign_toml.open("x", encoding="utf-8") as handle:
            handle.write("\n".join(lines))
            handle.flush()
            os.fsync(handle.fileno())
        campaign_toml.chmod(0o444)
        fsync_file(campaign_toml)
        for directory in (
            snapshot, staging / "cases", staging / "chunks", staging / "logs", staging,
        ):
            fsync_directory(directory)
        os.replace(staging, out)
        fsync_directory(out.parent)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise

    print(f"prepared dedicated full campaign: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
