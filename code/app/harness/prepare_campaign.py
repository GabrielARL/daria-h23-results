#!/usr/bin/env python3.11
"""Prepare a fresh, authenticated 9,024-case candidate campaign root."""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import stat
import tempfile
import tomllib


EXPECTED_CASES = 9024
EXPECTED_CELLS = 192
EXPECTED_CONFIGURATIONS = ["n1024-p025", "n1024-p05", "n1024-p15"]
EXPECTED_CAPTURES = [1, 2, 3, 4]
EXPECTED_SNRS = [float(value) for value in range(0, 31, 2)]
EXPECTED_FRAMES = list(range(1, 48))
REGISTERED_CONFIG_KEYS = {
    "beta",
    "expected_variance_weight",
    "frequency_weight",
    "lambda",
    "noise_subtraction",
    "rho",
    "temporal_weight",
}
SCAFFOLD_ATTEMPTS = {
    2: "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3: "REBECCA-FAST-FULL-RED-H3-CURVE-001",
}
SCAFFOLD_PINS = {
    2: {
        "path": (
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h2-curve-001-a1"
        ),
        "campaign_toml_sha256": (
            "a91d9b80f4c229d63e41f5a546662b42998e90e8092e6ac66c3679f12cea096b"
        ),
        "frozen_lock_sha256": (
            "ffb0ddab69e2531ef85fcfe0f87c71498c21e1c78f6c3d2c2b7cd087d083eda7"
        ),
        "reference_index_sha256": (
            "7d07642bfd183a2a47ace028f329a76d16db55611303fc6c599ea7bd966a9a89"
        ),
        "reference_receipt_sha256": (
            "595e5beadc802569fedce29313fc2f64bfb6e86ba39e209ec6e0ad939bd227ec"
        ),
        "cases_sha256": (
            "c6a11ddfcb6dbd0a61a102c79ed99f8d855835636bf238980a4012b739576d50"
        ),
        "old_total_errors": 546_477,
        "old_strict_successes": 4_546,
        "old_zero_error_cells": 63,
    },
    3: {
        "path": (
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h3-curve-001-a1"
        ),
        "campaign_toml_sha256": (
            "5de850e4da65a0f84fb82064bb6e54c88d532c7b3b4b795b0e1f6b1043d6f035"
        ),
        "frozen_lock_sha256": (
            "6dca93832eb3cc195e670d0226bc79d7f5809779f100541c7c1d11f05c93afc0"
        ),
        "reference_index_sha256": (
            "56a0352965ed6a6f4c2f1792b4058ff3c671357de542651143f3522d82ce623d"
        ),
        "reference_receipt_sha256": (
            "3123decf2a3f883e678c34cbe6536ecaf76e3d8bc8ee5c6da581f9796aa2e39e"
        ),
        "cases_sha256": (
            "69a6f71370cade3b5910a38de2fceb8a84f57204f4bb7794c75dba5c8a289752"
        ),
        "old_total_errors": 417_467,
        "old_strict_successes": 5_637,
        "old_zero_error_cells": 89,
    },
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
    # Windows' _commit(), which backs os.fsync(), requires a writable file
    # descriptor.  Snapshot files are deliberately made read-only before this
    # final durability barrier, so temporarily expose the owner-write bit and
    # restore the original mode after committing the file.
    original_mode = path.stat().st_mode
    restore_mode = os.name == "nt" and not (original_mode & stat.S_IWRITE)
    if restore_mode:
        path.chmod(original_mode | stat.S_IWRITE)
    descriptor = os.open(path, os.O_RDWR if os.name == "nt" else os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)
        if restore_mode:
            path.chmod(original_mode)


def fsync_directory(path: Path) -> None:
    if os.name == "nt":
        return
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
    if set(result) != REGISTERED_CONFIG_KEYS:
        raise SystemExit(
            "plain normalized-error config requires exactly seven registered "
            "keys and must omit delta"
        )
    return dict(sorted(result.items()))


def expected_population(hydrophone: int) -> dict:
    return {
        "expected_cases": EXPECTED_CASES,
        "expected_cells": EXPECTED_CELLS,
        "hydrophone": hydrophone,
        "configurations": EXPECTED_CONFIGURATIONS,
        "captures": EXPECTED_CAPTURES,
        "snr_db": EXPECTED_SNRS,
        "frames": EXPECTED_FRAMES,
    }


def authenticate_scaffold_registry(
    scaffold: Path, cases: Path, hydrophone: int
) -> dict:
    """Bind preparation to the exact registered scaffold and case registry."""

    pin = SCAFFOLD_PINS.get(hydrophone)
    if pin is None:
        raise SystemExit(f"unsupported transfer hydrophone: {hydrophone}")
    scaffold = scaffold.resolve(strict=True)
    cases = cases.resolve(strict=True)
    if sha256(cases) != pin["cases_sha256"]:
        raise SystemExit("cases registry differs from its registered hydrophone pin")

    scaffold_manifest = scaffold / "campaign.toml"
    if sha256(scaffold_manifest) != pin["campaign_toml_sha256"]:
        raise SystemExit("scaffold campaign manifest differs from its registered pin")
    scaffold_record = load(scaffold_manifest)
    if scaffold_record.get("schema_version") != 1:
        raise SystemExit("unsupported scaffold campaign schema")
    if scaffold_record.get("attempt_id") != SCAFFOLD_ATTEMPTS[hydrophone]:
        raise SystemExit("unexpected reconstruction scaffold for hydrophone")
    provenance = scaffold_record.get("provenance", {})
    if provenance.get("campaign_attempt_id") != SCAFFOLD_ATTEMPTS[hydrophone]:
        raise SystemExit("scaffold provenance attempt differs")
    if provenance.get("reference_hydrophone") != hydrophone:
        raise SystemExit("scaffold provenance hydrophone differs")
    scaffold_population = scaffold_record.get("population", {})
    expected_scaffold_population = {
        **expected_population(hydrophone),
        "frames_per_cell": 47,
    }
    if scaffold_population != expected_scaffold_population:
        raise SystemExit("scaffold population differs from the registered protocol")

    paths = scaffold_record.get("paths", {})
    expected_paths = {
        "reference_index": "frozen/evidence/reference_index.csv",
        "reference_receipt": "frozen/evidence/reference_receipt.toml",
        "source_lock": "frozen_sha256.csv",
    }
    for key, expected in expected_paths.items():
        if paths.get(key) != expected:
            raise SystemExit(f"scaffold {key} path differs")
    scaffold_root = scaffold.resolve(strict=True)
    reference_index = (scaffold / paths["reference_index"]).resolve(strict=True)
    reference_receipt = (scaffold / paths["reference_receipt"]).resolve(strict=True)
    frozen_lock = (scaffold / paths["source_lock"]).resolve(strict=True)
    for artifact in (reference_index, reference_receipt, frozen_lock):
        if not artifact.is_relative_to(scaffold_root) or not artifact.is_file():
            raise SystemExit("scaffold evidence path escapes its registered root")
    for artifact, label, key in (
        (reference_index, "reference index", "reference_index_sha256"),
        (reference_receipt, "reference receipt", "reference_receipt_sha256"),
        (frozen_lock, "frozen source lock", "frozen_lock_sha256"),
    ):
        expected = pin[key]
        if provenance.get(key) != expected or sha256(artifact) != expected:
            raise SystemExit(f"scaffold {label} differs from its registered pin")

    registry = load(cases)
    expected_registry_identity = {
        "schema_version": 1,
        "hydrophone": hydrophone,
        "scaffold_attempt_id": SCAFFOLD_ATTEMPTS[hydrophone],
        "scaffold_campaign_sha256": pin["campaign_toml_sha256"],
        "reference_index_sha256": pin["reference_index_sha256"],
        "reference_receipt_sha256": pin["reference_receipt_sha256"],
    }
    for key, expected in expected_registry_identity.items():
        if registry.get(key) != expected:
            raise SystemExit(f"cases registry {key} differs from its registered pin")
    expected_totals = {
        "cases": EXPECTED_CASES,
        "cells": EXPECTED_CELLS,
        "total_errors": pin["old_total_errors"],
        "strict_successes": pin["old_strict_successes"],
        "zero_error_cells": pin["old_zero_error_cells"],
        "reference_role": "retained DARIA comparison",
    }
    if registry.get("old_reference_totals") != expected_totals:
        raise SystemExit("cases registry old-DARIA totals differ")

    return {
        "path": str(scaffold),
        "attempt_id": SCAFFOLD_ATTEMPTS[hydrophone],
        "campaign_toml_sha256": pin["campaign_toml_sha256"],
        "frozen_lock_sha256": pin["frozen_lock_sha256"],
        "reference_index_sha256": pin["reference_index_sha256"],
        "reference_receipt_sha256": pin["reference_receipt_sha256"],
    }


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


def verify_profile_scaffold_identity(
    manifest: dict, hydrophone: int, profile: str
) -> None:
    pin = SCAFFOLD_PINS.get(hydrophone)
    if pin is None:
        raise SystemExit(f"unsupported {profile} hydrophone")
    raw_scaffold = manifest.get("campaign_scaffold")
    if not isinstance(raw_scaffold, str):
        raise SystemExit(f"{profile} manifest scaffold path is absent")
    try:
        scaffold = Path(raw_scaffold).resolve(strict=True)
    except OSError as error:
        raise SystemExit(f"{profile} manifest scaffold path is invalid: {error}") from error
    if sha256(scaffold / "campaign.toml") != pin["campaign_toml_sha256"]:
        raise SystemExit(f"{profile} manifest scaffold content differs")
    expected = {
        "campaign_scaffold_attempt_id": SCAFFOLD_ATTEMPTS[hydrophone],
        "frozen_source_lock_sha256": pin["frozen_lock_sha256"],
        "reference_index_sha256": pin["reference_index_sha256"],
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            raise SystemExit(f"{profile} manifest {key} differs")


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
    verify_profile_scaffold_identity(manifest, hydrophone, profile)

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
            "old_daria_performance_diagnostic_only": True,
            "integrity_gate_passed": True,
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
        "performance_diagnostic_only": True,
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
        "integrity_gate_passed": True,
        "old_daria_stage_performance_diagnostic_only": True,
        "authorization_basis": (
            "authenticated valid execution; old-DARIA case performance is "
            "diagnostic only"
        ),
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
        "performance_diagnostic_only": True,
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
        "integrity_gate_passed": True,
        "old_daria_stage_performance_diagnostic_only": True,
        "authorization_basis": (
            "authenticated deterministic execution; old-DARIA case "
            "performance is diagnostic only"
        ),
        "fixed_case_count": len(expected_ids),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--hydrophone", required=True, type=int, choices=(2, 3))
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
    scaffold_auth = authenticate_scaffold_registry(
        scaffold, cases, args.hydrophone
    )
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
    emit_table(lines, "scaffold", scaffold_auth)
    emit_table(lines, "anchor", anchor_record)
    emit_table(lines, "screen", screen_record)
    emit_table(lines, "gate_scope", {
        "hydrophone": args.hydrophone,
        "fresh_hydrophone_specific_anchor": True,
        "fresh_hydrophone_specific_screen": True,
        "cross_hydrophone_gate_reuse": False,
        "anchor_and_screen_are_integrity_only": True,
        "old_daria_stage_performance_diagnostic_only": True,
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
    for optional in ("campaign_aggregate.py",):
        source = harness_root / optional
        if source.is_file():
            stem = optional.removesuffix(".py")
            harness_record[stem] = str(snapshot_final / optional)
            harness_record[stem + "_sha256"] = sha256(source)
    emit_table(lines, "harness", harness_record)
    emit_table(lines, "population", expected_population(args.hydrophone))
    emit_table(lines, "execution", {
        "initial_workers": 4,
        "maximum_workers": 4,
        "threads_per_worker": 1,
        "second_worker_min_available_mib": 0,
        "cases_per_chunk": 188,
        "expected_chunks": 48,
        "chunks_per_pilot_capture": 4,
        "atomic_per_case": True,
        "restart_by_chunk": True,
        "crc_filters_ber": False,
    })
    emit_table(lines, "full_performance_gate", {
        "all_cases_required": EXPECTED_CASES,
        "comparison_reference": "old DARIA only",
        "matched_full_objective_baseline_available": False,
        "provisional_old_daria_only": True,
        "aggregate_error_multiplier_numerator": 105,
        "aggregate_error_multiplier_denominator": 100,
        "candidate_strict_successes_are_diagnostic": True,
        "per_cell_errors_are_diagnostic": True,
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
        for optional in ("campaign_aggregate.py",):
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
        for optional in ("campaign_aggregate",):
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
        fsync_directory(out.parent)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    print(f"prepared authenticated campaign: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
