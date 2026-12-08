#!/usr/bin/env python3
"""Freeze, resume, and run the descriptive IRIS-BP hydrophone-1 campaign."""

from __future__ import annotations

import argparse
import csv
import fcntl
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path


ATTEMPT_ID = "CTRL-OFDM-BP-ICI-H1-001-A1"
SOURCE_ATTEMPT_ID = "CTRL-OFDM-BP-ICI-001-A1"
PILOT_IDS = ("p025", "p05", "p15")
PILOT_EXECUTION_ORDER = ("p05", "p15", "p025")
CAPTURES = (1, 2, 3, 4)
HYDROPHONE = 1
FRAMES = tuple(range(1, 48))
SNRS = tuple(range(0, 31, 2))
RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback_ici")
CONFIGURATION_SHA256 = {
    "p025": "6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da",
    "p05": "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba",
    "p15": "c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976",
}
RED_SHA256 = {
    1: "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2: "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3: "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4: "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
}
ANCHOR_SHA256 = {
    "manifest.json": "8cdf1af7a7d1de0221d5595ecd29b9b6e6dba857d63702fb045a539f30b53dff",
    "completion.json": "111e1b6bf5180688812fc9a3f62a5549a175a9c5900ec9d39430b39a8eca8f00",
    "frames.csv": "a5dab3de9c7cd4a7774a9c3a744da14df505c6b06517610c62f889f347b71aef",
    "paired.csv": "ffbea89ef03245c6f7d36d356cb827c569f582c3efa51601e1cf463aedc3faca",
    "aggregate.csv": "2b2997c7d62a542e948305e857679464aab2aca3b73ea48678963a55c6244032",
    "input_gate.json": "f306bacd0a33fe70bb35df7e87ed9d9c1ecc2d90061becd740a255049da67e7d",
    "round0_gate.json": "60cee4f58c69498dfb58da26e6efbb0e67180e304d33d0d392eb8ca0f4de8d25",
    "validation.json": "e178543979d016d56b46f8416c80c229cfb4e8437d975ead98355632b9635832",
    "anchor_gate.json": "2d4cbfd66e9a88cda067cd8a120244e6ba29d87d28db0d3d4e6d2367656217b3",
    "config.toml": "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba",
}
ANCHOR_RECEIVERS = set(RECEIVERS)
SCRIPT_DIR = Path(__file__).resolve().parent
SOURCE_ROOT = SCRIPT_DIR.parents[1]
DEFAULT_RUN_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-ici-h1-20261124"
)
DEFAULT_CAMPAIGN_ROOT = DEFAULT_RUN_ROOT / "ctrl-ofdm-bp-ici-h1-001-a1"
DEFAULT_PROJECT = Path(
    "/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/environment"
)
DEFAULT_ANCHOR_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-ici-anchor-20261124/"
    "ctrl-ofdm-bp-ici-001-a1-r1-red2-h1-p05-s16-s30"
)
DEFAULT_DATA_ROOT = Path(
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"
)
SHARED_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
STOP_SIGNAL: int | None = None


class ContractError(RuntimeError):
    """A frozen campaign input or output violated the registered contract."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical_sha256(value: object) -> str:
    encoded = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def read_json(path: Path) -> dict:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ContractError(f"cannot read JSON {path}: {error}") from error
    if not isinstance(value, dict):
        raise ContractError(f"expected a JSON object in {path}")
    return value


def read_csv(path: Path) -> list[dict[str, str]]:
    try:
        with path.open(newline="", encoding="utf-8") as stream:
            return list(csv.DictReader(stream))
    except (OSError, csv.Error) as error:
        raise ContractError(f"cannot read CSV {path}: {error}") from error


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def atomic_write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    with temporary.open("w", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, path)
    fsync_directory(path.parent)


def atomic_write_csv(path: Path, rows: list[dict[str, str]]) -> None:
    if not rows:
        raise ContractError(f"cannot write empty CSV {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    fieldnames = list(rows[0])
    if any(list(row) != fieldnames for row in rows):
        raise ContractError(f"inconsistent CSV columns for {path}")
    with temporary.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=fieldnames, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, path)
    fsync_directory(path.parent)


def planned_snrs(pilot_id: str, capture: int) -> list[int]:
    if pilot_id == "p05" and capture == 2:
        return [snr for snr in SNRS if snr not in (16, 30)]
    return list(SNRS)


def build_plan() -> dict:
    jobs = []
    for index, (pilot_id, capture) in enumerate(
        ((pilot, capture) for pilot in PILOT_EXECUTION_ORDER for capture in CAPTURES), 1
    ):
        snrs = planned_snrs(pilot_id, capture)
        contexts = len(FRAMES) * len(snrs)
        jobs.append({
            "index": index,
            "job_id": f"n1024-{pilot_id}-red{capture}-h1",
            "pilot_id": pilot_id,
            "capture": capture,
            "hydrophone": HYDROPHONE,
            "frame_indices": list(FRAMES),
            "snr_db": snrs,
            "receivers": list(RECEIVERS),
            "config_relative": f"experiments/two_lfm/configs/n1024-{pilot_id}.toml",
            "expected": {
                "contexts": contexts,
                "frame_rows": contexts * len(RECEIVERS),
                "paired_rows": contexts,
                "aggregate_rows": len(snrs) * len(RECEIVERS),
            },
        })
    plan = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "source_attempt_id": SOURCE_ATTEMPT_ID,
        "classification": "user_reopened_descriptive_repeat_after_failed_benefit_anchor",
        "anchor_benefit_gate": "failed",
        "paper_claim_authorized": False,
        "matrix": {
            "n": 1024,
            "code_rate": "1/4",
            "canonical_pilot_ids": list(PILOT_IDS),
            "execution_pilot_order": list(PILOT_EXECUTION_ORDER),
            "captures": list(CAPTURES),
            "hydrophones": [HYDROPHONE],
            "frame_indices": list(FRAMES),
            "snr_db": list(SNRS),
            "receivers": list(RECEIVERS),
            "curve_jobs": 12,
            "snr_cells": 192,
            "logical_contexts": 9_024,
            "fresh_contexts": 8_930,
            "imported_contexts": 94,
            "logical_receiver_rows": 27_072,
            "fresh_receiver_rows": 26_790,
            "imported_receiver_rows": 282,
            "aggregate_rows": 576,
        },
        "anchor_import": {
            "attempt_id": SOURCE_ATTEMPT_ID,
            "pilot_id": "p05",
            "capture": 2,
            "hydrophone": 1,
            "snr_db": [16, 30],
            "frames": 47,
            "contexts": 94,
            "receiver_rows": 282,
            "receivers": list(RECEIVERS),
        },
        "execution": {
            "workers": 1,
            "julia_threads": 1,
            "shared_lock": str(SHARED_LOCK),
            "resume_policy": "reuse independently validated curve receipts",
            "partial_policy": "preserve interrupted work and recompute that curve",
        },
        "jobs": jobs,
    }
    plan["plan_sha256"] = canonical_sha256(plan)
    return plan


def verify_plan(plan: dict) -> None:
    claimed = plan.get("plan_sha256")
    content = dict(plan)
    content.pop("plan_sha256", None)
    if claimed != canonical_sha256(content):
        raise ContractError("plan digest does not match its content")
    if plan != build_plan():
        raise ContractError("plan differs from the frozen 12-curve matrix")


def verify_checksum_manifest(source_root: Path, manifest_path: Path) -> dict:
    if not manifest_path.is_file():
        raise ContractError(f"missing source-lock manifest {manifest_path}")
    entries = []
    seen: set[str] = set()
    for number, raw in enumerate(manifest_path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip():
            continue
        try:
            expected, relative = raw.split("  ", 1)
        except ValueError as error:
            raise ContractError(f"malformed source-lock line {number}") from error
        path = Path(relative)
        if len(expected) != 64 or any(c not in "0123456789abcdef" for c in expected):
            raise ContractError(f"invalid digest on source-lock line {number}")
        if path.is_absolute() or ".." in path.parts or relative in seen:
            raise ContractError(f"unsafe or duplicate source-lock path {relative!r}")
        seen.add(relative)
        target = source_root / path
        if not target.is_file() or sha256_file(target) != expected:
            raise ContractError(f"source-lock mismatch for {relative}")
        entries.append({"path": relative, "sha256": expected})
    if not entries:
        raise ContractError("source-lock manifest is empty")
    return {
        "path": str(manifest_path.resolve()),
        "sha256": sha256_file(manifest_path),
        "entries": len(entries),
        "file_set_sha256": canonical_sha256(entries),
    }


def authenticate_anchor(anchor_root: Path) -> tuple[list[dict[str, str]], list[dict[str, str]], dict]:
    root = anchor_root.resolve()
    if not root.is_dir():
        raise ContractError(f"missing anchor package {root}")
    for name, expected in ANCHOR_SHA256.items():
        path = root / name
        if not path.is_file() or sha256_file(path) != expected:
            raise ContractError(f"anchor {name} differs from its authenticated digest")
    manifest = read_json(root / "manifest.json")
    completion = read_json(root / "completion.json")
    validation = read_json(root / "validation.json")
    gate = read_json(root / "anchor_gate.json")
    if manifest.get("attempt_id") != SOURCE_ATTEMPT_ID:
        raise ContractError("anchor attempt ID differs")
    if completion.get("status") != "complete" or completion.get("contexts") != 94:
        raise ContractError("anchor completion differs")
    if validation.get("status") != "pass" or validation.get("errors") != []:
        raise ContractError("anchor integrity validation did not pass")
    if gate.get("status") != "fail":
        raise ContractError("failed anchor benefit gate is not preserved")
    source_frames = read_csv(root / "frames.csv")
    source_pairs = read_csv(root / "paired.csv")
    selected_frames = [row for row in source_frames if row.get("receiver") in ANCHOR_RECEIVERS]
    selected_pairs = [row for row in source_pairs
                      if int(float(row["snr_db"])) in (16, 30)]
    expected_contexts = {(frame, snr) for frame in FRAMES for snr in (16, 30)}
    frame_groups: dict[tuple[int, int], list[dict[str, str]]] = {}
    for row in selected_frames:
        key = (int(row["frame"]), int(float(row["snr_db"])))
        frame_groups.setdefault(key, []).append(row)
        if int(row["capture"]) != 2 or int(row["hydrophone"]) != 1 or row["pilot_id"] != "p05":
            raise ContractError(f"anchor frame scope differs at {key}")
    if set(frame_groups) != expected_contexts:
        raise ContractError("anchor selected contexts differ")
    for key, rows in frame_groups.items():
        if {row["receiver"] for row in rows} != ANCHOR_RECEIVERS or len(rows) != 3:
            raise ContractError(f"anchor receiver set differs at {key}")
        for column in (
            "payload_sha256", "transmitted_sha256", "replayed_sha256",
            "noise_sha256", "received_sha256", "corrected_sha256",
        ):
            if len({row[column] for row in rows}) != 1:
                raise ContractError(f"anchor {column} differs at {key}")
    pair_keys = {(int(row["frame"]), int(float(row["snr_db"]))) for row in selected_pairs}
    if pair_keys != expected_contexts or len(selected_pairs) != 94:
        raise ContractError("anchor paired contexts differ")
    selected_frames.sort(key=lambda row: (
        int(float(row["snr_db"])), int(row["frame"]), RECEIVERS.index(row["receiver"])
    ))
    selected_pairs.sort(key=lambda row: (int(float(row["snr_db"])), int(row["frame"])))
    receipt = {
        "schema_version": 1,
        "status": "authenticated",
        "source_attempt_id": SOURCE_ATTEMPT_ID,
        "source_root": str(root),
        "source_hashes": ANCHOR_SHA256,
        "benefit_gate": "failed",
        "contexts": 94,
        "receiver_rows": 282,
        "receivers": list(RECEIVERS),
    }
    return selected_frames, selected_pairs, receipt


def freeze_anchor_import(campaign_root: Path, anchor_root: Path) -> dict:
    frames, pairs, receipt = authenticate_anchor(anchor_root)
    import_dir = campaign_root / "imports" / "iris_anchor_red2_h1_p05_s16_s30"
    frames_path = import_dir / "frames.csv"
    pairs_path = import_dir / "paired.csv"
    receipt_path = import_dir / "receipt.json"
    if frames_path.exists() or pairs_path.exists() or receipt_path.exists():
        if not (frames_path.is_file() and pairs_path.is_file() and receipt_path.is_file()):
            raise ContractError("anchor import package is incomplete")
        existing = read_json(receipt_path)
        if sha256_file(frames_path) != existing.get("frames_sha256") or \
                sha256_file(pairs_path) != existing.get("paired_sha256"):
            raise ContractError("anchor import package hash differs")
        if len(read_csv(frames_path)) != 282 or len(read_csv(pairs_path)) != 94:
            raise ContractError("anchor import package count differs")
        stable = dict(existing)
        stable.pop("authenticated_utc", None)
        expected = {
            **receipt,
            "frames_sha256": sha256_file(frames_path),
            "paired_sha256": sha256_file(pairs_path),
        }
        if stable != expected:
            raise ContractError("anchor import receipt differs")
        return existing
    atomic_write_csv(frames_path, frames)
    atomic_write_csv(pairs_path, pairs)
    frozen = {
        **receipt,
        "frames_sha256": sha256_file(frames_path),
        "paired_sha256": sha256_file(pairs_path),
        "authenticated_utc": utc_now(),
    }
    atomic_write_json(receipt_path, frozen)
    return frozen


def expected_contract_files(args: argparse.Namespace) -> dict[str, str]:
    paths: dict[str, Path] = {
        "runner": args.runner.resolve(),
        "job_validator": args.job_validator.resolve(),
        "campaign_validator": args.campaign_validator.resolve(),
        "controller": Path(__file__).resolve(),
        "project": args.project.resolve() / "Project.toml",
        "manifest": args.project.resolve() / "Manifest.toml",
    }
    for pilot_id in PILOT_IDS:
        paths[f"config_{pilot_id}"] = (
            args.source_root.resolve() / f"experiments/two_lfm/configs/n1024-{pilot_id}.toml"
        )
    for capture in CAPTURES:
        paths[f"red_{capture}"] = args.data_root.resolve() / f"red_{capture}.mat"
    missing = [str(path) for path in paths.values() if not path.is_file()]
    if missing:
        raise ContractError("missing campaign inputs: " + ", ".join(missing))
    digests = {name: sha256_file(path) for name, path in paths.items()}
    for pilot_id, expected in CONFIGURATION_SHA256.items():
        if digests[f"config_{pilot_id}"] != expected:
            raise ContractError(f"configuration {pilot_id} differs")
    for capture, expected in RED_SHA256.items():
        if digests[f"red_{capture}"] != expected:
            raise ContractError(f"Red-{capture} capture differs")
    return digests


def prepare(args: argparse.Namespace) -> tuple[dict, dict]:
    root = args.campaign_root.resolve()
    root.mkdir(parents=True, exist_ok=True)
    for name in ("jobs", "receipts", "logs", "partials"):
        (root / name).mkdir(exist_ok=True)
    plan_path = root / "plan.json"
    plan = build_plan()
    if plan_path.exists():
        verify_plan(read_json(plan_path))
    else:
        atomic_write_json(plan_path, plan)
    source_lock = verify_checksum_manifest(args.source_root.resolve(), args.source_lock.resolve())
    anchor = freeze_anchor_import(root, args.anchor_root.resolve())
    files = expected_contract_files(args)
    contract = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "plan_sha256": plan["plan_sha256"],
        "source_root": str(args.source_root.resolve()),
        "source_lock": source_lock,
        "anchor_import": {
            "frames_sha256": anchor["frames_sha256"],
            "paired_sha256": anchor["paired_sha256"],
            "contexts": 94,
            "receiver_rows": 282,
        },
        "files": files,
    }
    contract["contract_sha256"] = canonical_sha256(contract)
    contract_path = root / "contract.json"
    if contract_path.exists():
        existing = read_json(contract_path)
        if existing != contract:
            raise ContractError("campaign contract differs from its frozen inputs")
    else:
        atomic_write_json(contract_path, contract)
    preflight_path = root / "preflight.json"
    stable_preflight = {
        "schema_version": 1,
        "status": "pass",
        "attempt_id": ATTEMPT_ID,
        "plan_sha256": plan["plan_sha256"],
        "contract_sha256": contract["contract_sha256"],
        "anchor_imported_contexts": 94,
        "fresh_contexts": 8_930,
    }
    if preflight_path.exists():
        existing_preflight = read_json(preflight_path)
        existing_stable = dict(existing_preflight)
        existing_stable.pop("checked_utc", None)
        if existing_stable != stable_preflight:
            raise ContractError("published preflight record differs")
    else:
        atomic_write_json(preflight_path, {**stable_preflight, "checked_utc": utc_now()})
    return plan, contract


def verify_live_inputs(args: argparse.Namespace, contract: dict) -> None:
    source_lock = verify_checksum_manifest(args.source_root.resolve(), args.source_lock.resolve())
    if source_lock != contract["source_lock"]:
        raise ContractError("source-lock identity changed")
    if expected_contract_files(args) != contract["files"]:
        raise ContractError("campaign input identity changed")
    import_dir = args.campaign_root.resolve() / "imports" / "iris_anchor_red2_h1_p05_s16_s30"
    if sha256_file(import_dir / "frames.csv") != contract["anchor_import"]["frames_sha256"] or \
            sha256_file(import_dir / "paired.csv") != contract["anchor_import"]["paired_sha256"]:
        raise ContractError("frozen anchor import changed")


def parse_sha256s(root: Path) -> list[tuple[str, Path]]:
    path = root / "SHA256SUMS"
    if not path.is_file():
        raise ContractError(f"missing {path}")
    result = []
    seen: set[str] = set()
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw:
            continue
        try:
            expected, relative = raw.split("  ", 1)
        except ValueError as error:
            raise ContractError(f"malformed SHA256SUMS line {number}") from error
        relative_path = Path(relative)
        if relative_path.is_absolute() or ".." in relative_path.parts or relative in seen:
            raise ContractError(f"unsafe or duplicate SHA256SUMS path {relative!r}")
        seen.add(relative)
        target = root / relative_path
        if not target.is_file() or sha256_file(target) != expected:
            raise ContractError(f"job checksum mismatch for {relative}")
        result.append((expected, target))
    if not result:
        raise ContractError("empty job SHA256SUMS")
    return result


def run_validator(args: argparse.Namespace, output: Path, log_path: Path) -> None:
    command = [sys.executable, str(args.job_validator.resolve()), str(output)]
    with log_path.open("ab", buffering=0) as log:
        result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=False)
    if result.returncode != 0:
        raise ContractError(f"job validator rejected {output.name}")


def authenticate_job(args: argparse.Namespace, job: dict, output: Path) -> dict:
    run_validator(args, output, args.campaign_root.resolve() / "logs" /
                  f"{job['job_id']}-controller-validation.log")
    validation = read_json(output / "validation.json")
    completion = read_json(output / "completion.json")
    job_receipt = read_json(output / "receipt.json")
    if validation.get("status") != "pass" or validation.get("errors") != []:
        raise ContractError(f"job validation did not pass for {job['job_id']}")
    if completion.get("status") != "complete" or completion.get("job_id") != job["job_id"]:
        raise ContractError(f"job completion differs for {job['job_id']}")
    if job_receipt.get("status") != "job_complete" or job_receipt.get("job_id") != job["job_id"]:
        raise ContractError(f"job receipt differs for {job['job_id']}")
    expected = job["expected"]
    for field in ("contexts", "frame_rows", "paired_rows", "aggregate_rows"):
        if completion.get(field) != expected[field]:
            raise ContractError(f"job {field} differs for {job['job_id']}")
    checksummed = parse_sha256s(output)
    return {
        "schema_version": 1,
        "status": "authenticated",
        "attempt_id": ATTEMPT_ID,
        "job_id": job["job_id"],
        "output": str(output.resolve()),
        "contexts": expected["contexts"],
        "frame_rows": expected["frame_rows"],
        "job_receipt_sha256": sha256_file(output / "receipt.json"),
        "completion_sha256": sha256_file(output / "completion.json"),
        "validation_sha256": sha256_file(output / "validation.json"),
        "sha256sums_sha256": sha256_file(output / "SHA256SUMS"),
        "checksummed_files": len(checksummed),
    }


def status_payload(plan: dict, completed: list[str], current: str | None,
                   status: str, message: str) -> dict:
    jobs = {job["job_id"]: job for job in plan["jobs"]}
    fresh = sum(jobs[job_id]["expected"]["contexts"] for job_id in completed)
    return {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "status": status,
        "message": message,
        "updated_utc": utc_now(),
        "plan_sha256": plan["plan_sha256"],
        "jobs": {"complete": len(completed), "total": 12,
                 "pending": 12 - len(completed), "current": current},
        "contexts": {"fresh_complete": fresh, "fresh_total": 8_930,
                     "imported_complete": 94, "logical_complete": fresh + 94,
                     "logical_total": 9_024},
        "anchor_benefit_gate": "failed",
        "paper_claim_authorized": False,
    }


def publish_state(root: Path, plan: dict, completed: list[str], current: str | None,
                  status: str, message: str, extra: dict | None = None) -> None:
    payload = status_payload(plan, completed, current, status, message)
    atomic_write_json(root / "status.json", payload)
    state = {**payload, "controller_pid": os.getpid(), "completed_job_ids": completed}
    if extra:
        state.update(extra)
    atomic_write_json(root / "state.json", state)


def signal_handler(signum: int, _frame: object) -> None:
    global STOP_SIGNAL
    STOP_SIGNAL = signum


def run_child(command: list[str], log_path: Path, environment: dict[str, str],
              timeout_seconds: float) -> int:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with log_path.open("ab", buffering=0) as log:
        log.write(f"\n[{utc_now()}] command: {json.dumps(command)}\n".encode())
        process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, env=environment)
        started = time.monotonic()
        while True:
            result = process.poll()
            if result is not None:
                return result
            if STOP_SIGNAL is not None:
                process.terminate()
                try:
                    return process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    process.kill()
                    return process.wait()
            if time.monotonic() - started > timeout_seconds:
                log.write(f"[{utc_now()}] curve timeout\n".encode())
                process.terminate()
                try:
                    return process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    process.kill()
                    return process.wait()
            time.sleep(0.5)


def preserve_partial(root: Path, work: Path, job_id: str, reason: str) -> str | None:
    if not work.exists():
        return None
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    target = root / "partials" / f"{job_id}-{stamp}"
    os.replace(work, target)
    atomic_write_json(target / "partial.json", {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "job_id": job_id,
        "reason": reason,
        "preserved_utc": utc_now(),
    })
    return str(target.relative_to(root))


def job_command(args: argparse.Namespace, job: dict, output: Path) -> list[str]:
    config = args.source_root.resolve() / job["config_relative"]
    return [
        args.julia,
        "--startup-file=no",
        "--history-file=no",
        "--threads=1",
        f"--project={args.project.resolve()}",
        str(args.runner.resolve()),
        str(config),
        str(args.data_root.resolve()),
        str(output),
        job["pilot_id"],
        str(job["capture"]),
        "1",
        "--frames=1:47",
        "--snrs=" + ",".join(str(value) for value in job["snr_db"]),
        "--receivers=" + ",".join(RECEIVERS),
        "--source-lock=" + str(args.source_lock.resolve()),
    ]


def completed_jobs(args: argparse.Namespace, plan: dict) -> list[str]:
    root = args.campaign_root.resolve()
    completed = []
    for job in plan["jobs"]:
        receipt_path = root / "receipts" / f"{job['job_id']}.json"
        output = root / "jobs" / job["job_id"]
        if not receipt_path.exists():
            if output.exists():
                recovered = authenticate_job(args, job, output)
                recovered["output"] = str(output.resolve())
                recovered["authenticated_utc"] = utc_now()
                atomic_write_json(receipt_path, recovered)
                completed.append(job["job_id"])
            continue
        if not output.is_dir():
            raise ContractError(f"controller receipt lacks job output: {job['job_id']}")
        expected = authenticate_job(args, job, output)
        existing = read_json(receipt_path)
        stable = dict(existing)
        stable.pop("authenticated_utc", None)
        if stable != expected:
            raise ContractError(f"controller receipt differs for {job['job_id']}")
        completed.append(job["job_id"])
    return completed


def finalize(args: argparse.Namespace) -> None:
    command = [sys.executable, str(args.campaign_validator.resolve()),
               "--finalize", str(args.campaign_root.resolve())]
    result = run_child(command, args.campaign_root.resolve() / "logs" / "finalize.log",
                       os.environ.copy(), 1800)
    if result != 0:
        raise ContractError("campaign finalization failed")
    validation = read_json(args.campaign_root.resolve() / "validation.json")
    if validation.get("status") != "pass" or validation.get("errors") != []:
        raise ContractError("campaign validation did not pass")


def run_campaign(args: argparse.Namespace, plan: dict, contract: dict) -> None:
    root = args.campaign_root.resolve()
    args.lock_file.parent.mkdir(parents=True, exist_ok=True)
    with args.lock_file.open("a+") as lock:
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ContractError(f"scientific-work lock is held: {args.lock_file}") from error
        signal.signal(signal.SIGTERM, signal_handler)
        signal.signal(signal.SIGINT, signal_handler)
        verify_live_inputs(args, contract)
        completed = completed_jobs(args, plan)
        preserved: list[str] = []
        for path in sorted((root / "jobs").glob(".work-*")):
            moved = preserve_partial(root, path, path.name.removeprefix(".work-"),
                                     "orphaned work directory found on resume")
            if moved:
                preserved.append(moved)
        publish_state(root, plan, completed, None, "running",
                      "authenticated anchor import and selecting next fresh curve",
                      {"preserved_partials": preserved})
        environment = os.environ.copy()
        environment.update({
            "JULIA_NUM_THREADS": "1",
            "OPENBLAS_NUM_THREADS": "1",
            "OMP_NUM_THREADS": "1",
            "MKL_NUM_THREADS": "1",
            "PYTHON": sys.executable,
        })
        for job in plan["jobs"]:
            job_id = job["job_id"]
            if job_id in completed:
                continue
            if STOP_SIGNAL is not None:
                publish_state(root, plan, completed, None, "paused",
                              f"stop requested by signal {STOP_SIGNAL}",
                              {"preserved_partials": preserved})
                return
            verify_live_inputs(args, contract)
            work = root / "jobs" / f".work-{job_id}-{os.getpid()}"
            output = root / "jobs" / job_id
            if work.exists() or output.exists():
                raise ContractError(f"pending job path already exists for {job_id}")
            publish_state(root, plan, completed, job_id, "running",
                          f"running fresh curve {job['index']} of 12",
                          {"preserved_partials": preserved})
            result = run_child(job_command(args, job, work), root / "logs" / f"{job_id}.log",
                               environment, args.curve_timeout)
            if STOP_SIGNAL is not None:
                moved = preserve_partial(root, work, job_id,
                                         f"interrupted by signal {STOP_SIGNAL}")
                if moved:
                    preserved.append(moved)
                publish_state(root, plan, completed, job_id, "paused",
                              f"curve interrupted by signal {STOP_SIGNAL}; partial preserved",
                              {"preserved_partials": preserved})
                return
            if result != 0:
                moved = preserve_partial(root, work, job_id,
                                         f"curve process exited with status {result}")
                if moved:
                    preserved.append(moved)
                publish_state(root, plan, completed, job_id, "failed",
                              f"curve process exited with status {result}",
                              {"preserved_partials": preserved})
                raise ContractError(f"curve {job_id} exited with status {result}")
            receipt = authenticate_job(args, job, work)
            os.replace(work, output)
            receipt["output"] = str(output.resolve())
            receipt["authenticated_utc"] = utc_now()
            atomic_write_json(root / "receipts" / f"{job_id}.json", receipt)
            completed.append(job_id)
            verify_live_inputs(args, contract)
            publish_state(root, plan, completed, None, "running",
                          f"validated fresh curve {len(completed)} of 12",
                          {"preserved_partials": preserved})
        publish_state(root, plan, completed, None, "finalizing",
                      "all fresh curves validated; building the full matrix",
                      {"preserved_partials": preserved})
        finalize(args)
        publish_state(root, plan, completed, None, "complete",
                      "full matrix aggregation and validation passed",
                      {"preserved_partials": preserved})


def parse_arguments(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--preflight", action="store_true")
    mode.add_argument("--run", action="store_true")
    parser.add_argument("--campaign-root", type=Path, default=DEFAULT_CAMPAIGN_ROOT)
    parser.add_argument("--source-root", type=Path, default=SOURCE_ROOT)
    parser.add_argument("--source-lock", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=DEFAULT_PROJECT)
    parser.add_argument("--anchor-root", type=Path, default=DEFAULT_ANCHOR_ROOT)
    parser.add_argument("--data-root", type=Path, default=DEFAULT_DATA_ROOT)
    parser.add_argument("--runner", type=Path, default=SCRIPT_DIR / "run_curve_job.jl")
    parser.add_argument("--job-validator", type=Path, default=SCRIPT_DIR / "validate_job.py")
    parser.add_argument("--campaign-validator", type=Path,
                        default=SCRIPT_DIR / "validate_campaign.py")
    parser.add_argument("--lock-file", type=Path, default=SHARED_LOCK)
    parser.add_argument("--julia", default="julia")
    parser.add_argument("--curve-timeout", type=float, default=21_600)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_arguments(argv)
    try:
        plan, contract = prepare(args)
        if args.preflight:
            print(json.dumps(status_payload(plan, [], None, "preflight_pass",
                                            "inputs and anchor import authenticated"),
                             indent=2, sort_keys=True))
            return 0
        run_campaign(args, plan, contract)
        return 0
    except ContractError as error:
        print(f"campaign contract error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
