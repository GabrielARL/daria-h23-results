#!/usr/bin/env python3.11
"""Freeze and validate the dedicated H1 queue without launching it."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from typing import Any


ATTEMPT_ID = "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001"
DEFAULT_OUT = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-ls-ev-unscaled-anchor-major-red-h1-ablation-001/queued-source-001"
)
REPO = Path("/home/gabiel/Documents/GitHub/JadeJcade")
BASELINE = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/"
    "execution-001/campaign-exec-002"
)
SCAFFOLD = Path(
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
    "rebecca-fast-full-red-h1-curve-001-a3"
)
JULIA = Path(
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
)
EXACT_REL = Path(
    "work/daria-minimal-search-20261201/exact_ev_unscaled_anchor"
)
FROZEN_DARIA_REL = Path(
    "usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/"
    "campaign/frozen/daria/runtime"
)
CANDIDATE = "least_squares_ev_unscaled_anchor_majorized_parity_admm.jl"
TEST = "test_exact_ev_unscaled_anchor.jl"
ROOT_SCRIPTS = (
    "daria-exact-ev-unscaled-h1-001.path",
    "daria-exact-ev-unscaled-h1-001.service",
    "generate_anchor_cases.py",
    "prepare_full_campaign.py",
    "run_after_prerequisites.sh",
    "score_anchor.py",
    "score_full_campaign.py",
    "verify_queue.py",
)
CANDIDATE_SHA256 = (
    "d8a1af8b1fbcb2e7a737b8e221af841c11cd3bd58a49445b96ae478d3023b755"
)
TEST_SHA256 = (
    "62824ceac8a8cf0068b009474e49e6bcee80f68ef08ea9834d06f3d036d77971"
)
HARNESS_SHA256 = {
    "run_profile.jl":
        "35b225f457459c7abe7446e0f66ef06796499b6e76af8d9c496bd7a798c9acec",
    "receiver_adapter.jl":
        "ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e",
    "run_campaign_worker.jl":
        "2fa4b9c9c77300ff786bc4999ae595fdfa916ff6babb032acf7a6024661a3e20",
    "campaign_controller.py":
        "820f73c6ee202eabc8d9aef7ce90b9a062c5cb64df3b2c0708337c55a82423e6",
    "campaign_aggregate.py":
        "eaf4e8baec37187da6c091c93f529694ccd845adf70fdfce91170b839a18611f",
    "cases.toml":
        "8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469",
}
CONFIG = {
    "beta": 0.0,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.0,
    "lambda": 4.0,
    "noise_subtraction": 0.0,
    "rho": 3.0,
    "temporal_weight": 0.0,
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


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


def copy_file(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)
    if sha256(source) != sha256(destination):
        raise RuntimeError(f"staged copy differs: {source}")


def copy_tree(source: Path, destination: Path) -> None:
    for path in sorted(source.rglob("*")):
        if path.is_file():
            copy_file(path, destination / path.relative_to(source))


def write_json(path: Path, value: Any) -> None:
    with path.open("x", encoding="utf-8") as handle:
        json.dump(value, handle, indent=2, sort_keys=True)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args()
    source_root = Path(__file__).resolve().parent
    out = args.out.absolute()
    if out.exists():
        raise SystemExit(f"refusing to replace existing queue: {out}")

    required = [source_root / name for name in ROOT_SCRIPTS]
    required += [
        source_root / CANDIDATE,
        source_root / TEST,
        source_root / "EXPERIMENT_CARD.md",
        SCAFFOLD / "campaign.toml",
        SCAFFOLD / "frozen_sha256.csv",
        SCAFFOLD / "frozen" / "environment" / "Project.toml",
        SCAFFOLD / "frozen" / "environment" / "Manifest.toml",
    ]
    required += [BASELINE / "source-snapshot" / name for name in HARNESS_SHA256]
    absent = [str(path) for path in required if not path.is_file()]
    if absent:
        raise SystemExit(f"required staging inputs are absent: {absent}")
    if not JULIA.is_file():
        raise SystemExit(f"pinned Julia is absent: {JULIA}")

    source_before = sha256(source_root / CANDIDATE)
    test_before = sha256(source_root / TEST)
    if source_before != CANDIDATE_SHA256:
        raise SystemExit(
            f"candidate SHA-256 differs: {source_before} != {CANDIDATE_SHA256}"
        )
    if test_before != TEST_SHA256:
        raise SystemExit(f"test SHA-256 differs: {test_before} != {TEST_SHA256}")
    for name, expected in HARNESS_SHA256.items():
        actual = sha256(BASELINE / "source-snapshot" / name)
        if actual != expected:
            raise SystemExit(f"baseline harness differs: {name}: {actual} != {expected}")
    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=out.name + ".staging-", dir=out.parent))
    keep_on_failure = True
    try:
        for name in ROOT_SCRIPTS:
            copy_file(source_root / name, staging / name)
        exact_destination = staging / EXACT_REL
        for name in (CANDIDATE, TEST, "EXPERIMENT_CARD.md"):
            copy_file(source_root / name, exact_destination / name)
        copy_tree(REPO / FROZEN_DARIA_REL, staging / FROZEN_DARIA_REL)
        for name in HARNESS_SHA256:
            copy_file(
                BASELINE / "source-snapshot" / name,
                staging / "harness" / name,
            )
        subprocess.run(
            [
                sys.executable, "-B", str(staging / "generate_anchor_cases.py"),
                "--base", str(staging / "harness" / "cases.toml"),
                "--out", str(staging / "anchor-cases.toml"),
            ],
            cwd=staging,
            check=True,
        )

        environment = os.environ.copy()
        environment.update({
            "JULIA_NUM_THREADS": "1",
            "OPENBLAS_NUM_THREADS": "1",
            "OMP_NUM_THREADS": "1",
            "FFTW_NUM_THREADS": "1",
            "MKL_NUM_THREADS": "1",
            "BLIS_NUM_THREADS": "1",
            "GOTO_NUM_THREADS": "1",
            "VECLIB_MAXIMUM_THREADS": "1",
            "NUMEXPR_NUM_THREADS": "1",
            "OMP_DYNAMIC": "FALSE",
            "MKL_DYNAMIC": "FALSE",
        })
        command = [
            str(JULIA), "--startup-file=no", "--history-file=no",
            f"--project={SCAFFOLD / 'frozen' / 'environment'}",
            str(exact_destination / TEST),
        ]
        completed = subprocess.run(
            command, cwd=staging, env=environment,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            check=False,
        )
        validation_log = staging / "scientific-validation.log"
        validation_log.write_bytes(completed.stdout)
        fsync_file(validation_log)
        if completed.returncode != 0:
            raise RuntimeError(
                f"candidate scientific validation failed with exit {completed.returncode}; "
                f"evidence retained in {staging}"
            )
        if sha256(source_root / CANDIDATE) != source_before:
            raise RuntimeError("candidate source changed during scientific validation")
        if sha256(source_root / TEST) != test_before:
            raise RuntimeError("candidate test changed during scientific validation")
        if sha256(exact_destination / CANDIDATE) != source_before:
            raise RuntimeError("validated candidate bytes differ from staged candidate")

        receipt = {
            "schema_version": 1,
            "status": "passed",
            "attempt_id": ATTEMPT_ID,
            "finished_utc": datetime.now(timezone.utc).isoformat(),
            "command": command,
            "working_directory": str(staging),
            "julia_sha256": sha256(JULIA),
            "environment_project_sha256": sha256(
                SCAFFOLD / "frozen" / "environment" / "Project.toml"
            ),
            "environment_manifest_sha256": sha256(
                SCAFFOLD / "frozen" / "environment" / "Manifest.toml"
            ),
            "scaffold_campaign_sha256": sha256(SCAFFOLD / "campaign.toml"),
            "scaffold_source_lock_sha256": sha256(SCAFFOLD / "frozen_sha256.csv"),
            "candidate_sha256": source_before,
            "test_sha256": test_before,
            "log_sha256": sha256(validation_log),
            "exit_code": completed.returncode,
            "threads": 1,
        }
        receipt_path = staging / "scientific-validation.json"
        write_json(receipt_path, receipt)

        files = {
            str(path.relative_to(staging)): sha256(path)
            for path in sorted(staging.rglob("*"))
            if path.is_file()
        }
        candidate_relative = str(EXACT_REL / CANDIDATE)
        manifest = {
            "schema_version": 1,
            "attempt_id": ATTEMPT_ID,
            "candidate": {
                "path": candidate_relative,
                "sha256": source_before,
            },
            "candidate_config": CONFIG,
            "effective_delta": "Inf (candidate default)",
            "harness_sha256": HARNESS_SHA256,
            "anchor_cases": {
                "path": "anchor-cases.toml",
                "sha256": sha256(staging / "anchor-cases.toml"),
            },
            "anchor_repeats": 2,
            "full_cases": 9024,
            "full_cells": 192,
            "paired_error_multiplier_numerator": 105,
            "paired_error_multiplier_denominator": 100,
            "validation": {
                "exit_code": 0,
                "test_sha256": test_before,
                "log_sha256": files["scientific-validation.log"],
                "receipt_sha256": files["scientific-validation.json"],
            },
            "file_sha256": files,
            "staged_utc": datetime.now(timezone.utc).isoformat(),
        }
        write_json(staging / "queue-manifest.json", manifest)
        for path in staging.rglob("*"):
            if path.is_file():
                path.chmod(0o444)
                fsync_file(path)
        for directory in sorted(
            (path for path in staging.rglob("*") if path.is_dir()),
            key=lambda path: len(path.parts), reverse=True,
        ):
            directory.chmod(0o555)
            fsync_directory(directory)
        staging.chmod(0o555)
        fsync_directory(staging)
        os.replace(staging, out)
        fsync_directory(out.parent)
        keep_on_failure = False
    finally:
        if not keep_on_failure and staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
    print(f"staged authenticated queue without launching it: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
