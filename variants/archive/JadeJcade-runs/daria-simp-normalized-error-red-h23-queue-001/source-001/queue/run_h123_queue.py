#!/usr/bin/env python3.11
"""Durable H1 -> H2 -> H3 queue for plain normalized-error DARIA.

The queue does not create scientific evidence itself.  It authenticates the
terminal H1 campaign and score, runs fresh H2/H3 integrity gates, prepares each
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


QUEUE_ID = "DARIA-SIMP-NORMALIZED-ERROR-RED-H23-QUEUE-001"
EXPECTED_CASES = 9_024
EXPECTED_CHUNKS = 48
EXPECTED_CELLS = 192
POLL_SECONDS = 30.0
GLOBAL_ROUTE_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
H1_SERVICE_UNIT = "daria-simp-normalized-error-001.service"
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
STATE_ROOT = RUNS / "daria-simp-normalized-error-red-h23-queue-001"
H1_SUITE_ROOT = RUNS / "daria-simp-normalized-error-001"
H1_ROOT = H1_SUITE_ROOT / "full-campaign-normalized_error"
H1_SCORE = H1_SUITE_ROOT / "full-score-normalized_error.json"
H1_SUITE_COMPLETION = H1_SUITE_ROOT / "suite-completion.txt"
H1_SOURCE_SNAPSHOT = H1_SUITE_ROOT / "source-snapshot"
H1_SCORE_SCRIPT = H1_SOURCE_SNAPSHOT / "score_full_campaign.py"
H1_DRIVER = H1_SOURCE_SNAPSHOT / "run_plain_normalized_error_after_baseline.sh"
H1_SOURCE_SUMS = H1_SOURCE_SNAPSHOT / "SHA256SUMS"
H1_BASELINE_ROOT = (
    RUNS
    / "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001"
    / "execution-001"
    / "campaign-exec-002"
)
H1_SCORE_SCRIPT_SHA256 = (
    "726d3b7dc2de7e8dd62fc303a83ea40945c122a86a3f6729a12b0f8572780dcf"
)
H1_DRIVER_SHA256 = (
    "7e715861c763bacd19eda975effa5a240c535f06b54373ae6a67bdae737d286a"
)
H1_SOURCE_SUMS_SHA256 = (
    "b02b9d5e50290dea31ffbd4af7e93c272e33d00702960abf32b67d17cb6b31fa"
)
H1_BASELINE_COMPLETION_SHA256 = (
    "3b47e38de49805f2804f4a265b2a95b8b21430eac50de9109427d3a7e4b7e00d"
)
H1_BASELINE_TOTAL_ERRORS = 838_840
CANDIDATE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
)
SECOND_WORKER_MIN_AVAILABLE_MIB = 65_536
REGISTERED_OLD_TOTAL_ERRORS = {
    1: 857_567,
    2: 546_477,
    3: 417_467,
}
H23_COMPARISON_SCOPE = "old_daria_only_no_h2_h3_full_objective_baseline"
H23_PROVISIONAL_GATE = (
    "aggregate candidate payload errors no greater than 1.05 times "
    "authenticated old-DARIA payload errors"
)
QUEUE_COMPARISON_SCOPE = "H2/H3 old-DARIA-only provisional aggregate gate"
CONFIG = {
    "beta": 0.8,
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
EXPECTED_CONFIGURATIONS = ["n1024-p025", "n1024-p05", "n1024-p15"]
EXPECTED_CAPTURES = [1, 2, 3, 4]
EXPECTED_SNRS = [float(value) for value in range(0, 31, 2)]
EXPECTED_FRAMES = list(range(1, 48))
EXPECTED_EXECUTION = {
    "initial_workers": 1,
    "maximum_workers": 1,
    "threads_per_worker": 1,
    "second_worker_min_available_mib": SECOND_WORKER_MIN_AVAILABLE_MIB,
    "cases_per_chunk": 188,
    "expected_chunks": EXPECTED_CHUNKS,
    "chunks_per_pilot_capture": 4,
    "atomic_per_case": True,
    "restart_by_chunk": True,
    "crc_filters_ber": False,
}
EXPECTED_FULL_PERFORMANCE_GATE = {
    "all_cases_required": EXPECTED_CASES,
    "comparison_reference": "old DARIA only",
    "matched_full_objective_baseline_available": False,
    "provisional_old_daria_only": True,
    "aggregate_error_multiplier_numerator": 105,
    "aggregate_error_multiplier_denominator": 100,
    "candidate_strict_successes_are_diagnostic": True,
    "per_cell_errors_are_diagnostic": True,
    "screen_pass_is_not_full_performance": True,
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
        "daded4a632391cfa21f9c281432e34f33a266f0ffc778ccb7bc3d3d36257d609",
    "SHA256SUMS":
        "41904ceb88b30bb8b79e881112382e8c5102e9ae423ddfae94b1554efe0e4d70",
    "harness/campaign_aggregate.py":
        "a5f4277f3171224e1429a8169a4a2850f7af7dfed94c928e4de31022b3048404",
    "harness/campaign_controller.py":
        "5869449aac816e498b857fcc445bef50dd9dde1889bd9bc11fd26b20d0dcd59f",
    "harness/candidate.jl": CANDIDATE_SHA256,
    "harness/generate_cases_registry.py":
        "1618ffd7c3f709a34360e2bd15446412c7f27a04ffa308ec8802571f4492aa9c",
    "harness/hydrophone_launcher.py":
        "0534edc224f6630f1c4995e23ded158e50356e3e079f4002d4e1dcf60ce9fe15",
    "harness/prepare_campaign.py":
        "752349b99d38a344d707a65042e06c98618189ff6998d5474736c3630d0084b4",
    "harness/receiver_adapter.jl":
        "78dd952cf86fe46961bab149eb20a85492953b98db05d90510999cfa43239cc2",
    "harness/run_campaign_worker.jl":
        "074bcdd48f8a1dbdb42cd541a325e30a108e50af0eadfbe963276d8b8a646d84",
    "harness/run_profile.jl":
        "47e963d7b77a0c621412740e0c296b6a3896dbd84d7eeaeda2022d8fad75c703",
    "harness/tests/test_campaign_harness.py":
        "288dc1fbc031475e69aa588194a635f56ccecf7994bd8f8d309ad2f040cf1a3a",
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
            "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-001"
        ),
        scaffold=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h2-curve-001-a1"
        ),
        cases=GENERATED / "cases-h2.toml",
        trial_root=(
            RUNS
            / "daria-simp-normalized-error-red-h2-001"
            / "execution-001"
        ),
    ),
    CampaignSpec(
        tag="h3",
        hydrophone=3,
        attempt_id=(
            "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-001"
        ),
        scaffold=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h3-curve-001-a1"
        ),
        cases=GENERATED / "cases-h3.toml",
        trial_root=(
            RUNS
            / "daria-simp-normalized-error-red-h3-001"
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


def nonnegative_integer(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def within_five_percent(candidate: int, reference: int) -> bool:
    return candidate == 0 if reference == 0 else 100 * candidate <= 105 * reference


def expected_population(hydrophone: int) -> dict[str, Any]:
    return {
        "expected_cases": EXPECTED_CASES,
        "expected_cells": EXPECTED_CELLS,
        "hydrophone": hydrophone,
        "configurations": EXPECTED_CONFIGURATIONS,
        "captures": EXPECTED_CAPTURES,
        "snr_db": EXPECTED_SNRS,
        "frames": EXPECTED_FRAMES,
    }


def expected_gate_scope(hydrophone: int) -> dict[str, Any]:
    return {
        "hydrophone": hydrophone,
        "fresh_hydrophone_specific_anchor": True,
        "fresh_hydrophone_specific_screen": True,
        "cross_hydrophone_gate_reuse": False,
        "anchor_and_screen_are_integrity_only": True,
        "old_daria_stage_performance_diagnostic_only": True,
    }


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

    def registered_spec(
        self, campaign: Path, *, hydrophone: int, attempt_id: str
    ) -> CampaignSpec:
        matches = [
            spec
            for spec in CAMPAIGNS
            if spec.hydrophone == hydrophone and spec.attempt_id == attempt_id
        ]
        require(
            len(matches) == 1,
            "integrity",
            "campaign does not match one registered H2/H3 specification",
        )
        spec = matches[0]
        require(
            campaign == spec.campaign.resolve(strict=False),
            "integrity",
            "campaign path differs from its registered specification",
        )
        return spec

    def verify_scaffold_binding(self, spec: CampaignSpec) -> dict[str, Any]:
        module = import_prepare_module()
        try:
            record = module.authenticate_scaffold_registry(
                spec.scaffold, spec.cases, spec.hydrophone
            )
        except SystemExit as error:
            raise QueueError(
                "integrity",
                f"{spec.tag} scaffold/registry binding failed: {error}",
            ) from error
        except QueueError:
            raise
        except Exception as error:
            raise QueueError(
                "integrity",
                f"cannot authenticate {spec.tag} scaffold/registry binding: {error}",
            ) from error
        require(isinstance(record, dict), "integrity", "scaffold record is invalid")
        require(
            record.get("path") == str(spec.scaffold.resolve(strict=True)),
            "integrity",
            f"{spec.tag} scaffold path differs",
        )
        require(
            sha256(spec.cases)
            == PINNED_SOURCE_SHA256[f"generated/cases-h{spec.hydrophone}.toml"],
            "integrity",
            f"{spec.tag} generated registry differs from the queue pin",
        )
        return record

    def verify_manifest(
        self, campaign: Path, *, hydrophone: int, attempt_id: str
    ) -> dict[str, Any]:
        campaign = campaign.resolve(strict=True)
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
        candidate = manifest.get("candidate", {})
        require(candidate.get("sha256") == CANDIDATE_SHA256, "integrity", "candidate differs")
        require(candidate.get("config") == CONFIG, "integrity", "candidate Config differs")
        snapshot = (campaign / "source-snapshot").resolve(strict=True)

        def frozen_file(value: Any, label: str) -> Path:
            require(isinstance(value, str), "integrity", f"{label} path is absent")
            try:
                path = Path(value).resolve(strict=True)
            except OSError as error:
                raise QueueError(
                    "integrity", f"cannot resolve frozen {label}: {error}"
                ) from error
            require(path.is_file(), "integrity", f"frozen {label} is not a file")
            require(
                path.is_relative_to(snapshot),
                "integrity",
                f"frozen {label} escaped the campaign source snapshot",
            )
            return path

        def evidence_path(value: Any, label: str) -> Path:
            require(isinstance(value, str), "integrity", f"{label} path is absent")
            try:
                path = Path(value).resolve(strict=True)
            except OSError as error:
                raise QueueError(
                    "integrity", f"cannot resolve {label}: {error}"
                ) from error
            require(path.is_file() or path.is_dir(), "integrity", f"{label} is absent")
            return path

        candidate_path = frozen_file(candidate.get("path"), "candidate")
        require(
            candidate_path == snapshot / "candidate.jl",
            "integrity",
            "frozen candidate path differs",
        )
        require(
            sha256(candidate_path) == CANDIDATE_SHA256,
            "integrity",
            "frozen candidate hash differs",
        )
        for key, expected in (
            ("outer_updates", SCHEDULE["outer_updates"]),
            ("time_limit_seconds", SCHEDULE["time_limit"]),
            ("bit_kkt_tolerance", SCHEDULE["bit_kkt_tolerance"]),
            ("bit_max_sweeps", SCHEDULE["bit_max_sweeps"]),
            ("channel_kkt_tolerance", SCHEDULE["channel_kkt_tolerance"]),
        ):
            require(candidate.get(key) == expected, "integrity", f"schedule {key} differs")

        if hydrophone in (2, 3):
            spec = self.registered_spec(
                campaign, hydrophone=hydrophone, attempt_id=attempt_id
            )
            require(
                manifest.get("population") == expected_population(hydrophone),
                "integrity",
                "campaign population/protocol differs",
            )
            require(
                manifest.get("execution") == EXPECTED_EXECUTION,
                "integrity",
                "campaign execution protocol differs",
            )
            require(
                manifest.get("gate_scope") == expected_gate_scope(hydrophone),
                "integrity",
                "campaign gate scope differs",
            )
            require(
                manifest.get("full_performance_gate")
                == EXPECTED_FULL_PERFORMANCE_GATE,
                "integrity",
                "campaign full-performance protocol differs",
            )
            require(
                manifest.get("scaffold") == self.verify_scaffold_binding(spec),
                "integrity",
                "campaign scaffold binding differs",
            )

            cases_pin = PINNED_SOURCE_SHA256[
                f"generated/cases-h{hydrophone}.toml"
            ]
            harness = manifest.get("harness", {})
            expected_harness = {
                "campaign_worker": (
                    "run_campaign_worker.jl",
                    PINNED_SOURCE_SHA256["harness/run_campaign_worker.jl"],
                ),
                "profile_runner": (
                    "run_profile.jl",
                    PINNED_SOURCE_SHA256["harness/run_profile.jl"],
                ),
                "adapter": (
                    "receiver_adapter.jl",
                    PINNED_SOURCE_SHA256["harness/receiver_adapter.jl"],
                ),
                "cases": ("cases.toml", cases_pin),
                "prepare_campaign": (
                    "prepare_campaign.py",
                    PINNED_SOURCE_SHA256["harness/prepare_campaign.py"],
                ),
                "campaign_controller": (
                    "campaign_controller.py",
                    PINNED_SOURCE_SHA256["harness/campaign_controller.py"],
                ),
                "campaign_aggregate": (
                    "campaign_aggregate.py",
                    PINNED_SOURCE_SHA256["harness/campaign_aggregate.py"],
                ),
            }
            expected_harness_keys = {
                key
                for name in expected_harness
                for key in (name, name + "_sha256")
            }
            require(
                isinstance(harness, dict) and set(harness) == expected_harness_keys,
                "integrity",
                "campaign harness map differs",
            )
            for name, (filename, expected_sha256) in expected_harness.items():
                path = frozen_file(harness.get(name), f"harness.{name}")
                require(
                    path == snapshot / filename,
                    "integrity",
                    f"frozen harness.{name} path differs",
                )
                require(
                    harness.get(name + "_sha256") == expected_sha256,
                    "integrity",
                    f"manifest harness.{name} pin differs",
                )
                require(
                    sha256(path) == expected_sha256,
                    "integrity",
                    f"frozen harness.{name} hash differs",
                )

            for name, profile, root, filename in (
                ("anchor", "anchor", spec.anchor, "anchor-completion.toml"),
                ("screen", "screen5", spec.screen, "screen-completion.toml"),
            ):
                external_record = self.verify_gate(spec, profile)
                external_receipt = evidence_path(
                    str(root / "completion.toml"),
                    f"{spec.tag} {name} registered external receipt",
                )
                external_root = evidence_path(
                    str(root), f"{spec.tag} {name} registered external root"
                )
                require(
                    evidence_path(
                        external_record.get("original_path"),
                        f"{spec.tag} {name} external receipt",
                    ) == external_receipt,
                    "integrity",
                    f"{spec.tag} {name} external receipt path differs",
                )
                require(
                    evidence_path(
                        external_record.get("original_root"),
                        f"{spec.tag} {name} external root",
                    ) == external_root,
                    "integrity",
                    f"{spec.tag} {name} external root differs",
                )
                receipt_sha256 = sha256(external_receipt)
                require(
                    external_record.get("sha256") == receipt_sha256,
                    "integrity",
                    f"{spec.tag} {name} external receipt digest differs",
                )
                expected_record = dict(external_record)
                expected_record["path"] = str(snapshot / filename)
                require(
                    manifest.get(name) == expected_record,
                    "integrity",
                    f"campaign {name} receipt binding differs",
                )
                frozen_receipt = frozen_file(
                    manifest.get(name, {}).get("path"), name
                )
                require(
                    frozen_receipt == snapshot / filename,
                    "integrity",
                    f"frozen {name} receipt path differs",
                )
                require(
                    sha256(frozen_receipt) == receipt_sha256,
                    "integrity",
                    f"frozen {name} receipt differs from external evidence",
                )
        return manifest

    def verify_aggregation(
        self, campaign: Path, attempt_id: str, *, hydrophone: int
    ) -> TerminalRecord:
        campaign = campaign.resolve(strict=True)
        manifest_path = campaign / "campaign.toml"
        manifest = load_toml(manifest_path)
        require(
            manifest.get("population", {}).get("hydrophone") == hydrophone,
            "integrity",
            "terminal campaign hydrophone differs",
        )
        final = campaign / "aggregation" / "final"
        completion_path = final / "completion.json"
        require(completion_path.is_file(), "integrity", f"terminal aggregation absent: {campaign}")
        completion = load_json(completion_path)
        require(
            completion.get("schema_version") == 1,
            "integrity",
            f"terminal completion schema differs: {campaign}",
        )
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
        require(summary.get("schema_version") == 1, "integrity", "summary schema differs")
        require(summary.get("campaign") == str(campaign), "integrity", "summary campaign differs")
        require(
            summary.get("campaign_manifest_sha256") == sha256(manifest_path),
            "integrity",
            "summary campaign-manifest digest differs",
        )
        require(summary.get("attempt_id") == attempt_id, "integrity", "summary attempt differs")
        summary_hydrophone = summary.get("hydrophone")
        if hydrophone == 1 and summary_hydrophone is None:
            # The pinned legacy H1 aggregate predates this summary field.  Its
            # manifest and the separately authenticated paired scorer both bind
            # the population to hydrophone 1.
            pass
        else:
            require(
                summary_hydrophone == hydrophone,
                "integrity",
                "summary hydrophone differs",
            )
        require(summary.get("cells") == EXPECTED_CELLS, "integrity", "summary cell count differs")
        require(summary.get("expected_cases") == EXPECTED_CASES, "integrity", "summary population differs")
        require(summary.get("atomic_cases") == EXPECTED_CASES, "integrity", "atomic case count differs")
        require(summary.get("scored_payloads") == EXPECTED_CASES, "integrity", "scored population differs")
        require(summary.get("missing_cases") == 0, "integrity", "terminal campaign has missing cases")
        require(summary.get("invalid_cases") == 0, "integrity", "terminal campaign has invalid cases")
        require(summary.get("identity_failures") == 0, "integrity", "terminal campaign has identity failures")
        require(summary.get("ineligible_cases") == 0, "integrity", "terminal campaign has ineligible cases")
        require(
            summary.get("old_total_errors") == REGISTERED_OLD_TOTAL_ERRORS[hydrophone],
            "integrity",
            "summary old-DARIA total differs",
        )
        gates = summary.get("gates", {})
        require(gates.get("population_complete") is True, "integrity", "population is not complete")
        require(gates.get("case_identity_match") is True, "integrity", "case identities do not match")
        require(gates.get("all_outputs_eligible") is True, "integrity", "not all outputs are eligible")
        full_gate = gates.get("full_performance_gate_passed")
        require(isinstance(full_gate, bool), "integrity", "full-performance gate is absent")
        if hydrophone in (2, 3):
            require(gates.get("integrity_complete") is True, "integrity", "terminal integrity gate failed")
            require(
                summary.get("comparison_scope") == H23_COMPARISON_SCOPE,
                "integrity",
                "summary comparison scope differs",
            )
            require(
                summary.get("matched_full_objective_baseline_available") is False,
                "integrity",
                "summary baseline availability differs",
            )
            require(
                summary.get("provisional_gate") == H23_PROVISIONAL_GATE,
                "integrity",
                "summary provisional-gate label differs",
            )
            candidate_total = summary.get("candidate_total_errors")
            old_total = summary.get("old_total_errors")
            require(
                nonnegative_integer(candidate_total)
                and nonnegative_integer(old_total),
                "integrity",
                "summary error totals are invalid",
            )
            arithmetic_gate = within_five_percent(candidate_total, old_total)
            require(
                gates.get(
                    "candidate_total_errors_within_five_percent_of_old_daria"
                ) is arithmetic_gate,
                "integrity",
                "summary five-percent gate arithmetic differs",
            )
            require(
                gates.get("provisional_old_daria_only_gate_passed")
                is arithmetic_gate,
                "integrity",
                "summary provisional aggregate gate differs",
            )
            require(
                full_gate is arithmetic_gate,
                "integrity",
                "summary full gate differs from registered aggregate criterion",
            )
        expected_status = (
            "complete_passed"
            if full_gate is True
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
        return self.verify_aggregation(
            campaign, attempt_id, hydrophone=hydrophone
        )

    def wait_for_h1(self) -> TerminalRecord:
        completion = H1_ROOT / "aggregation" / "final" / "completion.json"
        announced = False
        while True:
            self.check_interrupted()
            if (
                completion.is_file()
                and H1_SCORE.is_file()
                and H1_SUITE_COMPLETION.is_file()
            ):
                break
            if not announced:
                self.state("waiting", "h1_terminal", h1_root=str(H1_ROOT))
                self.event(
                    "h1_wait",
                    root=H1_ROOT,
                    score=H1_SCORE,
                    suite_completion=H1_SUITE_COMPLETION,
                    service=H1_SERVICE_UNIT,
                    route_lock_held_while_waiting=False,
                )
                announced = True
            service = systemctl("is-active", H1_SERVICE_UNIT).stdout.strip()
            if service in ("active", "activating", "reloading"):
                if H1_SUITE_COMPLETION.is_file() and not completion.is_file():
                    raise QueueError(
                        "scientific",
                        "H1 suite terminated without the normalized-error full campaign",
                    )
                time.sleep(POLL_SECONDS)
                continue
            raise RetryableQueueError(
                f"{H1_SERVICE_UNIT} is {service!r} before authenticated H1 "
                "normalized-error terminal evidence exists"
            )
        self.state("authenticating", "h1_terminal")
        for path, expected in (
            (H1_SCORE_SCRIPT, H1_SCORE_SCRIPT_SHA256),
            (H1_DRIVER, H1_DRIVER_SHA256),
            (H1_SOURCE_SUMS, H1_SOURCE_SUMS_SHA256),
        ):
            require(path.is_file(), "integrity", f"H1 frozen source is absent: {path}")
            require(
                sha256(path) == expected,
                "integrity",
                f"H1 frozen source changed: {path}",
            )
        record = self.authenticate_terminal(
            H1_ROOT,
            hydrophone=1,
            attempt_id="DARIA-SIMP-NORMALIZED-ERROR-001",
            label="h1",
        )
        score = load_json(H1_SCORE)
        require(score.get("schema_version") == 1, "integrity", "H1 score schema differs")
        require(score.get("attempt_id") == "DARIA-SIMP-NORMALIZED-ERROR-001",
                "integrity", "H1 score attempt differs")
        require(score.get("candidate_campaign") == str(H1_ROOT.resolve()),
                "integrity", "H1 score campaign differs")
        require(score.get("candidate_completion_sha256") == record.completion_sha256,
                "integrity", "H1 score completion digest differs")
        require(score.get("candidate_source_sha256") == CANDIDATE_SHA256,
                "integrity", "H1 score candidate source differs")
        require(score.get("candidate_config") == CONFIG,
                "integrity", "H1 score candidate Config differs")
        require(score.get("effective_delta") == "Inf (pinned source default)",
                "integrity", "H1 score is not the normalized-error objective")
        require(score.get("paired_cases") == EXPECTED_CASES,
                "integrity", "H1 score population differs")
        require(score.get("paired_cells") == EXPECTED_CELLS,
                "integrity", "H1 score cell count differs")
        integrity = score.get("integrity")
        require(
            isinstance(integrity, dict)
            and integrity.get("candidate_aggregation_integrity") is True
            and integrity.get("baseline_aggregation_integrity") is True,
            "integrity",
            "H1 paired aggregation integrity failed",
        )
        require(
            score.get("baseline_campaign") == str(H1_BASELINE_ROOT.resolve()),
            "integrity",
            "H1 score baseline campaign differs",
        )
        baseline_completion = (
            H1_BASELINE_ROOT / "aggregation" / "final" / "completion.json"
        )
        baseline_completion_sha256 = (
            sha256(baseline_completion) if baseline_completion.is_file() else ""
        )
        require(
            baseline_completion_sha256 == H1_BASELINE_COMPLETION_SHA256
            and score.get("baseline_completion_sha256")
            == baseline_completion_sha256,
            "integrity",
            "H1 score baseline completion digest differs",
        )
        baseline_completion_record = load_json(baseline_completion)
        require(
            baseline_completion_record.get("schema_version") == 1
            and baseline_completion_record.get("status")
            in ("complete_passed", "complete_failed"),
            "integrity",
            "H1 baseline completion is not terminal",
        )
        baseline_summary_path = (
            H1_BASELINE_ROOT / "aggregation" / "final" / "summary.json"
        )
        require(
            baseline_completion_record.get("artifact_sha256", {}).get(
                "summary.json"
            ) == sha256(baseline_summary_path),
            "integrity",
            "H1 baseline summary digest differs",
        )
        baseline_summary = load_json(baseline_summary_path)
        candidate_summary = load_json(
            H1_ROOT / "aggregation" / "final" / "summary.json"
        )
        candidate_total = score.get("candidate_total_errors")
        baseline_total = score.get("baseline_total_errors")
        old_total = score.get("old_daria_total_errors")
        require(
            all(
                nonnegative_integer(value)
                for value in (candidate_total, baseline_total, old_total)
            ),
            "integrity",
            "H1 score totals are invalid",
        )
        require(
            candidate_total == candidate_summary.get("candidate_total_errors"),
            "integrity",
            "H1 score candidate total differs from its aggregation",
        )
        require(
            baseline_total == H1_BASELINE_TOTAL_ERRORS
            == baseline_summary.get("candidate_total_errors"),
            "integrity",
            "H1 score baseline total differs from its aggregation",
        )
        require(
            old_total == REGISTERED_OLD_TOTAL_ERRORS[1]
            == baseline_summary.get("old_total_errors"),
            "integrity",
            "H1 score old-DARIA total differs from its aggregation",
        )
        arithmetic_gate = (
            within_five_percent(candidate_total, baseline_total)
            and within_five_percent(candidate_total, old_total)
        )
        selection_gate = score.get("selection_gate")
        require(
            isinstance(selection_gate, dict)
            and set(selection_gate) == {"criterion", "passed"},
            "integrity",
            "H1 selection gate fields differ",
        )
        require(
            selection_gate.get("criterion")
            == "aggregate total payload errors within five percent of both references",
            "integrity",
            "H1 selection criterion differs",
        )
        require(
            selection_gate.get("passed") is arithmetic_gate,
            "integrity",
            "H1 selection gate arithmetic differs",
        )
        score_passed = score.get("passed")
        require(isinstance(score_passed, bool), "integrity", "H1 score result is absent")
        require(
            score_passed is arithmetic_gate,
            "integrity",
            "H1 score result differs from the authenticated selection gate",
        )

        receipt: dict[str, str] = {}
        try:
            for raw_line in H1_SUITE_COMPLETION.read_text(encoding="utf-8").splitlines():
                key, separator, value = raw_line.partition("=")
                require(bool(separator) and key not in receipt, "integrity",
                        "H1 suite completion contains an invalid line")
                receipt[key] = value
        except OSError as error:
            raise QueueError("integrity", f"cannot read H1 suite completion: {error}") from error
        expected_keys = {
            "finished_utc", "status", "selected_attempt", "selected_label",
            "selected_campaign", "attempted_full_candidate", "full_score_exit",
            "full_outcome_sha256", "selected_completion_sha256",
            "candidate_full_score_sha256",
        }
        require(set(receipt) == expected_keys, "integrity", "H1 suite receipt fields differ")
        require(receipt["attempted_full_candidate"] == "DARIA-SIMP-NORMALIZED-ERROR-001",
                "integrity", "H1 suite candidate differs")
        require(receipt["full_score_exit"] == ("0" if score_passed else "2"),
                "integrity", "H1 suite score exit differs")
        require(receipt["candidate_full_score_sha256"] == sha256(H1_SCORE),
                "integrity", "H1 suite score digest differs")
        expected_selection = (
            {
                "status": "normalized_error_passed_full_gate",
                "selected_attempt": "DARIA-SIMP-NORMALIZED-ERROR-001",
                "selected_label": "normalized_error",
                "selected_campaign": str(H1_ROOT),
                "selected_completion_sha256": record.completion_sha256,
            }
            if score_passed
            else {
                "status": "normalized_error_rejected_full_gate",
                "selected_attempt": "BASELINE-RETAINED",
                "selected_label": "baseline",
                "selected_campaign": "not_run",
                "selected_completion_sha256": str(
                    score["baseline_completion_sha256"]
                ),
            }
        )
        for key, expected in expected_selection.items():
            require(
                receipt.get(key) == expected,
                "integrity",
                f"H1 suite selection {key} differs",
            )
        outcome_path = H1_SUITE_ROOT / "full-outcome-normalized_error.txt"
        require(outcome_path.is_file(), "integrity", "H1 full outcome receipt is absent")
        require(receipt["full_outcome_sha256"] == sha256(outcome_path),
                "integrity", "H1 suite outcome digest differs")
        outcome: dict[str, str] = {}
        try:
            for raw_line in outcome_path.read_text(encoding="utf-8").splitlines():
                key, separator, value = raw_line.partition("=")
                require(bool(separator) and key not in outcome, "integrity",
                        "H1 full outcome contains an invalid line")
                outcome[key] = value
        except OSError as error:
            raise QueueError("integrity", f"cannot read H1 full outcome: {error}") from error
        require(
            set(outcome) == {
                "finished_utc", "attempt", "label", "controller_exit",
                "full_score_exit", "campaign", "campaign_completion_sha256",
                "full_score_sha256",
            },
            "integrity",
            "H1 full outcome fields differ",
        )
        require(outcome["attempt"] == "DARIA-SIMP-NORMALIZED-ERROR-001",
                "integrity", "H1 full outcome attempt differs")
        require(outcome["label"] == "normalized_error",
                "integrity", "H1 full outcome label differs")
        require(outcome["campaign"] == str(H1_ROOT),
                "integrity", "H1 full outcome campaign differs")
        require(outcome["campaign_completion_sha256"] == record.completion_sha256,
                "integrity", "H1 full outcome completion digest differs")
        require(outcome["full_score_sha256"] == sha256(H1_SCORE),
                "integrity", "H1 full outcome score digest differs")
        require(outcome["full_score_exit"] == ("0" if score_passed else "2"),
                "integrity", "H1 full outcome score exit differs")
        expected_controller_exit = "0" if record.status == "complete_passed" else "2"
        require(
            outcome["controller_exit"] in (expected_controller_exit, "99"),
            "integrity",
            "H1 full outcome controller exit differs",
        )
        self.event(
            "h1_authenticated",
            status=record.status,
            completion_sha256=record.completion_sha256,
            score_sha256=sha256(H1_SCORE),
            score_passed=score_passed,
            suite_completion_sha256=sha256(H1_SUITE_COMPLETION),
        )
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

    def verify_gate(self, spec: CampaignSpec, profile: str) -> dict[str, Any]:
        self.verify_scaffold_binding(spec)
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
                record = module.verify_anchor(spec.anchor, *common)
            elif profile == "screen5":
                record = module.verify_screen(spec.screen, *common)
            else:
                raise QueueError("integrity", f"unknown gate profile: {profile}")
        except SystemExit as error:
            raise QueueError(
                "integrity",
                f"{spec.tag} {profile} integrity gate did not authenticate: {error}",
            ) from error
        except QueueError:
            raise
        except Exception as error:
            raise QueueError(
                "integrity", f"cannot authenticate {spec.tag} {profile}: {error}"
            ) from error
        require(isinstance(record, dict), "integrity", f"{profile} gate record is invalid")
        return record

    def run_gate(self, spec: CampaignSpec, profile: str) -> None:
        self.verify_scaffold_binding(spec)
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
        self.verify_scaffold_binding(spec)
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
                "DARIA-SIMP-NORMALIZED-ERROR-001",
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

    def queue_completion_record(
        self,
        terminals: Mapping[str, TerminalRecord],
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
            "comparison_scope": QUEUE_COMPARISON_SCOPE,
            "matched_h2_h3_full_objective_baseline_available": False,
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
        require(
            set(completion) == {
                "schema_version",
                "queue_id",
                "status",
                "finished_utc",
                "sequential_order",
                "authenticated_cases_per_hydrophone",
                "single_worker_policy",
                "comparison_scope",
                "matched_h2_h3_full_objective_baseline_available",
                "campaigns",
            },
            "integrity",
            "queue completion field set differs",
        )
        require(completion.get("schema_version") == 1, "integrity", "queue completion schema differs")
        require(completion.get("queue_id") == QUEUE_ID, "integrity", "queue completion ID differs")
        require(completion.get("status") == "complete", "integrity", "queue completion is invalid")
        require(
            isinstance(completion.get("finished_utc"), str)
            and bool(completion.get("finished_utc")),
            "integrity",
            "queue completion timestamp is absent",
        )
        require(completion.get("sequential_order") == ["h1", "h2", "h3"], "integrity", "queue order differs")
        require(
            completion.get("authenticated_cases_per_hydrophone") == EXPECTED_CASES,
            "integrity",
            "queue authenticated case count differs",
        )
        require(
            completion.get("comparison_scope") == QUEUE_COMPARISON_SCOPE,
            "integrity",
            "queue comparison scope differs",
        )
        require(
            completion.get("matched_h2_h3_full_objective_baseline_available")
            is False,
            "integrity",
            "queue H2/H3 baseline availability differs",
        )
        policy = completion.get("single_worker_policy", {})
        require(
            policy == {
                "second_worker_min_available_mib": SECOND_WORKER_MIN_AVAILABLE_MIB,
                "host_physical_memory_is_below_threshold": True,
            },
            "integrity",
            "single-worker launch policy differs",
        )
        campaigns = completion.get("campaigns")
        require(isinstance(campaigns, dict) and set(campaigns) == {"h1", "h2", "h3"}, "integrity", "queue campaign map differs")
        authenticated_h1 = self.wait_for_h1()
        for name, (root, hydrophone, attempt_id) in self.terminal_roots().items():
            record = (
                authenticated_h1
                if name == "h1"
                else self.authenticate_terminal(
                    root,
                    hydrophone=hydrophone,
                    attempt_id=attempt_id,
                    label=name,
                )
            )
            expected = campaigns[name]
            require(
                isinstance(expected, dict)
                and set(expected)
                == {
                    "root",
                    "scientific_status",
                    "completion_sha256",
                    "summary_sha256",
                },
                "integrity",
                f"{name} queue campaign fields differ",
            )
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

            self.event("queue_start", order="h1,h2,h3")
            terminals: dict[str, TerminalRecord] = {"h1": self.wait_for_h1()}
            for spec in CAMPAIGNS:
                self.run_gate(spec, "anchor")
                self.run_gate(spec, "screen5")
                self.prepare_campaign(spec)
                terminals[spec.tag] = self.run_campaign(spec)

            completion = self.queue_completion_record(terminals)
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
            runner.verify_scaffold_binding(spec)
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
