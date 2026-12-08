#!/usr/bin/env python3
"""Rerun authenticated H3 post-return-time-limit cases in fresh workers."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib


CAMPAIGN = Path("/opt/daria-optgc-results/h3/campaign")
SCAFFOLD = Path("/mnt/c/DARIA_H23/app/scaffolds/h3")
JULIA = Path("/mnt/c/DARIA_H23/runtime/julia-linux/bin/julia")
ATTEMPT_ID = "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-OPTGC-002"
CANDIDATE_SHA256 = "d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a"
BYTE_IDENTICAL_SCIENTIFIC_ARTIFACTS = (
    "lfm_trace.bin",
    "posterior.bin",
    "terminal-channel.bin",
)
SEMANTIC_RESULT_FIELDS = (
    "decoder_bits_sha256",
    "payload_output_sha256",
    "decoded_bits",
    "payload_errors",
    "syndrome",
    "crc_valid",
    "iterations_run",
    "update_attempts",
)
CONFIG = (
    "beta=0.8",
    "expected_variance_weight=1.0",
    "frequency_weight=0.2",
    "lambda=4.0",
    "noise_subtraction=1.0",
    "rho=3.0",
    "temporal_weight=1.0",
)


def load_module(path: Path):
    spec = importlib.util.spec_from_file_location("daria_repair_aggregate", path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to load {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def load_toml(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def worker_command(start: int, stop: int, label: str, worker_index: int) -> list[str]:
    command = [
        "taskset", "-c", "0" if worker_index == 1 else "2",
        str(JULIA),
        "--startup-file=no",
        "--history-file=no",
        f"--project={SCAFFOLD / 'frozen' / 'environment'}",
        str(CAMPAIGN / "source-snapshot" / "run_campaign_worker.jl"),
        "--campaign", str(CAMPAIGN),
        "--scaffold", str(SCAFFOLD),
        "--ordinal-start", str(start),
        "--ordinal-stop", str(stop),
        "--chunk-label", label,
        "--worker-index", str(worker_index),
        "--rss-limit-mib", "2000",
        "--candidate-source", str(CAMPAIGN / "source-snapshot" / "candidate.jl"),
        "--source-sha256", CANDIDATE_SHA256,
        "--attempt-id", ATTEMPT_ID,
        "--outer-updates", "50",
        "--time-limit", "60",
        "--bit-kkt-tolerance", "1e-8",
        "--bit-max-sweeps", "50",
        "--channel-kkt-tolerance", "1e-10",
    ]
    for value in CONFIG:
        command.extend(("--config", value))
    return command


def execution_environment() -> dict[str, str]:
    env = os.environ.copy()
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    ):
        env[name] = "1"
    env.update(
        {
            "OMP_DYNAMIC": "FALSE",
            "MKL_DYNAMIC": "FALSE",
            "JULIA_DEPOT_PATH": "/opt/daria-depot:/mnt/c/DARIA_H23/runtime/depot",
            "JULIA_PKG_OFFLINE": "true",
            "JULIA_PKG_PRECOMPILE_AUTO": "0",
            "JULIA_HEAP_SIZE_HINT": "2G",
            "MALLOC_ARENA_MAX": "2",
            "MALLOC_TRIM_THRESHOLD_": "131072",
            "DARIA_PORTABLE_RUN": "1",
            "DARIA_DATA_ROOT": "/mnt/c/DARIA_H23/inputs/data",
            "DARIA_REFERENCE_ROOT": "/mnt/c/DARIA_H23/inputs/data",
            "PYTHONUTF8": "1",
        }
    )
    return env


def run_group(group: dict, worker_index: int) -> dict:
    start = int(group["start"])
    stop = int(group["stop"])
    label = group["label"]
    log = CAMPAIGN / "logs" / f"{group['repair_log']}.log"
    command = worker_command(start, stop, label, worker_index)
    restarts = 0
    with log.open("a", encoding="utf-8", errors="backslashreplace") as handle:
        while True:
            handle.write("\nCOMMAND: " + subprocess.list2cmdline(command) + "\n")
            handle.flush()
            completed = subprocess.run(
                command,
                cwd="/mnt/c/DARIA_H23",
                env=execution_environment(),
                stdout=handle,
                stderr=subprocess.STDOUT,
                check=False,
            )
            handle.write(f"EXIT: {completed.returncode}\n")
            handle.flush()
            if completed.returncode == 0:
                return {
                    "label": label,
                    "start": start,
                    "stop": stop,
                    "bounded_restarts": restarts,
                }
            if completed.returncode != 75:
                raise RuntimeError(
                    f"repair worker {label} exited {completed.returncode}; see {log}"
                )
            restarts += 1
            if restarts > len(group["specs"]) + 2:
                raise RuntimeError(f"excessive repair restarts for {label}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--resume-archive", type=Path)
    args = parser.parse_args()

    manifest = load_toml(CAMPAIGN / "campaign.toml")
    if manifest.get("attempt_id") != ATTEMPT_ID:
        raise RuntimeError("H3 campaign attempt identity differs")
    if manifest.get("candidate", {}).get("sha256") != CANDIDATE_SHA256:
        raise RuntimeError("H3 candidate identity differs")
    aggregate = load_module(CAMPAIGN / "source-snapshot" / "campaign_aggregate.py")
    specs_by_id = {item.case_id: item for item in aggregate.expected_specs(3)}
    archive = args.resume_archive.resolve(strict=True) if args.resume_archive else None
    if archive is None:
        diagnostics = json.loads(
            (CAMPAIGN / "aggregation" / "final" / "diagnostics.json").read_text(
                encoding="utf-8"
            )
        )
        case_ids = tuple(diagnostics.get("ineligible", ()))
        if (
            len(case_ids) != 24
            or diagnostics.get("invalid")
            or diagnostics.get("missing")
        ):
            raise RuntimeError("expected exactly 24 otherwise-valid ineligible H3 cases")
    else:
        archived_plan = json.loads(
            (archive / "repair-plan.json").read_text(encoding="utf-8")
        )
        if archived_plan.get("attempt_id") != ATTEMPT_ID:
            raise RuntimeError("repair archive attempt identity differs")
        case_ids = tuple(item["case_id"] for item in archived_plan["cases"])
        if len(case_ids) != 24:
            raise RuntimeError("repair archive does not contain 24 cases")

    records = []
    for case_id in case_ids:
        spec = specs_by_id[case_id]
        root = (
            archive / spec.relative_directory
            if archive is not None
            else CAMPAIGN / spec.relative_directory
        )
        result = load_toml(root / "result.toml")
        checks = {
            "status": "decoded_ineligible",
            "campaign_attempt_id": ATTEMPT_ID,
            "execution_succeeded": True,
            "audit_passed": True,
            "numerical_valid": True,
            "usable_output": False,
            "payload_returned": True,
            "known_bits_valid": True,
            "fixed_schedule_complete": True,
        }
        if any(result.get(name) != expected for name, expected in checks.items()):
            raise RuntimeError(f"unexpected ineligible contract for {case_id}")
        if float(result.get("solver_seconds", 0.0)) <= 60.0:
            raise RuntimeError(f"{case_id} was not rejected by the time gate")
        records.append((spec, root, result))

    groups_by_chunk: dict[int, list] = {}
    for spec, _, _ in records:
        groups_by_chunk.setdefault((spec.ordinal - 1) // 188, []).append(spec)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    plan = {
        "attempt_id": ATTEMPT_ID,
        "candidate_sha256": CANDIDATE_SHA256,
        "cases": [
            {
                "case_id": spec.case_id,
                "ordinal": spec.ordinal,
                "solver_seconds": float(result["solver_seconds"]),
                "chunk_index": (spec.ordinal - 1) // 188,
            }
            for spec, _, result in records
        ],
        "groups": len(groups_by_chunk),
    }
    print(json.dumps(plan, indent=2, sort_keys=True), flush=True)
    if not args.execute:
        return 0

    archived_roots: dict[str, Path] = {}
    if archive is None:
        archive = Path(
            f"/opt/daria-archives/DARIA-H3-OPTGC-002-ineligible-24-{stamp}"
        )
        if archive.exists():
            raise RuntimeError(f"repair archive already exists: {archive}")
        archive.mkdir(parents=True)
        (archive / "repair-plan.json").write_text(
            json.dumps(plan, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )
        old_final = CAMPAIGN / "aggregation" / "final"
        if old_final.is_dir():
            destination = archive / "aggregation" / "integrity-failed-final"
            destination.parent.mkdir(parents=True)
            old_final.rename(destination)
        for spec, root, _ in records:
            destination = archive / spec.relative_directory
            destination.parent.mkdir(parents=True, exist_ok=True)
            root.rename(destination)
            archived_roots[spec.case_id] = destination
    else:
        for spec, _, _ in records:
            archived_roots[spec.case_id] = archive / spec.relative_directory

    groups = []
    for index, specs in sorted(groups_by_chunk.items()):
        pending_specs = tuple(
            spec for spec in specs
            if not (CAMPAIGN / spec.relative_directory).exists()
        )
        if not pending_specs:
            continue
        start = index * 188 + 1
        stop = start + 187
        label = f"ordinal-{start:04d}-{stop:04d}"
        groups.append(
            {
                "specs": tuple(sorted(pending_specs, key=lambda item: item.ordinal)),
                "start": start,
                "stop": stop,
                "label": label,
                "repair_log": f"repair-{label}-{stamp}",
            }
        )
    original_receipts = archive / "chunks" / "original-receipts"
    original_receipts.mkdir(parents=True, exist_ok=True)
    for group in groups:
        receipt = CAMPAIGN / "chunks" / f"{group['label']}.toml"
        archived_receipt = original_receipts / receipt.name
        if receipt.is_file():
            if archived_receipt.exists():
                failed_receipts = archive / "chunks" / "superseded-repair-receipts"
                failed_receipts.mkdir(parents=True, exist_ok=True)
                receipt.rename(failed_receipts / f"{stamp}-{receipt.name}")
                continue
            receipt.rename(archived_receipt)
        elif not archived_receipt.is_file():
            raise RuntimeError(f"chunk receipt is absent: {receipt}")
    with ThreadPoolExecutor(max_workers=2) as executor:
        futures = {
            executor.submit(run_group, group, number % 2 + 1): group
            for number, group in enumerate(groups)
        }
        repairs = [future.result() for future in as_completed(futures)]

    verified = []
    for spec, _, _ in records:
        new_root = CAMPAIGN / spec.relative_directory
        _, result = aggregate.validate_atomic_case(
            CAMPAIGN, spec, ATTEMPT_ID, verify_hashes=True
        )
        if result.get("ber_eligible") is not True or result.get("usable_output") is not True:
            raise RuntimeError(f"repaired case remains ineligible: {spec.case_id}")
        if float(result.get("solver_seconds", 61.0)) > 60.0:
            raise RuntimeError(f"repaired case still exceeds time gate: {spec.case_id}")
        old_completion = load_toml(archived_roots[spec.case_id] / "completion.toml")
        new_completion = load_toml(new_root / "completion.toml")
        old_hashes = old_completion["artifact_sha256"]
        new_hashes = new_completion["artifact_sha256"]
        differences = [
            name for name in BYTE_IDENTICAL_SCIENTIFIC_ARTIFACTS
            if old_hashes.get(name) != new_hashes.get(name)
        ]
        if differences:
            raise RuntimeError(
                f"scientific artifacts changed for {spec.case_id}: {differences}"
            )
        old_result = load_toml(archived_roots[spec.case_id] / "result.toml")
        semantic_differences = [
            name for name in SEMANTIC_RESULT_FIELDS
            if old_result.get(name) != result.get(name)
        ]
        if semantic_differences:
            raise RuntimeError(
                f"scientific outputs changed for {spec.case_id}: "
                f"{semantic_differences}"
            )
        verified.append(
            {
                "case_id": spec.case_id,
                "ordinal": spec.ordinal,
                "old_solver_seconds": next(
                    float(item[2]["solver_seconds"])
                    for item in records if item[0].case_id == spec.case_id
                ),
                "new_solver_seconds": float(result["solver_seconds"]),
                "scientific_outputs_identical": True,
                "byte_identical_artifacts": list(
                    BYTE_IDENTICAL_SCIENTIFIC_ARTIFACTS
                ),
                "semantic_fields_identical": list(SEMANTIC_RESULT_FIELDS),
                "reencoded_serialized_wrappers": [
                    "payload.bin",
                    "decoder-bits.bin",
                ],
            }
        )
    receipt = {
        "status": "repaired_and_verified",
        "archive": str(archive),
        "cases": verified,
        "worker_groups": sorted(repairs, key=lambda item: item["start"]),
    }
    (archive / "repair-completion.json").write_text(
        json.dumps(receipt, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    print(json.dumps(receipt, indent=2, sort_keys=True), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
