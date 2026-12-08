#!/usr/bin/env python3.11
"""Resumable controller for the authenticated 9,024-case DARIA campaign.

The controller owns the single global Route-3 lock for its entire lifetime.
It starts with one Julia worker, promotes to at most two only after a healthy
terminal chunk, and preserves every partial or invalid artifact in quarantine.
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import tomllib
from typing import Any, Mapping, Sequence

from campaign_aggregate import (
    EXPECTED_CASES,
    IntegrityError,
    expected_specs,
    load_toml,
    spec_from_ordinal,
    sha256_file,
    validate_atomic_case,
    verify_campaign_provenance,
)


PINNED_JULIA = Path(
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
)
PINNED_PYTHON = Path("/usr/bin/python3.11")
GLOBAL_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
CHUNK_SIZE = 188
EXPECTED_CHUNKS = 48
THREAD_VARIABLES = (
    "JULIA_NUM_THREADS",
    "OPENBLAS_NUM_THREADS",
    "OMP_NUM_THREADS",
    "MKL_NUM_THREADS",
    "BLIS_NUM_THREADS",
    "GOTO_NUM_THREADS",
    "VECLIB_MAXIMUM_THREADS",
    "NUMEXPR_NUM_THREADS",
    "FFTW_NUM_THREADS",
)


class ControllerError(RuntimeError):
    """A controller invariant or authenticated artifact failed."""


@dataclass(frozen=True)
class Chunk:
    index: int
    ordinal_start: int
    ordinal_stop: int
    label: str

    @property
    def size(self) -> int:
        return self.ordinal_stop - self.ordinal_start + 1


@dataclass
class RunningWorker:
    chunk: Chunk
    worker_index: int
    process: subprocess.Popen[bytes]
    log_handle: Any
    log_path: Path
    started_monotonic: float
    completed_before: int
    peak_rss_mib: float = 0.0


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def canonical_chunks() -> tuple[Chunk, ...]:
    chunks: list[Chunk] = []
    for index, start in enumerate(range(1, EXPECTED_CASES + 1, CHUNK_SIZE), 1):
        stop = min(start + CHUNK_SIZE - 1, EXPECTED_CASES)
        chunks.append(
            Chunk(index, start, stop, f"ordinal-{start:04d}-{stop:04d}")
        )
    if len(chunks) != EXPECTED_CHUNKS:
        raise ControllerError(f"canonical chunk count differs: {len(chunks)}")
    flattened = [
        ordinal
        for chunk in chunks
        for ordinal in range(chunk.ordinal_start, chunk.ordinal_stop + 1)
    ]
    if flattened != list(range(1, EXPECTED_CASES + 1)):
        raise ControllerError("canonical chunks do not cover each ordinal once")
    # 188 = 4 complete 47-frame SNR cells. No chunk crosses a capture/config.
    for chunk in chunks:
        first = spec_from_ordinal(chunk.ordinal_start)
        last = spec_from_ordinal(chunk.ordinal_stop)
        if chunk.size != CHUNK_SIZE or (
            first.configuration != last.configuration
            or first.capture != last.capture
        ):
            raise ControllerError(f"chunk boundary differs: {chunk.label}")
    return tuple(chunks)


def _fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def write_json_atomic(path: Path, value: Any, *, replace: bool = True) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=path.name + ".staging-", dir=path.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(value, handle, sort_keys=True, indent=2)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        if not replace and path.exists():
            raise FileExistsError(path)
        os.replace(temporary, path)
        _fsync_directory(path.parent)
    except BaseException:
        # Do not unlink failed staging evidence. Resume moves it to quarantine.
        raise


def emit(event: str, **values: Any) -> None:
    print(
        json.dumps({"event": event, "utc": utc_now(), **values}, sort_keys=True),
        flush=True,
    )


def read_manifest(campaign: Path) -> tuple[dict[str, Any], Path]:
    campaign = campaign.resolve(strict=True)
    manifest_path = campaign / "campaign.toml"
    try:
        manifest = load_toml(manifest_path)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise ControllerError(f"invalid campaign manifest: {error}") from error
    if manifest.get("schema_version") != 1 or manifest.get("status") != "prepared":
        raise ControllerError("campaign must be a schema-1 prepared campaign")
    if not str(manifest.get("attempt_id", "")).strip():
        raise ControllerError("campaign attempt ID is absent")
    population = manifest.get("population", {})
    execution = manifest.get("execution", {})
    required = {
        "population.expected_cases": (population.get("expected_cases"), EXPECTED_CASES),
        "population.expected_cells": (population.get("expected_cells"), 192),
        "execution.initial_workers": (execution.get("initial_workers"), 1),
        "execution.maximum_workers": (execution.get("maximum_workers"), 1),
        "execution.threads_per_worker": (execution.get("threads_per_worker"), 1),
        "execution.second_worker_min_available_mib": (
            execution.get("second_worker_min_available_mib"),
            65536,
        ),
        "execution.cases_per_chunk": (execution.get("cases_per_chunk"), CHUNK_SIZE),
        "execution.expected_chunks": (execution.get("expected_chunks"), EXPECTED_CHUNKS),
        "execution.chunks_per_pilot_capture": (
            execution.get("chunks_per_pilot_capture"),
            4,
        ),
        "execution.atomic_per_case": (execution.get("atomic_per_case"), True),
        "execution.crc_filters_ber": (execution.get("crc_filters_ber"), False),
    }
    for label, (actual, expected) in required.items():
        if actual != expected:
            raise ControllerError(f"{label} differs: {actual!r} != {expected!r}")
    gate = manifest.get("full_performance_gate", {})
    gate_required = {
        "all_cases_required": EXPECTED_CASES,
        "comparison_reference": "old DARIA only",
        "matched_full_objective_baseline_available": False,
        "provisional_old_daria_only": True,
        "aggregate_error_multiplier_numerator": 105,
        "aggregate_error_multiplier_denominator": 100,
        "candidate_strict_successes_are_diagnostic": True,
        "per_cell_errors_are_diagnostic": True,
    }
    for key, expected in gate_required.items():
        if gate.get(key) != expected:
            raise ControllerError(f"full-performance gate {key} differs")
    try:
        verify_campaign_provenance(campaign, manifest)
    except IntegrityError as error:
        raise ControllerError(str(error)) from error
    return manifest, manifest_path


def plan_record(campaign: Path, manifest: Mapping[str, Any]) -> dict[str, Any]:
    return {
        "schema_version": 1,
        "attempt_id": manifest["attempt_id"],
        "campaign": str(campaign),
        "campaign_manifest_sha256": sha256_file(campaign / "campaign.toml"),
        "expected_cases": EXPECTED_CASES,
        "chunk_size": CHUNK_SIZE,
        "expected_chunks": EXPECTED_CHUNKS,
        "chunks": [asdict(chunk) for chunk in canonical_chunks()],
    }


def prepare_plan(
    campaign: Path, manifest: Mapping[str, Any], *, resume: bool
) -> dict[str, Any]:
    path = campaign / "controller" / "plan.json"
    expected = plan_record(campaign, manifest)
    if path.exists():
        try:
            actual = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise ControllerError(f"controller plan is invalid: {error}") from error
        if actual != expected:
            raise ControllerError("controller plan differs from canonical plan")
        if not resume:
            raise ControllerError("controller plan exists; use resume, not run")
    else:
        if resume:
            raise ControllerError("controller plan is absent; use run, not resume")
        write_json_atomic(path, expected, replace=False)
    return expected


def _inside(path: Path, root: Path) -> bool:
    try:
        path.absolute().relative_to(root.absolute())
        return True
    except ValueError:
        return False


def quarantine_path(campaign: Path, path: Path, reason: str) -> Path:
    """Atomically move evidence into quarantine; never delete or overwrite it."""

    if not path.exists() and not path.is_symlink():
        raise FileNotFoundError(path)
    if not _inside(path, campaign) or path == campaign:
        raise ControllerError(f"refusing to quarantine outside campaign: {path}")
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    root = campaign / "quarantine" / stamp
    root.mkdir(parents=True, exist_ok=False)
    try:
        relative = path.absolute().relative_to(campaign.absolute())
        destination = root / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        os.replace(path, destination)
        write_json_atomic(
            root / "quarantine.json",
            {
                "schema_version": 1,
                "quarantined_utc": utc_now(),
                "reason": reason,
                "original": str(path),
                "preserved": str(destination),
            },
            replace=False,
        )
        _fsync_directory(root)
        emit("quarantined", original=str(path), preserved=str(destination), reason=reason)
        return destination
    except BaseException:
        # If the rename already happened, the newly created quarantine root is
        # itself durable evidence and is intentionally retained.
        raise


def archive_stop_request(campaign: Path) -> None:
    request = campaign / "control" / "STOP.json"
    if not request.exists():
        return
    history = campaign / "control" / "history"
    history.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    destination = history / f"STOP.{stamp}.json"
    os.replace(request, destination)
    _fsync_directory(history)
    emit("stop_request_archived", path=str(destination))


def validate_chunk_receipt(
    campaign: Path, chunk: Chunk, attempt_id: str
) -> tuple[bool, str]:
    path = campaign / "chunks" / f"{chunk.label}.toml"
    if not path.is_file():
        return False, "absent"
    try:
        receipt = load_toml(path)
    except (OSError, tomllib.TOMLDecodeError) as error:
        return False, f"invalid TOML: {error}"
    expected = {
        "schema_version": 1,
        "status": "finished",
        "attempt_id": attempt_id,
        "chunk_label": chunk.label,
        "ordinal_start": chunk.ordinal_start,
        "ordinal_stop": chunk.ordinal_stop,
        "source_identity_verified_after_chunk": True,
        "scaffold_verified_after_chunk": True,
    }
    for key, value in expected.items():
        if receipt.get(key) != value:
            return False, f"{key} differs"
    worker = receipt.get("worker_index")
    completed = receipt.get("completed_new")
    skipped = receipt.get("skipped_valid")
    if worker not in (1, 2):
        return False, "worker index differs"
    if not isinstance(completed, int) or not isinstance(skipped, int):
        return False, "case counts are not integers"
    if completed < 0 or skipped < 0 or completed + skipped != chunk.size:
        return False, "case counts do not cover chunk"
    return True, "finished"


def case_valid(
    campaign: Path,
    ordinal: int,
    attempt_id: str,
    hydrophone: int | None = None,
) -> tuple[bool, str]:
    if hydrophone is None:
        manifest = load_toml(campaign / "campaign.toml")
        hydrophone = int(manifest.get("population", {}).get("hydrophone", 0))
    spec = spec_from_ordinal(ordinal, hydrophone)
    root = campaign / spec.relative_directory
    if not root.exists():
        return False, "absent"
    try:
        validate_atomic_case(campaign, spec, attempt_id, verify_hashes=True)
    except (FileNotFoundError, IntegrityError, OSError) as error:
        return False, str(error)
    return True, "atomic"


def inspect_cases(
    campaign: Path, attempt_id: str
) -> tuple[set[int], list[tuple[Path, str]]]:
    valid: set[int] = set()
    invalid: list[tuple[Path, str]] = []
    manifest = load_toml(campaign / "campaign.toml")
    hydrophone = int(manifest.get("population", {}).get("hydrophone", 0))
    for spec in expected_specs(hydrophone):
        root = campaign / spec.relative_directory
        if not root.exists():
            continue
        okay, reason = case_valid(
            campaign, spec.ordinal, attempt_id, hydrophone=hydrophone
        )
        if okay:
            valid.add(spec.ordinal)
        else:
            invalid.append((root, reason))
    return valid, invalid


def recover_campaign(
    campaign: Path, chunks: Sequence[Chunk], attempt_id: str
) -> tuple[set[int], set[str]]:
    # Preserve interrupted staging trees first so they cannot block a retry.
    staging_paths = sorted(
        (
            path
            for root in (campaign / "cases", campaign / "chunks", campaign / "controller")
            if root.exists()
            for path in root.rglob("*.staging-*")
        ),
        key=lambda path: len(path.parts),
        reverse=True,
    )
    for path in staging_paths:
        if path.exists():
            quarantine_path(campaign, path, "interrupted staging artifact")

    valid_ordinals, invalid_cases = inspect_cases(campaign, attempt_id)
    for path, reason in invalid_cases:
        if path.exists():
            quarantine_path(campaign, path, f"invalid non-atomic case: {reason}")
    if invalid_cases:
        valid_ordinals, remaining = inspect_cases(campaign, attempt_id)
        if remaining:
            raise ControllerError("invalid cases remained after quarantine")

    finished: set[str] = set()
    for chunk in chunks:
        receipt_path = campaign / "chunks" / f"{chunk.label}.toml"
        valid_receipt, reason = validate_chunk_receipt(campaign, chunk, attempt_id)
        all_cases = all(
            ordinal in valid_ordinals
            for ordinal in range(chunk.ordinal_start, chunk.ordinal_stop + 1)
        )
        if valid_receipt and all_cases:
            finished.add(chunk.label)
        elif receipt_path.exists():
            quarantine_path(
                campaign,
                receipt_path,
                f"invalid or premature chunk receipt: {reason}; all_cases={all_cases}",
            )
    return valid_ordinals, finished


def manifest_paths(
    campaign: Path, manifest: Mapping[str, Any]
) -> dict[str, Path]:
    harness = manifest["harness"]
    scaffold = Path(manifest["scaffold"]["path"]).resolve(strict=True)
    scaffold_manifest = load_toml(scaffold / "campaign.toml")
    environment = (
        scaffold / scaffold_manifest["paths"]["frozen_environment"]
    ).resolve(strict=True)
    result = {
        "candidate": Path(manifest["candidate"]["path"]).resolve(strict=True),
        "worker": Path(harness["campaign_worker"]).resolve(strict=True),
        "aggregate": Path(harness["campaign_aggregate"]).resolve(strict=True),
        "scaffold": scaffold,
        "environment": environment,
    }
    if not environment.is_dir():
        raise ControllerError(f"frozen Julia environment is absent: {environment}")
    if campaign != (campaign / "campaign.toml").parent:
        raise ControllerError("campaign path normalization failed")
    return result


def worker_environment() -> dict[str, str]:
    environment = dict(os.environ)
    for name in THREAD_VARIABLES:
        environment[name] = "1"
    environment["OMP_DYNAMIC"] = "FALSE"
    environment["MKL_DYNAMIC"] = "FALSE"
    return environment


def worker_command(
    campaign: Path,
    manifest: Mapping[str, Any],
    paths: Mapping[str, Path],
    chunk: Chunk,
    worker_index: int,
    rss_limit_mib: int,
) -> list[str]:
    candidate = manifest["candidate"]
    command = [
        str(PINNED_JULIA),
        "--startup-file=no",
        "--history-file=no",
        f"--project={paths['environment']}",
        str(paths["worker"]),
        "--campaign",
        str(campaign),
        "--scaffold",
        str(paths["scaffold"]),
        "--candidate-source",
        str(paths["candidate"]),
        "--source-sha256",
        str(candidate["sha256"]),
        "--attempt-id",
        str(manifest["attempt_id"]),
        "--ordinal-start",
        str(chunk.ordinal_start),
        "--ordinal-stop",
        str(chunk.ordinal_stop),
        "--chunk-label",
        chunk.label,
        "--worker-index",
        str(worker_index),
        "--outer-updates",
        str(candidate["outer_updates"]),
        "--time-limit",
        str(candidate["time_limit_seconds"]),
        "--bit-kkt-tolerance",
        str(candidate["bit_kkt_tolerance"]),
        "--bit-max-sweeps",
        str(candidate["bit_max_sweeps"]),
        "--channel-kkt-tolerance",
        str(candidate["channel_kkt_tolerance"]),
        "--rss-limit-mib",
        str(rss_limit_mib),
    ]
    for name, value in sorted(candidate["config"].items()):
        command.extend(("--config", f"{name}={value}"))
    return command


def read_rss_mib(pid: int) -> float:
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return float(line.split()[1]) / 1024.0
    except (FileNotFoundError, ProcessLookupError, PermissionError, ValueError):
        return 0.0
    return 0.0


def available_memory_mib() -> float:
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            if line.startswith("MemAvailable:"):
                return float(line.split()[1]) / 1024.0
    except (OSError, ValueError):
        return 0.0
    return 0.0


def terminate_worker(worker: RunningWorker, grace_seconds: float = 10.0) -> None:
    if worker.process.poll() is not None:
        return
    try:
        os.killpg(worker.process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.monotonic() + grace_seconds
    while worker.process.poll() is None and time.monotonic() < deadline:
        time.sleep(0.2)
    if worker.process.poll() is None:
        try:
            os.killpg(worker.process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        worker.process.wait(timeout=5)


def acquire_global_lock() -> int:
    descriptor = os.open(GLOBAL_LOCK, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError as error:
        os.close(descriptor)
        raise ControllerError(
            f"another Route-3 process owns {GLOBAL_LOCK}"
        ) from error
    return descriptor


def status_path(campaign: Path) -> Path:
    return campaign / "controller" / "status.json"


def write_status(campaign: Path, state: str, **values: Any) -> dict[str, Any]:
    record = {
        "schema_version": 1,
        "campaign": str(campaign),
        "controller_pid": os.getpid(),
        "state": state,
        "updated_utc": utc_now(),
        **values,
    }
    write_json_atomic(status_path(campaign), record)
    return record


def count_valid_in_chunk(campaign: Path, chunk: Chunk, attempt_id: str) -> int:
    return sum(
        case_valid(campaign, ordinal, attempt_id)[0]
        for ordinal in range(chunk.ordinal_start, chunk.ordinal_stop + 1)
    )


def valid_ordinals_in_chunk(
    campaign: Path, chunk: Chunk, attempt_id: str
) -> set[int]:
    return {
        ordinal
        for ordinal in range(chunk.ordinal_start, chunk.ordinal_stop + 1)
        if case_valid(campaign, ordinal, attempt_id)[0]
    }


def launch_worker(
    campaign: Path,
    manifest: Mapping[str, Any],
    paths: Mapping[str, Path],
    chunk: Chunk,
    worker_index: int,
    lock_descriptor: int,
    rss_limit_mib: int,
) -> RunningWorker:
    log_path = (
        campaign
        / "logs"
        / (
            f"controller-{os.getpid()}-{chunk.label}-worker{worker_index}-"
            f"attempt-{time.time_ns()}.log"
        )
    )
    log_handle = log_path.open("xb", buffering=0)
    command = worker_command(
        campaign, manifest, paths, chunk, worker_index, rss_limit_mib
    )
    completed_before = count_valid_in_chunk(
        campaign, chunk, str(manifest["attempt_id"])
    )
    try:
        process = subprocess.Popen(
            command,
            cwd=paths["worker"].parent,
            env=worker_environment(),
            stdin=subprocess.DEVNULL,
            stdout=log_handle,
            stderr=subprocess.STDOUT,
            start_new_session=True,
            close_fds=True,
            pass_fds=(lock_descriptor,),
        )
    except BaseException:
        log_handle.close()
        raise
    emit(
        "worker_started",
        pid=process.pid,
        worker_index=worker_index,
        chunk=chunk.label,
        log=str(log_path),
    )
    return RunningWorker(
        chunk,
        worker_index,
        process,
        log_handle,
        log_path,
        time.monotonic(),
        completed_before,
    )


def _process_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def aggregate_final(
    campaign: Path, paths: Mapping[str, Path], lock_descriptor: int
) -> tuple[str, int]:
    destination = campaign / "aggregation" / "final"

    def authenticated_final() -> str:
        completion = destination / "completion.json"
        record = json.loads(completion.read_text(encoding="utf-8"))
        if record.get("schema_version") != 1:
            raise ControllerError("final aggregation schema differs")
        status = str(record["status"])
        if status not in (
            "complete_passed", "complete_failed", "integrity_failed", "incomplete"
        ):
            raise ControllerError(f"unknown final aggregation status: {status}")
        hashes = record["artifact_sha256"]
        expected_artifacts = {
            "summary.json",
            "frames.csv",
            "cells.csv",
            "diagnostics.json",
        }
        if set(hashes) != expected_artifacts or not all(
            (destination / name).is_file()
            and sha256_file(destination / name) == expected
            for name, expected in hashes.items()
        ):
            raise ControllerError("final aggregation artifacts differ")
        return status

    returncodes = {
        "complete_passed": 0,
        "complete_failed": 2,
        "integrity_failed": 3,
        "incomplete": 3,
    }
    if destination.exists():
        try:
            status = authenticated_final()
            return status, returncodes[status]
        except (OSError, KeyError, TypeError, json.JSONDecodeError, ControllerError):
            pass
        quarantine_path(campaign, destination, "invalid prior final aggregation")
    log_path = campaign / "logs" / f"aggregation-{os.getpid()}.log"
    with log_path.open("xb", buffering=0) as log_handle:
        process = subprocess.run(
            [
                str(PINNED_PYTHON),
                str(paths["aggregate"]),
                "--campaign",
                str(campaign),
                "--out",
                str(destination),
            ],
            cwd=paths["aggregate"].parent,
            stdin=subprocess.DEVNULL,
            stdout=log_handle,
            stderr=subprocess.STDOUT,
            close_fds=True,
            pass_fds=(lock_descriptor,),
            check=False,
        )
    if process.returncode in (0, 2, 3):
        try:
            status = authenticated_final()
        except (OSError, KeyError, TypeError, json.JSONDecodeError) as error:
            raise ControllerError(
                f"final aggregation receipt is invalid; see {log_path}"
            ) from error
        if returncodes[status] != process.returncode:
            raise ControllerError(
                f"final aggregation status/exit differ: {status}/"
                f"{process.returncode}; see {log_path}"
            )
        return status, process.returncode
    raise ControllerError(
        f"final aggregation failed with {process.returncode}; see {log_path}"
    )


def run_controller(campaign: Path, args: argparse.Namespace, *, resume: bool) -> int:
    campaign = campaign.resolve(strict=True)
    lock_descriptor = acquire_global_lock()
    running: dict[int, RunningWorker] = {}
    stop_signal = False

    def handle_signal(signum: int, _frame: Any) -> None:
        nonlocal stop_signal
        stop_signal = True
        emit("controller_signal", signal=signum)

    old_handlers = {
        signum: signal.signal(signum, handle_signal)
        for signum in (signal.SIGINT, signal.SIGTERM)
    }
    try:
        manifest, _ = read_manifest(campaign)
        execution = manifest["execution"]
        if args.second_worker_min_available_mib != execution[
            "second_worker_min_available_mib"
        ]:
            raise ControllerError(
                "second-worker threshold differs from the prepared policy"
            )
        prepare_plan(campaign, manifest, resume=resume)
        if resume:
            archive_stop_request(campaign)
        elif (campaign / "control" / "STOP.json").exists():
            raise ControllerError("STOP request exists; use resume to archive it")
        chunks = canonical_chunks()
        paths = manifest_paths(campaign, manifest)
        valid_ordinals, finished = recover_campaign(
            campaign, chunks, str(manifest["attempt_id"])
        )
        pending = [chunk for chunk in chunks if chunk.label not in finished]
        maximum_workers = int(execution["maximum_workers"])
        worker_limit = 1
        first_terminal_chunk_seen = bool(finished)
        last_status_write = 0.0
        failure = ""
        terminal_state = "running"
        emit(
            "controller_started",
            campaign=str(campaign),
            resume=resume,
            completed_cases=len(valid_ordinals),
            completed_chunks=len(finished),
            pending_chunks=len(pending),
        )

        while pending or running:
            stop_request = campaign / "control" / "STOP.json"
            if stop_signal or stop_request.exists():
                terminal_state = "stopped_resumable"
                failure = "signal" if stop_signal else "STOP request"
                break

            available_slots = [index for index in range(1, worker_limit + 1) if index not in running]
            while pending and available_slots:
                index = available_slots.pop(0)
                chunk = pending.pop(0)
                running[index] = launch_worker(
                    campaign,
                    manifest,
                    paths,
                    chunk,
                    index,
                    lock_descriptor,
                    args.rss_limit_mib,
                )

            memory_available = available_memory_mib()
            for worker in running.values():
                worker.peak_rss_mib = max(
                    worker.peak_rss_mib, read_rss_mib(worker.process.pid)
                )
            over_limit = [
                worker
                for worker in running.values()
                if worker.peak_rss_mib > args.hard_rss_mib
            ]
            if over_limit or (
                memory_available > 0
                and memory_available < args.minimum_available_mib
            ):
                terminal_state = "memory_guard_stopped_resumable"
                failure = (
                    "worker RSS hard limit exceeded"
                    if over_limit
                    else "system MemAvailable guard reached"
                )
                break

            finished_workers: list[tuple[int, RunningWorker, int]] = []
            for index, worker in list(running.items()):
                returncode = worker.process.poll()
                if returncode is not None:
                    worker.log_handle.close()
                    finished_workers.append((index, worker, returncode))
                    del running[index]

            for index, worker, returncode in finished_workers:
                emit(
                    "worker_finished",
                    chunk=worker.chunk.label,
                    worker_index=index,
                    returncode=returncode,
                    peak_rss_mib=round(worker.peak_rss_mib, 3),
                    elapsed_seconds=round(
                        time.monotonic() - worker.started_monotonic, 3
                    ),
                )
                if returncode == 0:
                    receipt_ok, reason = validate_chunk_receipt(
                        campaign, worker.chunk, str(manifest["attempt_id"])
                    )
                    completed_after = count_valid_in_chunk(
                        campaign, worker.chunk, str(manifest["attempt_id"])
                    )
                    if not receipt_ok or completed_after != worker.chunk.size:
                        terminal_state = "infrastructure_failure_resumable"
                        failure = (
                            f"worker returned 0 without a terminal chunk: "
                            f"{worker.chunk.label}: {reason}; cases={completed_after}"
                        )
                        break
                    finished.add(worker.chunk.label)
                    valid_ordinals.update(
                        range(
                            worker.chunk.ordinal_start,
                            worker.chunk.ordinal_stop + 1,
                        )
                    )
                    if not first_terminal_chunk_seen:
                        first_terminal_chunk_seen = True
                        if (
                            maximum_workers >= 2
                            and
                            worker.peak_rss_mib <= args.rss_limit_mib
                            and memory_available
                            >= args.second_worker_min_available_mib
                        ):
                            worker_limit = 2
                            emit(
                                "worker_limit_promoted",
                                workers=2,
                                first_chunk_peak_rss_mib=round(
                                    worker.peak_rss_mib, 3
                                ),
                                available_memory_mib=round(memory_available, 3),
                            )
                elif returncode == 75:
                    valid_after = valid_ordinals_in_chunk(
                        campaign, worker.chunk, str(manifest["attempt_id"])
                    )
                    completed_after = len(valid_after)
                    if completed_after <= worker.completed_before:
                        terminal_state = "infrastructure_failure_resumable"
                        failure = (
                            f"bounded restart made no atomic progress: "
                            f"{worker.chunk.label}"
                        )
                        break
                    pending.insert(0, worker.chunk)
                    valid_ordinals.update(valid_after)
                else:
                    terminal_state = "infrastructure_failure_resumable"
                    failure = (
                        f"worker {index} failed with {returncode}: "
                        f"{worker.chunk.label}; log={worker.log_path}"
                    )
                    break
            if terminal_state != "running":
                break

            now = time.monotonic()
            if now - last_status_write >= args.status_interval_seconds:
                write_status(
                    campaign,
                    "running",
                    attempt_id=manifest["attempt_id"],
                    completed_cases=len(valid_ordinals),
                    completed_cases_basis="authenticated_at_last_checkpoint",
                    expected_cases=EXPECTED_CASES,
                    completed_chunks=len(finished),
                    expected_chunks=EXPECTED_CHUNKS,
                    pending_chunks=len(pending),
                    worker_limit=worker_limit,
                    active_workers=[
                        {
                            "worker_index": index,
                            "pid": worker.process.pid,
                            "chunk": worker.chunk.label,
                            "rss_mib": round(
                                read_rss_mib(worker.process.pid), 3
                            ),
                            "peak_rss_mib": round(worker.peak_rss_mib, 3),
                            "log": str(worker.log_path),
                        }
                        for index, worker in sorted(running.items())
                    ],
                    available_memory_mib=round(memory_available, 3),
                )
                last_status_write = now
            time.sleep(args.poll_seconds)

        if terminal_state != "running":
            for worker in running.values():
                terminate_worker(worker)
                worker.log_handle.close()
            write_status(
                campaign,
                terminal_state,
                attempt_id=manifest["attempt_id"],
                completed_cases=len(valid_ordinals),
                completed_cases_basis="authenticated_at_last_checkpoint",
                expected_cases=EXPECTED_CASES,
                completed_chunks=len(finished),
                expected_chunks=EXPECTED_CHUNKS,
                failure=failure,
                resumable=True,
            )
            emit("controller_stopped", state=terminal_state, reason=failure)
            return 75 if terminal_state.startswith("stopped") else 70

        aggregate_state, returncode = aggregate_final(
            campaign, paths, lock_descriptor
        )
        write_status(
            campaign,
            aggregate_state,
            attempt_id=manifest["attempt_id"],
            completed_cases=EXPECTED_CASES,
            completed_cases_basis="authenticated_terminal_population",
            expected_cases=EXPECTED_CASES,
            completed_chunks=EXPECTED_CHUNKS,
            expected_chunks=EXPECTED_CHUNKS,
            aggregation=str(campaign / "aggregation" / "final"),
            resumable=False,
        )
        emit("campaign_finished", state=aggregate_state, returncode=returncode)
        return returncode
    finally:
        for worker in running.values():
            terminate_worker(worker)
            worker.log_handle.close()
        for signum, handler in old_handlers.items():
            signal.signal(signum, handler)
        os.close(lock_descriptor)


def read_status(campaign: Path) -> dict[str, Any]:
    path = status_path(campaign)
    if not path.is_file():
        return {
            "campaign": str(campaign),
            "state": "prepared_not_started",
            "live": False,
            "historical": False,
        }
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ControllerError(f"invalid controller status: {error}") from error
    pid = record.get("controller_pid")
    live = isinstance(pid, int) and _process_alive(pid)
    record["live"] = live
    record["historical"] = not live
    return record


def request_stop(campaign: Path, reason: str) -> int:
    campaign = campaign.resolve(strict=True)
    request = campaign / "control" / "STOP.json"
    if not request.exists():
        write_json_atomic(
            request,
            {
                "schema_version": 1,
                "requested_utc": utc_now(),
                "requesting_pid": os.getpid(),
                "reason": reason,
            },
            replace=False,
        )
    status = read_status(campaign)
    pid = status.get("controller_pid")
    signalled = False
    if status.get("live") and isinstance(pid, int):
        try:
            command = Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ")
            if (
                b"campaign_controller.py" in command
                and str(campaign).encode() in command
            ):
                os.kill(pid, signal.SIGTERM)
                signalled = True
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            pass
    emit("stop_requested", campaign=str(campaign), controller_signalled=signalled)
    return 0


def check_campaign(campaign: Path) -> dict[str, Any]:
    campaign = campaign.resolve(strict=True)
    manifest, manifest_path = read_manifest(campaign)
    chunks = canonical_chunks()
    valid, invalid = inspect_cases(campaign, str(manifest["attempt_id"]))
    finished = 0
    invalid_receipts: list[dict[str, str]] = []
    for chunk in chunks:
        path = campaign / "chunks" / f"{chunk.label}.toml"
        okay, reason = validate_chunk_receipt(
            campaign, chunk, str(manifest["attempt_id"])
        )
        if okay and all(
            ordinal in valid
            for ordinal in range(chunk.ordinal_start, chunk.ordinal_stop + 1)
        ):
            finished += 1
        elif path.exists():
            invalid_receipts.append({"path": str(path), "reason": reason})
    return {
        "schema_version": 1,
        "campaign": str(campaign),
        "attempt_id": manifest["attempt_id"],
        "campaign_manifest_sha256": sha256_file(manifest_path),
        "provenance_verified": True,
        "valid_atomic_cases": len(valid),
        "invalid_cases": [
            {"path": str(path), "reason": reason} for path, reason in invalid
        ],
        "finished_chunks": finished,
        "invalid_chunk_receipts": invalid_receipts,
        "launch_was_not_performed": True,
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    for name in ("run", "resume"):
        subparser = subparsers.add_parser(name)
        subparser.add_argument("--campaign", required=True, type=Path)
        subparser.add_argument("--rss-limit-mib", type=int, default=4600)
        subparser.add_argument("--hard-rss-mib", type=int, default=5120)
        subparser.add_argument("--minimum-available-mib", type=int, default=2048)
        subparser.add_argument(
            "--second-worker-min-available-mib", type=int, default=65536
        )
        subparser.add_argument("--poll-seconds", type=float, default=1.0)
        subparser.add_argument("--status-interval-seconds", type=float, default=5.0)
    status_parser = subparsers.add_parser("status")
    status_parser.add_argument("--campaign", required=True, type=Path)
    stop_parser = subparsers.add_parser("stop")
    stop_parser.add_argument("--campaign", required=True, type=Path)
    stop_parser.add_argument("--reason", default="operator request")
    check_parser = subparsers.add_parser("check")
    check_parser.add_argument("--campaign", required=True, type=Path)
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        if args.command == "status":
            print(json.dumps(read_status(args.campaign.resolve(strict=True)), sort_keys=True))
            return 0
        if args.command == "stop":
            return request_stop(args.campaign, args.reason)
        if args.command == "check":
            print(json.dumps(check_campaign(args.campaign), sort_keys=True))
            return 0
        if args.rss_limit_mib <= 0 or args.hard_rss_mib <= args.rss_limit_mib:
            raise ControllerError("hard RSS limit must exceed positive worker RSS limit")
        if args.poll_seconds <= 0 or args.status_interval_seconds <= 0:
            raise ControllerError("poll and status intervals must be positive")
        return run_controller(args.campaign, args, resume=args.command == "resume")
    except (ControllerError, IntegrityError, FileNotFoundError) as error:
        emit("controller_error", error=str(error))
        return 64


if __name__ == "__main__":
    raise SystemExit(main())
