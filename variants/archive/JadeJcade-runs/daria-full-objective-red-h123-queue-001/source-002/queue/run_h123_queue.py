#!/usr/bin/env python3.11
"""Durable H1 -> H2 -> H3 queue for the full-objective DARIA receiver.

The queue does not create scientific evidence itself.  It authenticates the
terminal H1 campaign, runs fresh H2/H3 anchor and screen gates, prepares each
full campaign, and delegates full execution to that campaign's frozen
controller.  A restart always derives the next stage from authenticated
artifacts; it never replaces a gate, campaign, or terminal aggregate.
"""

from __future__ import annotations

import argparse
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime, timezone
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import tomllib
from typing import Any, Iterator, Mapping, Sequence


QUEUE_ID = "DARIA-FULL-OBJECTIVE-RED-H123-QUEUE-001"
EXPECTED_CASES = 9_024
EXPECTED_CHUNKS = 48
EXPECTED_CELLS = 192
POLL_SECONDS = 30.0
GLOBAL_ROUTE_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
EXACT_PATH_UNIT = "daria-exact-ev-unscaled-h1-001.path"
EXACT_SERVICE_UNIT = "daria-exact-ev-unscaled-h1-001.service"
H1_SERVICE_UNIT = "daria-full-objective-baseline-resume-002.service"
PINNED_PYTHON = Path("/usr/bin/python3.11")
PINNED_JULIA = Path(
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
)
# The deployment keeps queue/, harness/, and generated/ as siblings.  Resolving
# from this file prevents an enabled service from returning to the mutable work
# tree after reboot.
SOURCE_ROOT = Path(__file__).resolve().parents[1]
HARNESS = SOURCE_ROOT / "harness"
GENERATED = SOURCE_ROOT / "generated"
RUNS = Path("/home/gabiel/Documents/GitHub/JadeJcade-runs")
STATE_ROOT = RUNS / "daria-full-objective-red-h123-queue-001"
H1_ROOT = (
    RUNS
    / "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001"
    / "execution-001"
    / "campaign-exec-002"
)
CANDIDATE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
)
SECOND_WORKER_MIN_AVAILABLE_MIB = 65_536
CONFIG = {
    "beta": 0.8,
    "delta": 0.926,
    "expected_variance_weight": 1.0,
    "frequency_weight": 0.2,
    "lambda": 4.0,
    "noise_subtraction": 1.0,
    "rho": 3.0,
    "temporal_weight": 1.0,
}
SCHEDULE = {
    "outer_updates": 50,
    "time_limit": 60.0,
    "bit_kkt_tolerance": 1e-8,
    "bit_max_sweeps": 50,
    "channel_kkt_tolerance": 1e-10,
}
THREAD_ENVIRONMENT = {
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
    "PYTHONDONTWRITEBYTECODE": "1",
}

PINNED_SOURCE_SHA256: dict[str, str] = {
    "README.md":
        "ab165b5c3ad09b3579f39911aa943b71aeae0cc0632184186bc0c3e445863475",
    "SHA256SUMS":
        "c393c9afe75dac20105c3f00510984dcd6291b309a4c38d7d086b477820cfe71",
    "harness/campaign_aggregate.py":
        "b3cbb9ec69d247857e7a675a49f9086bd42a1e0e197de03fdb246fcbfa010010",
    "harness/campaign_controller.py":
        "eb7284c5bd2feaf7ae88b37def2dc28df21806f4bb8e0aa883f97a97a87d2033",
    "harness/candidate.jl": CANDIDATE_SHA256,
    "harness/generate_cases_registry.py":
        "1618ffd7c3f709a34360e2bd15446412c7f27a04ffa308ec8802571f4492aa9c",
    "harness/hydrophone_launcher.py":
        "947c179f900d8ad782e03521aa0b7281daf8dfff2a08c52b35e25c7abd4b4482",
    "harness/prepare_campaign.py":
        "a2877177284485fd1c14b874597bb071fd7ee4d41a077a193909acbd8e1dc709",
    "harness/receiver_adapter.jl":
        "ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e",
    "harness/run_campaign_worker.jl":
        "17fcccd6dede20faa9af96c3bd0a5660d857a4b6cc59d789de3cd02503607468",
    "harness/run_profile.jl":
        "0e98b9926e1b172eb089c5feb0eb69fd7bc4075da8df0fd9b2c417d1f702db91",
    "harness/tests/test_campaign_harness.py":
        "ed4041aa7bdebbb5ac4305a2ed6b38573e93576a8eb5d6dc8bf3b779135a14cd",
    "generated/cases-h2.toml":
        "c6a11ddfcb6dbd0a61a102c79ed99f8d855835636bf238980a4012b739576d50",
    "generated/cases-h3.toml":
        "69a6f71370cade3b5910a38de2fceb8a84f57204f4bb7794c75dba5c8a289752",
}


@dataclass(frozen=True)
class CampaignSpec:
    tag: str
    hydrophone: int
    attempt_id: str
    scaffold: Path
    cases: Path
    trial_root: Path

    @property
    def anchor(self) -> Path:
        return self.trial_root / "anchor"

    @property
    def screen(self) -> Path:
        return self.trial_root / "screen5"

    @property
    def campaign(self) -> Path:
        return self.trial_root / "campaign"


CAMPAIGNS = (
    CampaignSpec(
        tag="h2",
        hydrophone=2,
        attempt_id=(
            "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-"
            "RED-H2-001"
        ),
        scaffold=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h2-curve-001-a1"
        ),
        cases=GENERATED / "cases-h2.toml",
        trial_root=(
            RUNS
            / "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h2-001"
            / "execution-001"
        ),
    ),
    CampaignSpec(
        tag="h3",
        hydrophone=3,
        attempt_id=(
            "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-"
            "RED-H3-001"
        ),
        scaffold=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h3-curve-001-a1"
        ),
        cases=GENERATED / "cases-h3.toml",
        trial_root=(
            RUNS
            / "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h3-001"
            / "execution-001"
        ),
    ),
)


class QueueError(RuntimeError):
    def __init__(self, kind: str, message: str):
        super().__init__(message)
        self.kind = kind


class QueueInterrupted(RuntimeError):
    pass


class RetryableQueueError(RuntimeError):
    """Operational stop that is safe to resume without replacing evidence."""


class QueuePaused(RuntimeError):
    """An operator-requested campaign stop; do not auto-restart."""


@dataclass(frozen=True)
class TerminalRecord:
    status: str
    completion_sha256: str
    summary_sha256: str


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise QueueError("integrity", f"cannot parse JSON {path}: {error}") from error
    if not isinstance(value, dict):
        raise QueueError("integrity", f"JSON root is not an object: {path}")
    return value


def load_toml(path: Path) -> dict[str, Any]:
    try:
        with path.open("rb") as handle:
            return tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise QueueError("integrity", f"cannot parse TOML {path}: {error}") from error


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def atomic_bytes(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{path.name}.", dir=path.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
        fsync_directory(path.parent)
    except BaseException:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass
        raise


def json_default(value: Any) -> str:
    if isinstance(value, Path):
        return str(value)
    raise TypeError(
        f"object of type {type(value).__name__} is not JSON serializable"
    )


def atomic_json(path: Path, value: Mapping[str, Any]) -> None:
    atomic_bytes(
        path,
        (
            json.dumps(value, default=json_default, indent=2, sort_keys=True)
            + "\n"
        ).encode("utf-8"),
    )


def append_json_event(path: Path, value: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = (
        json.dumps(value, default=json_default, sort_keys=True) + "\n"
    ).encode("utf-8")
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
    try:
        written = os.write(descriptor, payload)
        if written != len(payload):
            raise OSError(f"short event write: {written} != {len(payload)}")
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def require(condition: bool, kind: str, message: str) -> None:
    if not condition:
        raise QueueError(kind, message)


def import_prepare_module():
    path = HARNESS / "prepare_campaign.py"
    module_spec = importlib.util.spec_from_file_location(
        "daria_h23_prepare_campaign", path
    )
    require(
        module_spec is not None and module_spec.loader is not None,
        "integrity",
        f"cannot load gate verifier: {path}",
    )
    module = importlib.util.module_from_spec(module_spec)
    module_spec.loader.exec_module(module)
    return module


def systemctl(*arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["/usr/bin/systemctl", "--user", *arguments],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        check=False,
    )


class QueueRunner:
    def __init__(self, state_root: Path = STATE_ROOT):
        self.state_root = state_root
        self.lock_handle = None
        self.current_child: subprocess.Popen[bytes] | None = None
        self.received_signal: int | None = None
        self.active_stage = "starting"
        self.active_campaign = ""

    @property
    def state_path(self) -> Path:
        return self.state_root / "queue-state.json"

    @property
    def event_path(self) -> Path:
        return self.state_root / "queue-events.jsonl"

    def event(self, event: str, **values: Any) -> None:
        append_json_event(
            self.event_path,
            {"utc": utc_now(), "queue_id": QUEUE_ID, "event": event, **values},
        )

    def state(self, status: str, stage: str, spec: CampaignSpec | None = None,
              **values: Any) -> None:
        self.active_stage = stage
        self.active_campaign = "" if spec is None else spec.tag
        atomic_json(
            self.state_path,
            {
                "schema_version": 1,
                "queue_id": QUEUE_ID,
                "updated_utc": utc_now(),
                "status": status,
                "stage": stage,
                "active_campaign": self.active_campaign,
                "active_campaign_root": "" if spec is None else str(spec.campaign),
                **values,
            },
        )

    def acquire_queue_lock(self) -> bool:
        self.state_root.mkdir(parents=True, exist_ok=True)
        self.lock_handle = (self.state_root / "queue.lock").open("a+")
        try:
            fcntl.flock(
                self.lock_handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB
            )
        except BlockingIOError:
            self.lock_handle.close()
            self.lock_handle = None
            return False
        return True

    def install_signal_handlers(self) -> None:
        def handler(signum: int, _frame: Any) -> None:
            self.received_signal = signum
            child = self.current_child
            if child is not None and child.poll() is None:
                try:
                    os.killpg(child.pid, signum)
                except ProcessLookupError:
                    pass

        signal.signal(signal.SIGINT, handler)
        signal.signal(signal.SIGTERM, handler)

    def check_interrupted(self) -> None:
        if self.received_signal is not None:
            raise QueueInterrupted()

    @contextmanager
    def route_lock(self, stage: str, spec: CampaignSpec) -> Iterator[None]:
        descriptor = os.open(GLOBAL_ROUTE_LOCK, os.O_RDWR | os.O_CREAT, 0o600)
        announced = False
        try:
            while True:
                self.check_interrupted()
                try:
                    fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    if not announced:
                        self.state("waiting", "route_lock", spec, next_stage=stage)
                        self.event(
                            "route_lock_wait", campaign=spec.tag, next_stage=stage
                        )
                        announced = True
                    time.sleep(1.0)
            if announced:
                self.event("route_lock_acquired", campaign=spec.tag, stage=stage)
            yield
        finally:
            try:
                fcntl.flock(descriptor, fcntl.LOCK_UN)
            finally:
                os.close(descriptor)

    def run_command(
        self,
        command: Sequence[str],
        *,
        stage: str,
        spec: CampaignSpec | None,
        cwd: Path,
        environment: Mapping[str, str] | None = None,
    ) -> int:
        self.check_interrupted()
        tag = "global" if spec is None else spec.tag
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
        log = self.state_root / "logs" / f"{stamp}-{tag}-{stage}.log"
        log.parent.mkdir(parents=True, exist_ok=True)
        merged_environment = os.environ.copy()
        merged_environment.update(THREAD_ENVIRONMENT)
        if environment:
            merged_environment.update(environment)
        self.state("running", stage, spec, log=str(log))
        self.event(
            "command_start", campaign=tag, stage=stage, command=list(command), log=log
        )
        try:
            with log.open("xb", buffering=0) as log_handle:
                self.current_child = subprocess.Popen(
                    list(command),
                    cwd=cwd,
                    env=merged_environment,
                    stdin=subprocess.DEVNULL,
                    stdout=log_handle,
                    stderr=subprocess.STDOUT,
                    start_new_session=True,
                )
                returncode = self.current_child.wait()
                self.current_child = None
                os.fsync(log_handle.fileno())
        except OSError as error:
            self.current_child = None
            raise RetryableQueueError(
                f"cannot execute {stage} for {tag}: {error}"
            ) from error
        self.event(
            "command_exit", campaign=tag, stage=stage, returncode=returncode, log=log
        )
        self.check_interrupted()
        return returncode

    def verify_pinned_sources(self) -> None:
        require(
            bool(PINNED_SOURCE_SHA256),
            "integrity",
            "queue source hashes are not sealed",
        )
        for relative, expected in sorted(PINNED_SOURCE_SHA256.items()):
            path = SOURCE_ROOT / relative
            require(path.is_file(), "integrity", f"pinned source is absent: {path}")
            require(
                sha256(path) == expected,
                "integrity",
                f"pinned source changed: {path}",
            )
        require(
            PINNED_SOURCE_SHA256.get("harness/candidate.jl")
            == CANDIDATE_SHA256,
            "integrity",
            "candidate source pin differs",
        )
        require(PINNED_PYTHON.is_file(), "operational", "pinned Python absent")
        require(PINNED_JULIA.is_file(), "operational", "pinned Julia absent")
        manifest_path = SOURCE_ROOT / "snapshot-manifest.json"
        require(
            manifest_path.is_file(),
            "integrity",
            f"frozen snapshot manifest is absent: {manifest_path}",
        )
        snapshot = load_json(manifest_path)
        require(snapshot.get("schema_version") == 1, "integrity", "snapshot schema differs")
        require(snapshot.get("queue_id") == QUEUE_ID, "integrity", "snapshot queue ID differs")
        require(snapshot.get("status") == "frozen", "integrity", "snapshot is not frozen")
        artifacts = snapshot.get("artifact_sha256")
        require(isinstance(artifacts, dict) and artifacts, "integrity", "snapshot artifact map is empty")
        require(
            artifacts.get("queue/run_h123_queue.py")
            == sha256(Path(__file__).resolve()),
            "integrity",
            "running queue script is not authenticated by the snapshot",
        )
        for relative, expected in artifacts.items():
            path = SOURCE_ROOT / relative
            require(path.is_file(), "integrity", f"snapshot artifact absent: {path}")
            require(sha256(path) == expected, "integrity", f"snapshot artifact changed: {path}")

    def unit_state(self) -> dict[str, str]:
        enabled = systemctl("is-enabled", EXACT_PATH_UNIT)
        path_active = systemctl("is-active", EXACT_PATH_UNIT)
        service_active = systemctl("is-active", EXACT_SERVICE_UNIT)
        return {
            "path_enabled": enabled.stdout.strip(),
            "path_active": path_active.stdout.strip(),
            "service_active": service_active.stdout.strip(),
        }

    def require_ablation_quiesced(self) -> None:
        state = self.unit_state()
        require(
            state["path_enabled"] == "disabled"
            or state["path_enabled"].startswith("linked"),
            "operational",
            f"{EXACT_PATH_UNIT} must not be enabled before queue launch: {state}",
        )
        require(
            state["path_active"] == "inactive",
            "operational",
            f"{EXACT_PATH_UNIT} must be stopped before queue launch: {state}",
        )
        require(
            state["service_active"] not in ("active", "activating", "reloading"),
            "operational",
            f"{EXACT_SERVICE_UNIT} is already running: {state}",
        )

    def controller_check(self, campaign: Path, label: str) -> dict[str, Any]:
        controller = campaign / "source-snapshot" / "campaign_controller.py"
        require(
            controller.is_file(),
            "integrity",
            f"{label} frozen controller is absent: {controller}",
        )
        completed = subprocess.run(
            [str(PINNED_PYTHON), "-B", str(controller), "check",
             "--campaign", str(campaign)],
            cwd=controller.parent,
            env={**os.environ, **THREAD_ENVIRONMENT},
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        atomic_bytes(
            self.state_root / "logs" / f"controller-check-{label}-last.log",
            completed.stdout.encode("utf-8"),
        )
        require(
            completed.returncode == 0,
            "integrity",
            f"{label} frozen controller check failed ({completed.returncode})",
        )
        try:
            record = json.loads(completed.stdout.strip().splitlines()[-1])
        except (IndexError, json.JSONDecodeError) as error:
            raise QueueError(
                "integrity", f"{label} controller check did not return JSON"
            ) from error
        require(isinstance(record, dict), "integrity", f"{label} check is invalid")
        return record

    def verify_manifest(
        self, campaign: Path, *, hydrophone: int, attempt_id: str
    ) -> dict[str, Any]:
        manifest = load_toml(campaign / "campaign.toml")
        require(manifest.get("schema_version") == 1, "integrity", "bad manifest schema")
        require(
            manifest.get("attempt_id") == attempt_id,
            "integrity",
            f"campaign attempt differs: {campaign}",
        )
        require(manifest.get("status") == "prepared", "integrity", "campaign not prepared")
        population = manifest.get("population", {})
        require(population.get("hydrophone") == hydrophone, "integrity", "hydrophone differs")
        require(population.get("expected_cases") == EXPECTED_CASES, "integrity", "case count differs")
        require(population.get("expected_cells") == EXPECTED_CELLS, "integrity", "cell count differs")
        execution = manifest.get("execution", {})
        if hydrophone in (2, 3):
            require(execution.get("initial_workers") == 1, "integrity", "initial worker count differs")
            require(execution.get("maximum_workers") == 1, "integrity", "maximum worker count differs")
            require(
                execution.get("second_worker_min_available_mib")
                == SECOND_WORKER_MIN_AVAILABLE_MIB,
                "integrity",
                "single-worker threshold differs",
            )
        candidate = manifest.get("candidate", {})
        require(candidate.get("sha256") == CANDIDATE_SHA256, "integrity", "candidate differs")
        require(candidate.get("config") == CONFIG, "integrity", "candidate Config differs")
        for key, expected in (
            ("outer_updates", SCHEDULE["outer_updates"]),
            ("time_limit_seconds", SCHEDULE["time_limit"]),
            ("bit_kkt_tolerance", SCHEDULE["bit_kkt_tolerance"]),
            ("bit_max_sweeps", SCHEDULE["bit_max_sweeps"]),
            ("channel_kkt_tolerance", SCHEDULE["channel_kkt_tolerance"]),
        ):
            require(candidate.get(key) == expected, "integrity", f"schedule {key} differs")
        if hydrophone in (2, 3):
            scope = manifest.get("gate_scope", {})
            require(scope.get("hydrophone") == hydrophone, "integrity", "gate scope differs")
            require(scope.get("fresh_hydrophone_specific_anchor") is True, "integrity", "anchor was not fresh")
            require(scope.get("fresh_hydrophone_specific_screen") is True, "integrity", "screen was not fresh")
            require(scope.get("cross_hydrophone_gate_reuse") is False, "integrity", "cross-hydrophone gate reuse")
        return manifest

    def verify_aggregation(self, campaign: Path, attempt_id: str) -> TerminalRecord:
        final = campaign / "aggregation" / "final"
        completion_path = final / "completion.json"
        require(completion_path.is_file(), "integrity", f"terminal aggregation absent: {campaign}")
        completion = load_json(completion_path)
        status = completion.get("status")
        require(
            status in ("complete_passed", "complete_failed"),
            "integrity",
            f"nonterminal aggregation status {status!r}: {campaign}",
        )
        hashes = completion.get("artifact_sha256")
        expected_names = {
            "summary.json", "frames.csv", "cells.csv", "diagnostics.json"
        }
        require(
            isinstance(hashes, dict) and set(hashes) == expected_names,
            "integrity",
            f"terminal artifact map differs: {campaign}",
        )
        for name, expected in hashes.items():
            artifact = final / name
            require(artifact.is_file(), "integrity", f"terminal artifact absent: {artifact}")
            require(sha256(artifact) == expected, "integrity", f"terminal artifact changed: {artifact}")
        summary = load_json(final / "summary.json")
        require(summary.get("attempt_id") == attempt_id, "integrity", "summary attempt differs")
        require(summary.get("expected_cases") == EXPECTED_CASES, "integrity", "summary population differs")
        require(summary.get("atomic_cases") == EXPECTED_CASES, "integrity", "atomic case count differs")
        require(summary.get("scored_payloads") == EXPECTED_CASES, "integrity", "scored population differs")
        require(summary.get("missing_cases") == 0, "integrity", "terminal campaign has missing cases")
        require(summary.get("invalid_cases") == 0, "integrity", "terminal campaign has invalid cases")
        require(summary.get("identity_failures") == 0, "integrity", "terminal campaign has identity failures")
        gates = summary.get("gates", {})
        require(gates.get("population_complete") is True, "integrity", "population is not complete")
        expected_status = (
            "complete_passed"
            if gates.get("full_performance_gate_passed") is True
            else "complete_failed"
        )
        require(status == expected_status, "integrity", "completion and summary status differ")
        return TerminalRecord(
            status=str(status),
            completion_sha256=sha256(completion_path),
            summary_sha256=sha256(final / "summary.json"),
        )

    def authenticate_terminal(
        self, campaign: Path, *, hydrophone: int, attempt_id: str, label: str
    ) -> TerminalRecord:
        self.verify_manifest(campaign, hydrophone=hydrophone, attempt_id=attempt_id)
        check = self.controller_check(campaign, label)
        require(check.get("provenance_verified") is True, "integrity", f"{label} provenance failed")
        require(check.get("valid_atomic_cases") == EXPECTED_CASES, "integrity", f"{label} is not 9024/9024")
        require(check.get("finished_chunks") == EXPECTED_CHUNKS, "integrity", f"{label} is not 48/48 chunks")
        require(check.get("invalid_cases") == [], "integrity", f"{label} has invalid cases")
        require(check.get("invalid_chunk_receipts") == [], "integrity", f"{label} has invalid chunks")
        return self.verify_aggregation(campaign, attempt_id)

    def wait_for_h1(self) -> TerminalRecord:
        completion = H1_ROOT / "aggregation" / "final" / "completion.json"
        announced = False
        while True:
            self.check_interrupted()
            if completion.is_file():
                break
            if not announced:
                self.state("waiting", "h1_terminal", h1_root=str(H1_ROOT))
                self.event("h1_wait", root=H1_ROOT, service=H1_SERVICE_UNIT)
                announced = True
            service = systemctl("is-active", H1_SERVICE_UNIT).stdout.strip()
            status_path = H1_ROOT / "controller" / "status.json"
            live_controller = False
            if status_path.is_file():
                status = load_json(status_path)
                pid = status.get("controller_pid")
                if isinstance(pid, int):
                    try:
                        command = Path(f"/proc/{pid}/cmdline").read_bytes()
                        live_controller = (
                            b"campaign_controller.py" in command
                            and str(H1_ROOT).encode() in command
                        )
                    except OSError:
                        live_controller = False
            if service in ("active", "activating", "reloading") or live_controller:
                time.sleep(POLL_SECONDS)
                continue

            # The original H1 unit is transient.  If it vanished across reboot
            # or an operational stop, adopt its frozen, authenticated partial
            # campaign rather than waiting forever.
            self.verify_manifest(
                H1_ROOT,
                hydrophone=1,
                attempt_id=(
                    "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-"
                    "RED-H1-001"
                ),
            )
            check = self.controller_check(H1_ROOT, "h1-partial-adoption")
            require(check.get("provenance_verified") is True, "integrity", "H1 partial provenance failed")
            require(check.get("invalid_cases") == [], "integrity", "H1 partial campaign has invalid cases")
            require(check.get("invalid_chunk_receipts") == [], "integrity", "H1 partial campaign has invalid chunks")
            controller = H1_ROOT / "source-snapshot" / "campaign_controller.py"
            action = "resume" if (H1_ROOT / "controller" / "plan.json").is_file() else "run"
            self.event(
                "h1_adopt", action=action,
                valid_atomic_cases=check.get("valid_atomic_cases"),
                finished_chunks=check.get("finished_chunks"),
            )
            returncode = self.run_command(
                [str(PINNED_PYTHON), "-B", str(controller), action,
                 "--campaign", str(H1_ROOT),
                 "--second-worker-min-available-mib",
                 str(SECOND_WORKER_MIN_AVAILABLE_MIB)],
                stage=f"h1_controller_{action}",
                spec=None,
                cwd=controller.parent,
            )
            if completion.is_file():
                break
            if returncode == 75:
                current = load_json(status_path) if status_path.is_file() else {}
                if str(current.get("state", "")).startswith("stopped"):
                    raise QueuePaused("H1 controller was stopped by operator")
            raise RetryableQueueError(
                f"adopted H1 controller exited {returncode}; resume is safe"
            )
        self.state("authenticating", "h1_terminal")
        record = self.authenticate_terminal(
            H1_ROOT,
            hydrophone=1,
            attempt_id=(
                "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-"
                "RED-H1-001"
            ),
            label="h1",
        )
        self.event("h1_authenticated", status=record.status,
                   completion_sha256=record.completion_sha256)
        return record

    def launcher_command(self, spec: CampaignSpec, action: str) -> list[str]:
        return [
            str(PINNED_PYTHON),
            "-B",
            str(HARNESS / "hydrophone_launcher.py"),
            action,
            "--hydrophone", str(spec.hydrophone),
            "--execution-root", str(spec.trial_root),
            "--attempt-id", spec.attempt_id,
            "--execute",
        ]

    def verify_gate(self, spec: CampaignSpec, profile: str) -> None:
        module = import_prepare_module()
        common = (
            HARNESS / "candidate.jl",
            CANDIDATE_SHA256,
            spec.attempt_id,
            CONFIG,
            HARNESS / "receiver_adapter.jl",
            spec.cases,
            HARNESS / "run_profile.jl",
            spec.hydrophone,
            SCHEDULE["outer_updates"],
            SCHEDULE["bit_kkt_tolerance"],
            SCHEDULE["bit_max_sweeps"],
            SCHEDULE["channel_kkt_tolerance"],
        )
        try:
            if profile == "anchor":
                module.verify_anchor(spec.anchor, *common)
            elif profile == "screen5":
                module.verify_screen(spec.screen, *common)
            else:
                raise QueueError("integrity", f"unknown gate profile: {profile}")
        except SystemExit as error:
            raise QueueError(
                "scientific",
                f"{spec.tag} {profile} gate did not authenticate: {error}",
            ) from error
        except QueueError:
            raise
        except Exception as error:
            raise QueueError(
                "integrity", f"cannot authenticate {spec.tag} {profile}: {error}"
            ) from error

    def run_gate(self, spec: CampaignSpec, profile: str) -> None:
        out = spec.anchor if profile == "anchor" else spec.screen
        if out.exists():
            require(out.is_dir(), "integrity", f"gate path is not a directory: {out}")
            self.verify_gate(spec, profile)
            self.event("gate_already_complete", campaign=spec.tag, profile=profile)
            return
        out.parent.mkdir(parents=True, exist_ok=True)
        with self.route_lock(f"{profile}_gate", spec):
            returncode = self.run_command(
                self.launcher_command(
                    spec, "anchor" if profile == "anchor" else "screen"
                ),
                stage=f"{profile}_gate",
                spec=spec,
                cwd=HARNESS,
            )
        if returncode != 0:
            if out.exists():
                self.verify_gate(spec, profile)
            raise RetryableQueueError(
                f"{spec.tag} {profile} process exited {returncode} without a gate receipt"
            )
        self.verify_gate(spec, profile)
        self.event("gate_complete", campaign=spec.tag, profile=profile)

    def authenticate_prepared(self, spec: CampaignSpec) -> dict[str, Any]:
        manifest = self.verify_manifest(
            spec.campaign,
            hydrophone=spec.hydrophone,
            attempt_id=spec.attempt_id,
        )
        check = self.controller_check(spec.campaign, f"{spec.tag}-prepared")
        require(check.get("provenance_verified") is True, "integrity", f"{spec.tag} provenance failed")
        require(check.get("invalid_cases") == [], "integrity", f"{spec.tag} has invalid partial cases")
        require(check.get("invalid_chunk_receipts") == [], "integrity", f"{spec.tag} has invalid partial chunks")
        return manifest

    def prepare_campaign(self, spec: CampaignSpec) -> None:
        if spec.campaign.exists():
            require(spec.campaign.is_dir(), "integrity", f"campaign is not a directory: {spec.campaign}")
            self.authenticate_prepared(spec)
            self.event("campaign_already_prepared", campaign=spec.tag)
            return
        spec.campaign.parent.mkdir(parents=True, exist_ok=True)
        with self.route_lock("prepare_campaign", spec):
            returncode = self.run_command(
                self.launcher_command(spec, "prepare"),
                stage="prepare_campaign",
                spec=spec,
                cwd=HARNESS,
            )
        if returncode != 0:
            if spec.campaign.exists():
                self.authenticate_prepared(spec)
            raise RetryableQueueError(
                f"{spec.tag} preparation exited {returncode} without a prepared campaign"
            )
        self.authenticate_prepared(spec)
        self.event("campaign_prepared", campaign=spec.tag, root=spec.campaign)

    def run_campaign(self, spec: CampaignSpec) -> TerminalRecord:
        completion = spec.campaign / "aggregation" / "final" / "completion.json"
        if completion.is_file():
            record = self.authenticate_terminal(
                spec.campaign,
                hydrophone=spec.hydrophone,
                attempt_id=spec.attempt_id,
                label=spec.tag,
            )
            self.event("campaign_already_terminal", campaign=spec.tag, status=record.status)
            return record
        self.authenticate_prepared(spec)
        action = "resume" if (spec.campaign / "controller" / "plan.json").is_file() else "run"
        controller = spec.campaign / "source-snapshot" / "campaign_controller.py"
        returncode = self.run_command(
            [str(PINNED_PYTHON), "-B", str(controller), action,
             "--campaign", str(spec.campaign),
             "--second-worker-min-available-mib",
             str(SECOND_WORKER_MIN_AVAILABLE_MIB)],
            stage=f"controller_{action}",
            spec=spec,
            cwd=controller.parent,
        )
        if (spec.campaign / "aggregation" / "final" / "completion.json").is_file():
            record = self.authenticate_terminal(
                spec.campaign,
                hydrophone=spec.hydrophone,
                attempt_id=spec.attempt_id,
                label=spec.tag,
            )
            self.event("campaign_terminal", campaign=spec.tag, status=record.status,
                       completion_sha256=record.completion_sha256)
            return record
        if returncode == 75:
            status_path = spec.campaign / "controller" / "status.json"
            status = load_json(status_path) if status_path.is_file() else {}
            if str(status.get("state", "")).startswith("stopped"):
                raise QueuePaused(f"{spec.tag} controller was stopped by operator")
        if returncode not in (0, 2):
            raise RetryableQueueError(
                f"{spec.tag} frozen controller exited {returncode}; resume is safe"
            )
        record = self.authenticate_terminal(
            spec.campaign,
            hydrophone=spec.hydrophone,
            attempt_id=spec.attempt_id,
            label=spec.tag,
        )
        self.event("campaign_terminal", campaign=spec.tag, status=record.status,
                   completion_sha256=record.completion_sha256)
        return record

    def terminal_roots(self) -> dict[str, tuple[Path, int, str]]:
        return {
            "h1": (
                H1_ROOT,
                1,
                "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001",
            ),
            **{
                spec.tag: (spec.campaign, spec.hydrophone, spec.attempt_id)
                for spec in CAMPAIGNS
            },
        }

    def authenticate_all_terminals(self) -> dict[str, TerminalRecord]:
        return {
            tag: self.authenticate_terminal(
                root,
                hydrophone=hydrophone,
                attempt_id=attempt_id,
                label=tag,
            )
            for tag, (root, hydrophone, attempt_id) in self.terminal_roots().items()
        }

    def restoration_intent(self, terminals: Mapping[str, TerminalRecord]) -> dict[str, Any]:
        return {
            "schema_version": 1,
            "queue_id": QUEUE_ID,
            "created_utc": utc_now(),
            "stage": "all_campaigns_authenticated_before_ablation_restore",
            "campaigns": {
                name: {
                    "scientific_status": record.status,
                    "completion_sha256": record.completion_sha256,
                    "summary_sha256": record.summary_sha256,
                }
                for name, record in terminals.items()
            },
        }

    def verify_restoration_intent(
        self, terminals: Mapping[str, TerminalRecord]
    ) -> dict[str, Any]:
        path = self.state_root / "ablation-restoration-intent.json"
        intent = load_json(path)
        require(intent.get("queue_id") == QUEUE_ID, "integrity", "restoration intent queue differs")
        require(
            intent.get("stage") == "all_campaigns_authenticated_before_ablation_restore",
            "integrity",
            "restoration intent stage differs",
        )
        expected = self.restoration_intent(terminals)["campaigns"]
        require(intent.get("campaigns") == expected, "integrity", "restoration intent campaign digests differ")
        return intent

    def restore_ablation_path(
        self, terminals: Mapping[str, TerminalRecord]
    ) -> dict[str, str]:
        self.state("running", "restore_ablation_path")
        intent_path = self.state_root / "ablation-restoration-intent.json"
        if intent_path.is_file():
            self.verify_restoration_intent(terminals)
        else:
            atomic_json(intent_path, self.restoration_intent(terminals))
            self.event("ablation_restoration_authorized", receipt=intent_path)
        current = self.unit_state()
        if current["path_enabled"] == "enabled" and current["path_active"] == "active":
            return current
        completed = systemctl("enable", "--now", EXACT_PATH_UNIT)
        if completed.returncode != 0:
            raise RetryableQueueError(
                f"cannot restore {EXACT_PATH_UNIT}: {completed.stdout.strip()}"
            )
        restored = self.unit_state()
        if (
            restored["path_enabled"] != "enabled"
            or restored["path_active"] != "active"
        ):
            raise RetryableQueueError(
                f"ablation path restoration has not settled: {restored}"
            )
        self.event("ablation_path_restored", **restored)
        return restored

    def queue_completion_record(
        self,
        terminals: Mapping[str, TerminalRecord],
        restored: Mapping[str, str],
    ) -> dict[str, Any]:
        return {
            "schema_version": 1,
            "queue_id": QUEUE_ID,
            "status": "complete",
            "finished_utc": utc_now(),
            "sequential_order": ["h1", "h2", "h3"],
            "authenticated_cases_per_hydrophone": EXPECTED_CASES,
            "single_worker_policy": {
                "second_worker_min_available_mib": SECOND_WORKER_MIN_AVAILABLE_MIB,
                "host_physical_memory_is_below_threshold": True,
            },
            "ablation_path_unit": EXACT_PATH_UNIT,
            "ablation_path_enabled": restored["path_enabled"],
            "ablation_path_active": restored["path_active"],
            "campaigns": {
                name: {
                    "root": str(self.terminal_roots()[name][0]),
                    "scientific_status": record.status,
                    "completion_sha256": record.completion_sha256,
                    "summary_sha256": record.summary_sha256,
                }
                for name, record in terminals.items()
            },
        }

    def verify_queue_completion(self, completion: Mapping[str, Any]) -> None:
        require(completion.get("schema_version") == 1, "integrity", "queue completion schema differs")
        require(completion.get("queue_id") == QUEUE_ID, "integrity", "queue completion ID differs")
        require(completion.get("status") == "complete", "integrity", "queue completion is invalid")
        require(completion.get("sequential_order") == ["h1", "h2", "h3"], "integrity", "queue order differs")
        policy = completion.get("single_worker_policy", {})
        require(
            policy.get("second_worker_min_available_mib")
            == SECOND_WORKER_MIN_AVAILABLE_MIB,
            "integrity",
            "single-worker launch policy differs",
        )
        campaigns = completion.get("campaigns")
        require(isinstance(campaigns, dict) and set(campaigns) == {"h1", "h2", "h3"}, "integrity", "queue campaign map differs")
        for name, (root, _, attempt_id) in self.terminal_roots().items():
            record = self.verify_aggregation(root, attempt_id)
            expected = campaigns[name]
            require(expected.get("root") == str(root), "integrity", f"{name} queue root differs")
            require(expected.get("scientific_status") == record.status, "integrity", f"{name} queue status differs")
            require(expected.get("completion_sha256") == record.completion_sha256, "integrity", f"{name} queue completion digest differs")
            require(expected.get("summary_sha256") == record.summary_sha256, "integrity", f"{name} queue summary digest differs")

    def write_failure(self, error: QueueError) -> None:
        atomic_json(
            self.state_root / "queue-failure.json",
            {
                "schema_version": 1,
                "queue_id": QUEUE_ID,
                "failed_utc": utc_now(),
                "status": "failed",
                "failure_kind": error.kind,
                "stage": self.active_stage,
                "campaign": self.active_campaign,
                "message": str(error),
                "automatic_retry_authorized": False,
            },
        )

    def execute(self) -> int:
        if not self.acquire_queue_lock():
            return 0
        self.install_signal_handlers()
        try:
            failure = self.state_root / "queue-failure.json"
            if failure.is_file():
                self.state("blocked", "failure_receipt_requires_review")
                self.event("queue_blocked_by_failure_receipt", receipt=failure)
                return 2

            self.verify_pinned_sources()
            completion_path = self.state_root / "queue-completion.json"
            if completion_path.is_file():
                completion = load_json(completion_path)
                self.verify_queue_completion(completion)
                self.state("complete", "finished")
                self.event("queue_already_complete")
                return 0

            intent_path = self.state_root / "ablation-restoration-intent.json"
            if intent_path.is_file():
                self.state("authenticating", "resume_ablation_restore")
                terminals = self.authenticate_all_terminals()
                self.verify_restoration_intent(terminals)
                restored = self.restore_ablation_path(terminals)
                completion = self.queue_completion_record(terminals, restored)
                atomic_json(completion_path, completion)
                self.state("complete", "finished")
                self.event("queue_complete_after_restore_reconciliation",
                           campaigns=completion["campaigns"])
                return 0

            self.require_ablation_quiesced()
            self.event("queue_start", order="h1,h2,h3")
            terminals: dict[str, TerminalRecord] = {"h1": self.wait_for_h1()}
            for spec in CAMPAIGNS:
                self.run_gate(spec, "anchor")
                self.run_gate(spec, "screen5")
                self.prepare_campaign(spec)
                terminals[spec.tag] = self.run_campaign(spec)

            restored = self.restore_ablation_path(terminals)
            completion = self.queue_completion_record(terminals, restored)
            atomic_json(completion_path, completion)
            self.state("complete", "finished")
            self.event("queue_complete", campaigns=completion["campaigns"])
            return 0
        except QueueInterrupted:
            self.state(
                "paused", "signal_received", signal=self.received_signal,
                interrupted_stage=self.active_stage,
                interrupted_campaign=self.active_campaign,
            )
            self.event("queue_paused", signal=self.received_signal,
                       stage=self.active_stage, campaign=self.active_campaign)
            return 0
        except QueuePaused as error:
            self.state("paused", "operator_stop", message=str(error))
            self.event("queue_paused", reason="operator_stop", message=str(error),
                       stage=self.active_stage, campaign=self.active_campaign)
            return 0
        except RetryableQueueError as error:
            self.state(
                "retry_pending",
                "operational_retry",
                message=str(error),
                retry_safe=True,
            )
            self.event(
                "queue_retry_pending",
                message=str(error),
                stage=self.active_stage,
                campaign=self.active_campaign,
            )
            return 75
        except QueueError as error:
            self.write_failure(error)
            self.state("failed", error.kind, message=str(error))
            self.event("queue_failed", kind=error.kind, message=str(error),
                       stage=self.active_stage, campaign=self.active_campaign)
            return 2
        except BaseException as error:
            wrapped = QueueError("operational", f"unhandled queue error: {error}")
            self.write_failure(wrapped)
            self.state("failed", wrapped.kind, message=str(wrapped))
            self.event("queue_failed", kind=wrapped.kind, message=str(wrapped),
                       stage=self.active_stage, campaign=self.active_campaign)
            return 2
        finally:
            if self.lock_handle is not None:
                fcntl.flock(self.lock_handle.fileno(), fcntl.LOCK_UN)
                self.lock_handle.close()
                self.lock_handle = None


def preflight() -> int:
    runner = QueueRunner()
    try:
        runner.verify_pinned_sources()
        for spec in CAMPAIGNS:
            require(spec.scaffold.is_dir(), "operational", f"scaffold absent: {spec.scaffold}")
            registry = load_toml(spec.cases)
            require(registry.get("hydrophone") == spec.hydrophone, "integrity", f"{spec.tag} cases hydrophone differs")
        print(json.dumps({
            "queue_id": QUEUE_ID,
            "status": "preflight_passed",
            "launch_was_not_performed": True,
            "campaign_roots": {spec.tag: str(spec.campaign) for spec in CAMPAIGNS},
        }, sort_keys=True))
        return 0
    except QueueError as error:
        print(f"preflight failed ({error.kind}): {error}", file=sys.stderr)
        return 2


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("run", "preflight"))
    args = parser.parse_args(argv)
    if args.command == "preflight":
        return preflight()
    return QueueRunner().execute()


if __name__ == "__main__":
    raise SystemExit(main())
