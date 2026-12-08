#!/usr/bin/env python3.11
"""Authenticate every immutable file in the dedicated DARIA queue."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from typing import Any


ATTEMPT_ID = "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001"
EXPECTED_CONFIG = {
    "beta": 0.0,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.0,
    "lambda": 4.0,
    "noise_subtraction": 0.0,
    "rho": 3.0,
    "temporal_weight": 0.0,
}
EFFECTIVE_DELTA = "Inf (candidate default)"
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


class QueueError(RuntimeError):
    """The staged queue does not match its immutable manifest."""


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_and_verify(root: Path) -> dict[str, Any]:
    root = root.resolve(strict=True)
    manifest_path = root / "queue-manifest.json"
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise QueueError(f"invalid queue manifest: {error}") from error

    required = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "candidate_config": EXPECTED_CONFIG,
        "effective_delta": EFFECTIVE_DELTA,
        "anchor_repeats": 2,
        "full_cases": 9024,
        "full_cells": 192,
        "paired_error_multiplier_numerator": 105,
        "paired_error_multiplier_denominator": 100,
        "harness_sha256": HARNESS_SHA256,
    }
    for key, expected in required.items():
        if manifest.get(key) != expected:
            raise QueueError(
                f"queue manifest {key} differs: {manifest.get(key)!r} != {expected!r}"
            )

    hashes = manifest.get("file_sha256")
    if not isinstance(hashes, dict) or not hashes:
        raise QueueError("queue manifest has no file hash registry")
    expected_paths = {"queue-manifest.json", *map(str, hashes)}
    actual_paths = {
        str(path.relative_to(root))
        for path in root.rglob("*")
        if path.is_file()
    }
    if actual_paths != expected_paths:
        missing = sorted(expected_paths - actual_paths)
        extra = sorted(actual_paths - expected_paths)
        raise QueueError(f"queue file set differs; missing={missing}, extra={extra}")
    for relative, expected in hashes.items():
        path = root / relative
        if not isinstance(expected, str) or len(expected) != 64:
            raise QueueError(f"invalid registered SHA-256 for {relative}")
        actual = sha256(path)
        if actual != expected:
            raise QueueError(f"queue file changed: {relative}: {actual} != {expected}")

    candidate = manifest.get("candidate", {})
    candidate_path = root / str(candidate.get("path", ""))
    candidate_sha = str(candidate.get("sha256", ""))
    if candidate_sha != CANDIDATE_SHA256:
        raise QueueError("candidate SHA-256 differs from the registered source")
    if hashes.get(str(candidate_path.relative_to(root))) != candidate_sha:
        raise QueueError("candidate identity is not tied to the queue file registry")
    validation = manifest.get("validation", {})
    if validation.get("exit_code") != 0:
        raise QueueError("candidate scientific validation was not successful")
    for key in ("test_sha256", "log_sha256", "receipt_sha256"):
        value = validation.get(key)
        if not isinstance(value, str) or len(value) != 64:
            raise QueueError(f"validation {key} is absent")
    if validation.get("test_sha256") != TEST_SHA256:
        raise QueueError("validation test SHA-256 differs")
    for name, expected in HARNESS_SHA256.items():
        if hashes.get(f"harness/{name}") != expected:
            raise QueueError(f"frozen harness SHA-256 differs: {name}")
    anchor = manifest.get("anchor_cases", {})
    if anchor.get("path") != "anchor-cases.toml":
        raise QueueError("anchor case registry path differs")
    if hashes.get("anchor-cases.toml") != anchor.get("sha256"):
        raise QueueError("anchor case registry is not tied to the file registry")

    return manifest


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True, type=Path)
    args = parser.parse_args()
    manifest = load_and_verify(args.root)
    print(json.dumps({
        "attempt_id": manifest["attempt_id"],
        "candidate_sha256": manifest["candidate"]["sha256"],
        "files_verified": len(manifest["file_sha256"]),
        "validation_exit_code": manifest["validation"]["exit_code"],
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
