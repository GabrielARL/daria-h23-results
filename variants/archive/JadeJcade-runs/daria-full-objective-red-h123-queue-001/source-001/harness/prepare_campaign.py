#!/usr/bin/env python3.11
"""Prepare a fresh, authenticated 9,024-case candidate campaign root."""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import tempfile
import tomllib


EXPECTED_CASES = 9024
SCAFFOLD_ATTEMPTS = {
    1: "REBECCA-FAST-FULL-RED-CURVE-001",
    2: "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3: "REBECCA-FAST-FULL-RED-H3-CURVE-001",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def toml_value(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return quote(value)
    if isinstance(value, list):
        return "[" + ", ".join(toml_value(item) for item in value) + "]"
    raise TypeError(f"unsupported TOML value: {type(value)!r}")


def emit_table(lines: list[str], name: str, values: dict) -> None:
    lines.append(f"[{name}]")
    for key, value in values.items():
        lines.append(f"{quote(str(key))} = {toml_value(value)}")
    lines.append("")


def fsync_text(path: Path, text: str) -> None:
    with path.open("x", encoding="utf-8") as handle:
        handle.write(text)
        handle.flush()
        os.fsync(handle.fileno())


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


def parse_config(assignments: list[str]) -> dict[str, float]:
    result: dict[str, float] = {}
    for assignment in assignments:
        if "=" not in assignment:
            raise SystemExit(f"invalid --config {assignment!r}")
        key, raw = (part.strip() for part in assignment.split("=", 1))
        if not key or key in result:
            raise SystemExit(f"invalid or duplicate --config key {key!r}")
        value = float(raw)
        if not (float("-inf") < value < float("inf")):
            raise SystemExit(f"nonfinite --config {key}")
        result[key] = value
    if not result:
        raise SystemExit("at least one --config KEY=VALUE is required")
    return dict(sorted(result.items()))


def pinned_profile(cases: Path, profile: str) -> tuple[list[str], int]:
    registry = load(cases)
    if registry.get("schema_version") != 1:
        raise SystemExit("unsupported pinned cases schema")
    record = registry.get("profiles", {}).get(profile, {})
    case_ids = record.get("case_ids")
    repeats = record.get("repeats")
    if not isinstance(case_ids, list) or not case_ids or not all(
        isinstance(value, str) and value for value in case_ids
    ):
        raise SystemExit(f"pinned {profile} case IDs are invalid")
    if not isinstance(repeats, int) or repeats <= 0:
        raise SystemExit(f"pinned {profile} repeat count is invalid")
    return case_ids, repeats


def verify_manifest_sources(manifest: dict, candidate: Path,
                            source_sha: str, adapter: Path, cases: Path,
                            runner: Path) -> None:
    expected = {
        "candidate": source_sha,
        "adapter": sha256(adapter),
        "cases": sha256(cases),
        "runner": sha256(runner),
    }
    sources = manifest.get("sources", {})
    for name, expected_sha in expected.items():
        record = sources.get(name, {})
        if record.get("sha256") != expected_sha:
            raise SystemExit(f"profile source identity differs for {name}")
        raw_path = record.get("path")
        if not isinstance(raw_path, str):
            raise SystemExit(f"profile source path is absent for {name}")
        path = Path(raw_path).resolve(strict=True)
        if not path.is_file() or sha256(path) != expected_sha:
            raise SystemExit(f"profile source artifact differs for {name}")
        if name == "candidate" and path != candidate:
            raise SystemExit("profile candidate source path differs")


def verify_profile_evidence(root: Path, completion: dict, manifest: dict,
                            expected_ids: list[str], expected_repeats: int,
                            profile: str, attempt: str,
                            hydrophone: int) -> None:
    if completion.get("registered_case_ids") != expected_ids:
        raise SystemExit(f"{profile} registered case IDs differ from pinned cases")
    if completion.get("completed_case_ids") != expected_ids:
        raise SystemExit(f"{profile} did not complete the pinned cases")
    if completion.get("not_run_after_registered_stop"):
        raise SystemExit(f"{profile} stopped before all pinned cases")
    if manifest.get("profile") != profile:
        raise SystemExit(f"{profile} manifest profile differs")
    if manifest.get("registered_case_ids") != expected_ids:
        raise SystemExit(f"{profile} manifest case IDs differ from pinned cases")
    if manifest.get("hydrophone") != hydrophone:
        raise SystemExit(f"{profile} manifest hydrophone differs")
    if completion.get("hydrophone") != hydrophone:
        raise SystemExit(f"{profile} completion hydrophone differs")

    artifact_hashes = completion.get("artifact_sha256")
    receipt_hashes = completion.get("case_receipt_sha256")
    if not isinstance(artifact_hashes, dict) or not artifact_hashes:
        raise SystemExit(f"{profile} artifact hash map is empty")
    if (not isinstance(receipt_hashes, dict) or not receipt_hashes or
            set(receipt_hashes) != set(expected_ids)):
        raise SystemExit(f"{profile} case receipt map is incomplete")
    if "manifest.toml" not in artifact_hashes:
        raise SystemExit(f"{profile} manifest is absent from artifact map")
    mapped_case_ids: set[str] = set()
    root_resolved = root.resolve(strict=True)
    for relative, expected in artifact_hashes.items():
        if not isinstance(relative, str) or not isinstance(expected, str):
            raise SystemExit(f"{profile} artifact map contains an invalid entry")
        artifact = (root / relative).resolve(strict=True)
        if not artifact.is_relative_to(root_resolved) or not artifact.is_file():
            raise SystemExit(f"{profile} artifact escapes its evidence root")
        if sha256(artifact) != expected:
            raise SystemExit(f"{profile} artifact verification failed: {relative}")
        parts = Path(relative).parts
        if len(parts) >= 2 and parts[0] == "cases":
            mapped_case_ids.add(parts[1])
    if mapped_case_ids != set(expected_ids):
        raise SystemExit(f"{profile} artifact case population differs")

    for case_id in expected_ids:
        case_root = root / "cases" / case_id
        receipt_path = case_root / "receipt.toml"
        expected_receipt_sha = receipt_hashes[case_id]
        if not receipt_path.is_file() or sha256(receipt_path) != expected_receipt_sha:
            raise SystemExit(f"{profile} case receipt verification failed: {case_id}")
        relative_receipt = f"cases/{case_id}/receipt.toml"
        if artifact_hashes.get(relative_receipt) != expected_receipt_sha:
            raise SystemExit(f"{profile} top-level receipt hash differs: {case_id}")
        receipt = load(receipt_path)
        required = {
            "status": "complete_passed",
            "attempt_id": attempt,
            "profile": profile,
            "case_id": case_id,
            "repeats": expected_repeats,
            "authenticated_identity": True,
            "old_daria_reference_authentic": True,
            "case_gate_passed": True,
            "truth_scored_only_after_raw_output_durable": True,
        }
        for key, expected in required.items():
            if receipt.get(key) != expected:
                raise SystemExit(
                    f"{profile} case {case_id} receipt {key} is not {expected!r}")
        case_artifacts = receipt.get("artifact_sha256")
        if not isinstance(case_artifacts, dict) or not case_artifacts:
            raise SystemExit(f"{profile} case artifact map is empty: {case_id}")
        for relative, expected in case_artifacts.items():
            artifact = (case_root / relative).resolve(strict=True)
            if not artifact.is_relative_to(case_root.resolve(strict=True)):
                raise SystemExit(f"{profile} case artifact escapes: {case_id}")
            if not artifact.is_file() or sha256(artifact) != expected:
                raise SystemExit(
                    f"{profile} case artifact verification failed: {case_id}/{relative}")
            top_relative = f"cases/{case_id}/{relative}"
            if artifact_hashes.get(top_relative) != expected:
                raise SystemExit(
                    f"{profile} top-level artifact hash differs: {top_relative}")


def verify_screen(screen_root: Path, candidate: Path, source_sha: str,
                  attempt: str, config: dict[str, float], adapter: Path,
                  cases: Path, runner: Path,
                  hydrophone: int,
                  outer_updates: int, bit_kkt_tolerance: float,
                  bit_max_sweeps: int,
                  channel_kkt_tolerance: float) -> dict:
    completion_path = screen_root / "completion.toml"
    manifest_path = screen_root / "manifest.toml"
    completion = load(completion_path)
    manifest = load(manifest_path)
    required = {
        "status": "complete_passed",
        "profile": "screen5",
        "profile_gate_passed": True,
        "campaign_launch_eligible": True,
        "campaign_launch_authorized": True,
        "old_daria_reference_authentic": True,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
    }
    for key, expected in required.items():
        if completion.get(key) != expected:
            raise SystemExit(f"screen completion {key} is not {expected!r}")
    if completion.get("attempt_id") != attempt:
        raise SystemExit("screen attempt ID differs")
    if Path(completion.get("candidate_source", "")).resolve() != candidate:
        raise SystemExit("screen candidate path differs")
    if completion.get("candidate_source_sha256") != source_sha:
        raise SystemExit("screen candidate hash differs")
    if completion.get("candidate_config") != config:
        raise SystemExit("screen candidate Config differs")
    expected_ids, expected_repeats = pinned_profile(cases, "screen5")
    verify_manifest_sources(
        manifest, candidate, source_sha, adapter, cases, runner)
    verify_profile_evidence(
        screen_root, completion, manifest, expected_ids, expected_repeats,
        "screen5", attempt, hydrophone)
    expected_schedule = {
        "outer_updates": outer_updates,
        "bit_kkt_tolerance": bit_kkt_tolerance,
        "bit_max_sweeps": bit_max_sweeps,
        "channel_kkt_tolerance": channel_kkt_tolerance,
    }
    for key, expected in expected_schedule.items():
        if manifest.get(key) != expected:
            raise SystemExit(f"screen schedule {key} differs")
    return {
        "original_path": str(completion_path),
        "sha256": sha256(completion_path),
        "original_root": str(screen_root),
        "campaign_launch_authorized": True,
        "fixed_case_count": len(expected_ids),
    }


def verify_anchor(anchor_root: Path, candidate: Path, source_sha: str,
                  attempt: str, config: dict[str, float], adapter: Path,
                  cases: Path, runner: Path,
                  hydrophone: int,
                  outer_updates: int, bit_kkt_tolerance: float,
                  bit_max_sweeps: int,
                  channel_kkt_tolerance: float) -> dict:
    completion_path = anchor_root / "completion.toml"
    manifest_path = anchor_root / "manifest.toml"
    completion = load(completion_path)
    manifest = load(manifest_path)
    required = {
        "status": "complete_passed",
        "profile": "anchor",
        "profile_gate_passed": True,
        "screen_eligible": True,
        "old_daria_reference_authentic": True,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
    }
    for key, expected in required.items():
        if completion.get(key) != expected:
            raise SystemExit(f"anchor completion {key} is not {expected!r}")
    if completion.get("attempt_id") != attempt:
        raise SystemExit("anchor attempt ID differs")
    if Path(completion.get("candidate_source", "")).resolve() != candidate:
        raise SystemExit("anchor candidate path differs")
    if completion.get("candidate_source_sha256") != source_sha:
        raise SystemExit("anchor candidate hash differs")
    if completion.get("candidate_config") != config:
        raise SystemExit("anchor candidate Config differs")
    expected_ids, expected_repeats = pinned_profile(cases, "anchor")
    verify_manifest_sources(
        manifest, candidate, source_sha, adapter, cases, runner)
    verify_profile_evidence(
        anchor_root, completion, manifest, expected_ids, expected_repeats,
        "anchor", attempt, hydrophone)
    expected_schedule = {
        "outer_updates": outer_updates,
        "bit_kkt_tolerance": bit_kkt_tolerance,
        "bit_max_sweeps": bit_max_sweeps,
        "channel_kkt_tolerance": channel_kkt_tolerance,
    }
    for key, expected in expected_schedule.items():
        if manifest.get(key) != expected:
            raise SystemExit(f"anchor schedule {key} differs")
    return {
        "original_path": str(completion_path),
        "sha256": sha256(completion_path),
        "original_root": str(anchor_root),
        "anchor_gate_passed": True,
        "fixed_case_count": len(expected_ids),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--hydrophone", required=True, type=int, choices=(1, 2, 3))
    parser.add_argument("--cases", required=True, type=Path)
    parser.add_argument("--candidate-source", required=True, type=Path)
    parser.add_argument("--source-sha256", required=True)
    parser.add_argument("--attempt-id", required=True)
    parser.add_argument("--anchor", required=True, type=Path)
    parser.add_argument("--screen", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--config", action="append", default=[])
    parser.add_argument("--outer-updates", type=int, default=50)
    parser.add_argument("--time-limit", type=float, default=60.0)
    parser.add_argument("--bit-kkt-tolerance", type=float, default=1e-8)
    parser.add_argument("--bit-max-sweeps", type=int, default=50)
    parser.add_argument("--channel-kkt-tolerance", type=float, default=1e-10)
    args = parser.parse_args()

    if args.time_limit != 60.0:
        raise SystemExit("registered full campaign time limit is exactly 60 seconds")

    scaffold = args.scaffold.resolve(strict=True)
    cases = args.cases.resolve(strict=True)
    candidate = args.candidate_source.resolve(strict=True)
    anchor = args.anchor.resolve(strict=True)
    screen = args.screen.resolve(strict=True)
    out = args.out.absolute()
    if out.exists():
        raise SystemExit(f"refusing to replace existing campaign: {out}")
    if sha256(candidate) != args.source_sha256:
        raise SystemExit("candidate source hash differs")
    if not args.attempt_id.strip():
        raise SystemExit("attempt ID must not be empty")
    config = parse_config(args.config)
    harness_root = Path(__file__).resolve().parent
    adapter = harness_root / "receiver_adapter.jl"
    worker = harness_root / "run_campaign_worker.jl"
    runner = harness_root / "run_profile.jl"
    registry = load(cases)
    if registry.get("schema_version") != 1:
        raise SystemExit("unsupported cases registry schema")
    if registry.get("hydrophone") != args.hydrophone:
        raise SystemExit("cases registry hydrophone differs")
    anchor_record = verify_anchor(
        anchor, candidate, args.source_sha256, args.attempt_id, config, adapter,
        cases, runner, args.hydrophone,
        args.outer_updates, args.bit_kkt_tolerance, args.bit_max_sweeps,
        args.channel_kkt_tolerance)
    screen_record = verify_screen(
        screen, candidate, args.source_sha256, args.attempt_id, config, adapter,
        cases, runner, args.hydrophone,
        args.outer_updates, args.bit_kkt_tolerance, args.bit_max_sweeps,
        args.channel_kkt_tolerance)

    scaffold_manifest = scaffold / "campaign.toml"
    scaffold_record = load(scaffold_manifest)
    if scaffold_record.get("attempt_id") != SCAFFOLD_ATTEMPTS[args.hydrophone]:
        raise SystemExit("unexpected reconstruction scaffold for hydrophone")
    if scaffold_record.get("population", {}).get("hydrophone") != args.hydrophone:
        raise SystemExit("scaffold hydrophone differs")
    reference = scaffold / scaffold_record["paths"]["reference_index"]
    if sha256(reference) != scaffold_record["provenance"]["reference_index_sha256"]:
        raise SystemExit("scaffold reference index changed")

    snapshot_final = out / "source-snapshot"
    frozen_candidate = snapshot_final / "candidate.jl"
    frozen_worker = snapshot_final / "run_campaign_worker.jl"
    frozen_runner = snapshot_final / "run_profile.jl"
    frozen_adapter = snapshot_final / "receiver_adapter.jl"
    frozen_cases = snapshot_final / "cases.toml"
    frozen_prepare = snapshot_final / "prepare_campaign.py"
    anchor_record["path"] = str(snapshot_final / "anchor-completion.toml")
    screen_record["path"] = str(snapshot_final / "screen-completion.toml")

    lines = [
        "schema_version = 1",
        f"attempt_id = {quote(args.attempt_id)}",
        'status = "prepared"',
        'prepared_utc = "' + __import__("datetime").datetime.now(
            __import__("datetime").timezone.utc).isoformat() + '"',
        "",
    ]
    emit_table(lines, "candidate", {
        "path": str(frozen_candidate),
        "sha256": args.source_sha256,
        "outer_updates": args.outer_updates,
        "time_limit_seconds": args.time_limit,
        "bit_kkt_tolerance": args.bit_kkt_tolerance,
        "bit_max_sweeps": args.bit_max_sweeps,
        "channel_kkt_tolerance": args.channel_kkt_tolerance,
    })
    emit_table(lines, "candidate.config", config)
    emit_table(lines, "scaffold", {
        "path": str(scaffold),
        "campaign_toml_sha256": sha256(scaffold_manifest),
        "frozen_lock_sha256": scaffold_record["provenance"]["frozen_lock_sha256"],
        "reference_index_sha256": sha256(reference),
    })
    emit_table(lines, "anchor", anchor_record)
    emit_table(lines, "screen", screen_record)
    emit_table(lines, "gate_scope", {
        "hydrophone": args.hydrophone,
        "fresh_hydrophone_specific_anchor": True,
        "fresh_hydrophone_specific_screen": True,
        "cross_hydrophone_gate_reuse": False,
    })
    harness_record = {
        "campaign_worker": str(frozen_worker),
        "campaign_worker_sha256": sha256(worker),
        "profile_runner": str(frozen_runner),
        "profile_runner_sha256": sha256(runner),
        "adapter": str(frozen_adapter),
        "adapter_sha256": sha256(adapter),
        "cases": str(frozen_cases),
        "cases_sha256": sha256(cases),
        "prepare_campaign": str(frozen_prepare),
        "prepare_campaign_sha256": sha256(Path(__file__).resolve()),
    }
    for optional in ("campaign_controller.py", "campaign_aggregate.py"):
        source = harness_root / optional
        if source.is_file():
            stem = optional.removesuffix(".py")
            harness_record[stem] = str(snapshot_final / optional)
            harness_record[stem + "_sha256"] = sha256(source)
    emit_table(lines, "harness", harness_record)
    emit_table(lines, "population", {
        "expected_cases": EXPECTED_CASES,
        "expected_cells": 192,
        "hydrophone": args.hydrophone,
        "configurations": ["n1024-p025", "n1024-p05", "n1024-p15"],
        "captures": [1, 2, 3, 4],
        "snr_db": [float(value) for value in range(0, 31, 2)],
        "frames": list(range(1, 48)),
    })
    emit_table(lines, "execution", {
        "initial_workers": 1,
        "maximum_workers": 1,
        "threads_per_worker": 1,
        "second_worker_min_available_mib": 65536,
        "cases_per_chunk": 188,
        "expected_chunks": 48,
        "chunks_per_pilot_capture": 4,
        "atomic_per_case": True,
        "restart_by_chunk": True,
        "crc_filters_ber": False,
    })
    emit_table(lines, "full_performance_gate", {
        "all_cases_required": EXPECTED_CASES,
        "candidate_total_errors_must_not_exceed_old": True,
        "candidate_strict_successes_must_not_be_below_old": True,
        "cell_error_multiplier_numerator": 105,
        "cell_error_multiplier_denominator": 100,
        "old_zero_cell_must_remain_zero": True,
        "screen_pass_is_not_full_performance": True,
    })

    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=out.name + ".staging-", dir=out.parent))
    try:
        for name in ("cases", "chunks", "logs"):
            (staging / name).mkdir()
        snapshot = staging / "source-snapshot"
        snapshot.mkdir()
        copies = {
            candidate: snapshot / "candidate.jl",
            worker: snapshot / "run_campaign_worker.jl",
            runner: snapshot / "run_profile.jl",
            adapter: snapshot / "receiver_adapter.jl",
            cases: snapshot / "cases.toml",
            Path(__file__).resolve(): snapshot / "prepare_campaign.py",
            Path(anchor_record["original_path"]): snapshot / "anchor-completion.toml",
            Path(screen_record["original_path"]): snapshot / "screen-completion.toml",
        }
        for source, destination in copies.items():
            shutil.copy2(source, destination)
            if sha256(source) != sha256(destination):
                raise SystemExit(f"source snapshot copy changed: {source}")
            destination.chmod(0o444)
            fsync_file(destination)
        for optional in ("campaign_controller.py", "campaign_aggregate.py"):
            source = harness_root / optional
            if source.is_file():
                destination = snapshot / optional
                shutil.copy2(source, destination)
                if sha256(source) != sha256(destination):
                    raise SystemExit(f"source snapshot copy changed: {source}")
                destination.chmod(0o444)
                fsync_file(destination)
        expected_snapshot_hashes = {
            "candidate.jl": args.source_sha256,
            "run_campaign_worker.jl": harness_record["campaign_worker_sha256"],
            "run_profile.jl": harness_record["profile_runner_sha256"],
            "receiver_adapter.jl": harness_record["adapter_sha256"],
            "cases.toml": harness_record["cases_sha256"],
            "prepare_campaign.py": harness_record["prepare_campaign_sha256"],
            "anchor-completion.toml": anchor_record["sha256"],
            "screen-completion.toml": screen_record["sha256"],
        }
        for optional in ("campaign_controller", "campaign_aggregate"):
            if optional + "_sha256" in harness_record:
                expected_snapshot_hashes[optional + ".py"] = harness_record[
                    optional + "_sha256"]
        for relative, expected in expected_snapshot_hashes.items():
            if sha256(snapshot / relative) != expected:
                raise SystemExit(
                    f"source changed while preparing snapshot: {relative}")
        campaign_manifest = staging / "campaign.toml"
        fsync_text(campaign_manifest, "\n".join(lines))
        campaign_manifest.chmod(0o444)
        fsync_file(campaign_manifest)
        for directory in (
            snapshot,
            staging / "cases",
            staging / "chunks",
            staging / "logs",
            staging,
        ):
            fsync_directory(directory)
        os.replace(staging, out)
        parent_descriptor = os.open(out.parent, os.O_RDONLY)
        try:
            os.fsync(parent_descriptor)
        finally:
            os.close(parent_descriptor)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    print(f"prepared authenticated campaign: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
