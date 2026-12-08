#!/usr/bin/env python3.11
"""Freeze one integrity-qualified simplification into a full campaign."""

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


SNAPSHOT_FILES = (
    "candidate.jl",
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


def load_toml(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def load_json(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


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
        encoded = ("[" + ", ".join(scalar(item) for item in value) + "]"
                   if isinstance(value, list) else scalar(value))
        lines.append(f"{quote(key)} = {encoded}")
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


def verify_final_aggregation(campaign: Path) -> tuple[Path, str]:
    completion_path = campaign / "aggregation" / "final" / "completion.json"
    completion = load_json(completion_path)
    if completion.get("status") not in ("complete_passed", "complete_failed"):
        raise SystemExit("baseline final aggregation is not terminal")
    for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json"):
        path = completion_path.parent / name
        expected = completion.get("artifact_sha256", {}).get(name)
        if expected != sha256(path):
            raise SystemExit(f"baseline final aggregation hash differs: {name}")
    return completion_path, sha256(completion_path)


def expected_config(beta: float, expected_variance: float,
                    temporal: float, delta: float | None,
                    frequency: float, noise_subtraction: float) -> dict[str, float]:
    config = {
        "beta": beta,
        "expected_variance_weight": expected_variance,
        "frequency_weight": frequency,
        "lambda": 4.0,
        "noise_subtraction": noise_subtraction,
        "rho": 3.0,
        "temporal_weight": temporal,
    }
    if delta is not None:
        config["delta"] = delta
    return config


def verify_stage(variant: Path, stage: str, profile: str, attempt: str,
                 source_sha: str, config: dict[str, float],
                 require_pass: bool) -> dict[str, Any]:
    score_path = variant / f"{stage}-score.json"
    profile_root = variant / profile
    completion_path = profile_root / "completion.toml"
    score = load_json(score_path)
    completion = load_toml(completion_path)
    required_score = {
        "attempt_id": attempt,
        "candidate_source_sha256": source_sha,
        "candidate_config": config,
        "profile": profile,
        "profile_root": str(profile_root.resolve()),
        "profile_completion_sha256": sha256(completion_path),
    }
    for key, expected in required_score.items():
        if score.get(key) != expected:
            raise SystemExit(f"{stage} score {key} differs")
    score_passed = score.get("passed")
    if not isinstance(score_passed, bool):
        raise SystemExit(f"{stage} score passed is not Boolean")
    if require_pass and not score_passed:
        raise SystemExit(f"{stage} integrity score did not pass")
    required_completion = {
        "attempt_id": attempt,
        "profile": profile,
        "candidate_source_sha256": source_sha,
        "candidate_config": config,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
        "old_daria_reference_authentic": True,
    }
    for key, expected in required_completion.items():
        if completion.get(key) != expected:
            raise SystemExit(f"{stage} completion {key} differs")
    if completion.get("status") not in ("complete_passed", "complete_rejected"):
        raise SystemExit(f"{stage} completion is not terminal")
    return {
        "score_path": score_path,
        "score_sha256": sha256(score_path),
        "completion_path": completion_path,
        "completion_sha256": sha256(completion_path),
        "score_passed": score_passed,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline-campaign", required=True, type=Path)
    parser.add_argument("--variant-root", required=True, type=Path)
    parser.add_argument("--attempt-id", required=True)
    parser.add_argument("--source-sha256", required=True)
    parser.add_argument("--beta", required=True, type=float)
    parser.add_argument("--expected-variance-weight", required=True, type=float)
    parser.add_argument("--temporal-weight", required=True, type=float)
    parser.add_argument(
        "--delta", type=float,
        help="explicit finite delta; omit to use the pinned source default Inf")
    parser.add_argument("--frequency-weight", required=True, type=float)
    parser.add_argument("--noise-subtraction", required=True, type=float)
    parser.add_argument("--experiment-card", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    baseline = args.baseline_campaign.resolve(strict=True)
    variant = args.variant_root.resolve(strict=True)
    card = args.experiment_card.resolve(strict=True)
    out = args.out.absolute()
    if out.exists():
        raise SystemExit(f"refusing to replace existing campaign: {out}")
    if not args.attempt_id.strip():
        raise SystemExit("attempt ID is empty")

    baseline_completion, baseline_completion_sha = verify_final_aggregation(baseline)
    baseline_manifest = load_toml(baseline / "campaign.toml")
    baseline_snapshot = baseline / "source-snapshot"
    source = baseline_snapshot / "candidate.jl"
    if sha256(source) != args.source_sha256:
        raise SystemExit("frozen candidate source hash differs")
    config = expected_config(
        args.beta, args.expected_variance_weight, args.temporal_weight,
        args.delta, args.frequency_weight, args.noise_subtraction)

    stages = {
        "anchor": verify_stage(
            variant, "anchor", "ablation_anchor", args.attempt_id,
            args.source_sha256, config, True),
        "screen": verify_stage(
            variant, "screen", "ablation_screen", args.attempt_id,
            args.source_sha256, config, True),
        "slab376": verify_stage(
            variant, "slab376", "ablation_slab376", args.attempt_id,
            args.source_sha256, config, False),
    }

    harness = baseline_manifest["harness"]
    expected_snapshot_hashes = {
        "candidate.jl": baseline_manifest["candidate"]["sha256"],
        "run_campaign_worker.jl": harness["campaign_worker_sha256"],
        "run_profile.jl": harness["profile_runner_sha256"],
        "receiver_adapter.jl": harness["adapter_sha256"],
        "cases.toml": harness["cases_sha256"],
        "campaign_controller.py": harness["campaign_controller_sha256"],
        "campaign_aggregate.py": harness["campaign_aggregate_sha256"],
    }
    for name, expected in expected_snapshot_hashes.items():
        if sha256(baseline_snapshot / name) != expected:
            raise SystemExit(f"baseline source snapshot differs: {name}")

    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=out.name + ".staging-", dir=out.parent))
    try:
        for name in ("cases", "chunks", "logs"):
            (staging / name).mkdir()
        snapshot = staging / "source-snapshot"
        snapshot.mkdir()

        for name in SNAPSHOT_FILES:
            destination = snapshot / name
            shutil.copy2(baseline_snapshot / name, destination)
            if sha256(destination) != expected_snapshot_hashes[name]:
                raise SystemExit(f"snapshot copy differs: {name}")

        prepare_destination = snapshot / "prepare_campaign.py"
        shutil.copy2(Path(__file__).resolve(), prepare_destination)
        evidence_sources = {
            "ablation-anchor-completion.toml": stages["anchor"]["completion_path"],
            "ablation-screen-completion.toml": stages["screen"]["completion_path"],
            "ablation-slab-completion.toml": stages["slab376"]["completion_path"],
            "anchor-score.json": stages["anchor"]["score_path"],
            "screen-score.json": stages["screen"]["score_path"],
            "slab-score.json": stages["slab376"]["score_path"],
            "experiment-card.md": card,
            "baseline-completion.json": baseline_completion,
        }
        for name, source_path in evidence_sources.items():
            shutil.copy2(source_path, snapshot / name)
            if sha256(source_path) != sha256(snapshot / name):
                raise SystemExit(f"evidence copy differs: {name}")

        authorization = {
            "schema_version": 1,
            "status": "full_campaign_authorized",
            "authorization_basis": (
                "authenticated integrity anchor and five-case screen plus a "
                "complete paired 376-case diagnostic; slab performance does "
                "not control full-population eligibility"
            ),
            "selected_attempt_id": args.attempt_id,
            "selected_config": config,
            "effective_delta": (
                args.delta if args.delta is not None else
                "Inf (pinned source default)"),
            "selection_precedence": [
                "DARIA-SIMP-TWO-TERM-001",
                "DARIA-SIMP-BETA-ONLY-001",
                "DARIA-SIMP-TEMPORAL-ONLY-001",
                "DARIA-SIMP-QUADRATIC-CORE-001",
                "DARIA-SIMP-FREQ-EV-001",
                "DARIA-SIMP-FREQ-001",
                "DARIA-SIMP-EV-001",
            ],
            "candidate_source_sha256": args.source_sha256,
            "runner_sha256": expected_snapshot_hashes["run_profile.jl"],
            "adapter_sha256": expected_snapshot_hashes["receiver_adapter.jl"],
            "full_cases_sha256": expected_snapshot_hashes["cases.toml"],
            "experiment_card_sha256": sha256(card),
            "baseline_completion_sha256": baseline_completion_sha,
            "anchor_score_sha256": stages["anchor"]["score_sha256"],
            "screen_score_sha256": stages["screen"]["score_sha256"],
            "slab_score_sha256": stages["slab376"]["score_sha256"],
            "anchor_completion_sha256": stages["anchor"]["completion_sha256"],
            "screen_completion_sha256": stages["screen"]["completion_sha256"],
            "slab_completion_sha256": stages["slab376"]["completion_sha256"],
            "slab_within_five_percent": stages["slab376"]["score_passed"],
            "slab_performance_diagnostic_only": True,
            "paired_error_multiplier_numerator": 105,
            "paired_error_multiplier_denominator": 100,
            "selection_performance_gate": (
                "aggregate candidate payload errors no greater than 1.05 times "
                "both the current baseline and old DARIA"),
            "legacy_full_performance_gate_is_diagnostic": True,
        }
        authorization_path = snapshot / "full-launch-authorization.json"
        with authorization_path.open("x", encoding="utf-8") as handle:
            json.dump(authorization, handle, indent=2, sort_keys=True)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        authorization_sha = sha256(authorization_path)

        for path in snapshot.iterdir():
            path.chmod(0o444)
            fsync_file(path)

        candidate = baseline_manifest["candidate"]
        scaffold = baseline_manifest["scaffold"]
        lines = [
            "schema_version = 1",
            f"attempt_id = {quote(args.attempt_id)}",
            'status = "prepared"',
            f'prepared_utc = "{datetime.now(timezone.utc).isoformat()}"',
            "",
        ]
        emit_table(lines, "candidate", {
            "path": str(out / "source-snapshot" / "candidate.jl"),
            "sha256": args.source_sha256,
            "outer_updates": int(candidate["outer_updates"]),
            "time_limit_seconds": float(candidate["time_limit_seconds"]),
            "bit_kkt_tolerance": float(candidate["bit_kkt_tolerance"]),
            "bit_max_sweeps": int(candidate["bit_max_sweeps"]),
            "channel_kkt_tolerance": float(candidate["channel_kkt_tolerance"]),
        })
        emit_table(lines, "candidate.config", config)
        emit_table(lines, "scaffold", dict(scaffold))
        emit_table(lines, "anchor", {
            "original_path": str(stages["anchor"]["score_path"]),
            "original_root": str(variant / "ablation_anchor"),
            "sha256": stages["anchor"]["score_sha256"],
            "path": str(out / "source-snapshot" / "anchor-score.json"),
            "anchor_gate_passed": True,
            "integrity_gate_passed": True,
            "authorization_basis": (
                "authenticated deterministic integrity check; payload errors "
                "and syndrome are diagnostics"),
            "fixed_case_count": 1,
        })
        emit_table(lines, "screen", {
            "original_path": str(stages["slab376"]["score_path"]),
            "original_root": str(variant / "ablation_slab376"),
            "sha256": authorization_sha,
            "path": str(out / "source-snapshot" /
                        "full-launch-authorization.json"),
            "campaign_launch_authorized": True,
            "integrity_gate_passed": True,
            "slab_within_five_percent": stages["slab376"]["score_passed"],
            "slab_performance_diagnostic_only": True,
            "authorization_basis": (
                "integrity anchor and screen plus a complete paired 376-case "
                "diagnostic; slab performance does not control full-population "
                "eligibility"),
            "fixed_case_count": 376,
        })
        prepare_sha = sha256(Path(__file__).resolve())
        emit_table(lines, "harness", {
            "campaign_worker": str(out / "source-snapshot" / "run_campaign_worker.jl"),
            "campaign_worker_sha256": expected_snapshot_hashes["run_campaign_worker.jl"],
            "profile_runner": str(out / "source-snapshot" / "run_profile.jl"),
            "profile_runner_sha256": expected_snapshot_hashes["run_profile.jl"],
            "adapter": str(out / "source-snapshot" / "receiver_adapter.jl"),
            "adapter_sha256": expected_snapshot_hashes["receiver_adapter.jl"],
            "cases": str(out / "source-snapshot" / "cases.toml"),
            "cases_sha256": expected_snapshot_hashes["cases.toml"],
            "prepare_campaign": str(out / "source-snapshot" / "prepare_campaign.py"),
            "prepare_campaign_sha256": prepare_sha,
            "campaign_controller": str(out / "source-snapshot" / "campaign_controller.py"),
            "campaign_controller_sha256": expected_snapshot_hashes["campaign_controller.py"],
            "campaign_aggregate": str(out / "source-snapshot" / "campaign_aggregate.py"),
            "campaign_aggregate_sha256": expected_snapshot_hashes["campaign_aggregate.py"],
        })
        for name in ("population", "execution", "full_performance_gate"):
            emit_table(lines, name, dict(baseline_manifest[name]))
        emit_table(lines, "simplification_ablation", {
            "selected_attempt_id": args.attempt_id,
            "effective_delta": (
                args.delta if args.delta is not None else
                "Inf (pinned source default)"),
            "baseline_campaign": str(baseline),
            "baseline_completion_sha256": baseline_completion_sha,
            "experiment_card_sha256": sha256(card),
            "anchor_score_sha256": stages["anchor"]["score_sha256"],
            "screen_score_sha256": stages["screen"]["score_sha256"],
            "slab_score_sha256": stages["slab376"]["score_sha256"],
            "slab_within_five_percent": stages["slab376"]["score_passed"],
            "slab_performance_diagnostic_only": True,
            "full_launch_authorization_sha256": authorization_sha,
            "paired_error_multiplier_numerator": 105,
            "paired_error_multiplier_denominator": 100,
            "selection_performance_gate": (
                "aggregate candidate payload errors no greater than 1.05 times "
                "both the current baseline and old DARIA"),
            "legacy_full_performance_gate_is_diagnostic": True,
        })

        campaign_toml = staging / "campaign.toml"
        with campaign_toml.open("x", encoding="utf-8") as handle:
            handle.write("\n".join(lines))
            handle.flush()
            os.fsync(handle.fileno())
        campaign_toml.chmod(0o444)
        fsync_file(campaign_toml)
        for directory in (
            snapshot, staging / "cases", staging / "chunks",
            staging / "logs", staging,
        ):
            fsync_directory(directory)
        os.replace(staging, out)
        fsync_directory(out.parent)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise

    print(f"prepared selected simplification campaign: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
