#!/usr/bin/env python3
"""Run the frozen REBECCA fast-full H2 campaign, then H3, exactly once.

This is an orchestration layer only.  It never prepares or modifies a campaign.
Each campaign remains responsible for its own frozen worker, validation, and
aggregation logic.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
import fcntl
import hashlib
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
from typing import Iterable

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 on the campaign host
    import tomli as tomllib


QUEUE_ID = "REBECCA-FAST-FULL-RED-H23-QUEUE-001"
DISPLAY_LABEL = "REBECCA (fast-full)"
RECEIVER_ATTEMPT_ID = "FIX-FAST-FULLC-01"
RECEIVER_SOURCE_SHA256 = (
    "037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
)
CPU_LIST = "0,2"
EXPECTED_CASES = 9_024
EXPECTED_CELLS = 192
STATE_ROOT = Path(
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
    "rebecca-fast-full-red-h23-queue-001"
)


@dataclass(frozen=True)
class CampaignSpec:
    tag: str
    root: Path
    hydrophone: int
    attempt_id: str
    reference_index_sha256: str


CAMPAIGNS = (
    CampaignSpec(
        tag="h2",
        root=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h2-curve-001-a1"
        ),
        hydrophone=2,
        attempt_id="REBECCA-FAST-FULL-RED-H2-CURVE-001",
        reference_index_sha256=(
            "7d07642bfd183a2a47ace028f329a76d16db55611303fc6c599ea7bd966a9a89"
        ),
    ),
    CampaignSpec(
        tag="h3",
        root=Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
            "rebecca-fast-full-red-h3-curve-001-a1"
        ),
        hydrophone=3,
        attempt_id="REBECCA-FAST-FULL-RED-H3-CURVE-001",
        reference_index_sha256=(
            "56a0352965ed6a6f4c2f1792b4058ff3c671357de542651143f3522d82ce623d"
        ),
    ),
)


class QueueError(RuntimeError):
    def __init__(self, kind: str, message: str, exit_code: int = 2):
        super().__init__(message)
        self.kind = kind
        self.exit_code = exit_code


class QueueInterrupted(RuntimeError):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict:
    with path.open("rb") as stream:
        return tomllib.load(stream)


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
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
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        fsync_directory(path.parent)
    except BaseException:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass
        raise


def atomic_text(path: Path, content: str) -> None:
    atomic_bytes(path, content.encode("utf-8"))


def toml_scalar(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    escaped = (
        str(value)
        .replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )
    return f'"{escaped}"'


def flat_toml(record: dict) -> str:
    return "".join(f"{key} = {toml_scalar(value)}\n" for key, value in record.items())


def require(condition: bool, kind: str, message: str) -> None:
    if not condition:
        raise QueueError(kind, message)


def completion_digest(root: Path) -> str:
    return sha256(root / "campaign_completion.toml")


class QueueRunner:
    def __init__(
        self,
        campaigns: Iterable[CampaignSpec] = CAMPAIGNS,
        state_root: Path = STATE_ROOT,
    ):
        self.campaigns = tuple(campaigns)
        self.state_root = state_root
        self.current_child: subprocess.Popen | None = None
        self.received_signal: int | None = None
        self.lock_stream = None

    @property
    def event_path(self) -> Path:
        return self.state_root / "queue-events.log"

    def event(self, name: str, **fields) -> None:
        items = [utc_now(), name]
        items.extend(f"{key}={str(value).replace(chr(10), ' ')}" for key, value in fields.items())
        previous = self.event_path.read_text(encoding="utf-8") if self.event_path.is_file() else ""
        atomic_text(self.event_path, previous + " ".join(items) + "\n")

    def state(self, status: str, stage: str, spec: CampaignSpec | None = None) -> None:
        record = {
            "schema_version": 1,
            "queue_id": QUEUE_ID,
            "updated_utc": utc_now(),
            "status": status,
            "stage": stage,
            "active_campaign": "" if spec is None else spec.tag,
            "active_campaign_root": "" if spec is None else str(spec.root),
            "cpu_list": CPU_LIST,
        }
        atomic_text(self.state_root / "queue_state.toml", flat_toml(record))

    def acquire_lock(self) -> bool:
        self.state_root.mkdir(parents=True, exist_ok=True)
        self.lock_stream = (self.state_root / "queue.lock").open("a+")
        try:
            fcntl.flock(self.lock_stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print(f"{QUEUE_ID} is already active", file=sys.stderr)
            self.lock_stream.close()
            self.lock_stream = None
            return False
        return True

    def install_signal_handlers(self) -> None:
        def handle(signum, _frame):
            self.received_signal = signum
            child = self.current_child
            if child is not None and child.poll() is None:
                try:
                    os.killpg(child.pid, signum)
                except ProcessLookupError:
                    pass

        signal.signal(signal.SIGTERM, handle)
        signal.signal(signal.SIGINT, handle)

    def campaign_files(self, spec: CampaignSpec) -> dict[str, Path]:
        root = spec.root
        return {
            "campaign": root / "campaign.toml",
            "preflight": root / "preflight" / "receipt.toml",
            "source_lock": root / "frozen_sha256.csv",
            "reference": root / "frozen" / "evidence" / "reference_index.csv",
            "launcher": (
                root
                / "frozen"
                / "rebecca"
                / "runtime"
                / "experiments"
                / "rebecca_fast_full_red_curve_001"
                / "launch_detached.sh"
            ),
            "validator": (
                root
                / "frozen"
                / "rebecca"
                / "runtime"
                / "experiments"
                / "rebecca_red_curve_001"
                / "validate_campaign.py"
            ),
            "completion": root / "campaign_completion.toml",
            "frames": root / "frames.csv",
            "aggregate": root / "aggregate.csv",
        }

    def validate_contract(self, spec: CampaignSpec) -> tuple[dict, dict, dict[str, Path]]:
        root = spec.root
        require(root.is_dir(), "operational", f"campaign root is absent: {root}")
        require(root.resolve() == root, "integrity", f"campaign root is not canonical: {root}")
        files = self.campaign_files(spec)
        for label in ("campaign", "preflight", "source_lock", "reference", "launcher", "validator"):
            require(files[label].is_file(), "integrity", f"missing {label}: {files[label]}")

        try:
            campaign = load_toml(files["campaign"])
            preflight = load_toml(files["preflight"])
        except Exception as exc:
            raise QueueError("integrity", f"cannot parse campaign contract for {spec.tag}: {exc}") from exc

        require(campaign.get("attempt_id") == spec.attempt_id, "integrity", f"{spec.tag} attempt ID changed")
        require(campaign.get("display_label") == DISPLAY_LABEL, "integrity", f"{spec.tag} display label changed")
        require(campaign.get("status") == "prepared", "integrity", f"{spec.tag} is not prepared")
        population = campaign.get("population", {})
        require(population.get("hydrophone") == spec.hydrophone, "integrity", f"{spec.tag} hydrophone changed")
        require(population.get("expected_cases") == EXPECTED_CASES, "integrity", f"{spec.tag} population changed")
        require(population.get("expected_cells") == EXPECTED_CELLS, "integrity", f"{spec.tag} cell count changed")
        decoder = campaign.get("decoder", {})
        require(decoder.get("attempt_id") == RECEIVER_ATTEMPT_ID, "integrity", f"{spec.tag} receiver changed")
        require(decoder.get("source_sha256") == RECEIVER_SOURCE_SHA256, "integrity", f"{spec.tag} receiver source changed")
        require(campaign.get("execution", {}).get("workers") == 2, "integrity", f"{spec.tag} worker count changed")
        provenance = campaign.get("provenance", {})
        require(
            provenance.get("reference_index_sha256") == spec.reference_index_sha256,
            "integrity",
            f"{spec.tag} registered reference index changed",
        )
        require(
            provenance.get("receiver_source_sha256") == RECEIVER_SOURCE_SHA256,
            "integrity",
            f"{spec.tag} provenance receiver source changed",
        )
        require(
            sha256(files["source_lock"]) == provenance.get("frozen_lock_sha256"),
            "integrity",
            f"{spec.tag} frozen source lock changed",
        )
        require(
            sha256(files["reference"]) == spec.reference_index_sha256,
            "integrity",
            f"{spec.tag} reference index bytes changed",
        )
        campaign_preflight = campaign.get("preflight", {})
        require(campaign_preflight.get("hydrophone") == spec.hydrophone, "integrity", f"{spec.tag} preflight hydrophone changed")
        require(preflight.get("campaign_attempt_id") == spec.attempt_id, "integrity", f"{spec.tag} preflight attempt ID changed")
        require(preflight.get("hydrophone") == spec.hydrophone, "integrity", f"{spec.tag} preflight hydrophone changed")
        require(preflight.get("status") == "passed", "integrity", f"{spec.tag} preflight did not pass")
        require(preflight.get("launch_eligible") is True, "integrity", f"{spec.tag} preflight is not launch eligible")
        require(preflight.get("truth_scored") is False, "integrity", f"{spec.tag} preflight used truth")
        require(preflight.get("source_unchanged") is True, "integrity", f"{spec.tag} preflight source audit failed")
        require(preflight.get("receiver_attempt_id") == RECEIVER_ATTEMPT_ID, "integrity", f"{spec.tag} preflight receiver changed")
        require(preflight.get("receiver_source_sha256") == RECEIVER_SOURCE_SHA256, "integrity", f"{spec.tag} preflight source changed")
        require(preflight.get("reference_index_sha256") == spec.reference_index_sha256, "integrity", f"{spec.tag} preflight reference changed")
        require(
            preflight.get("source_lock_sha256") == provenance.get("frozen_lock_sha256"),
            "integrity",
            f"{spec.tag} preflight lock changed",
        )
        for field in (
            "three_layouts_authenticated",
            "persistent_plan_reuse_passed",
            "nested_mechanism_audit_passed",
        ):
            require(preflight.get(field) is True, "integrity", f"{spec.tag} preflight field {field} failed")
        return campaign, preflight, files

    def run_validator(self, spec: CampaignSpec, require_complete: bool, phase: str) -> None:
        _, _, files = self.validate_contract(spec)
        command = [sys.executable, "-B", str(files["validator"]), str(spec.root)]
        if require_complete:
            command.append("--require-complete")
        completed = subprocess.run(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        atomic_text(
            self.state_root / f"validation-{spec.tag}-{phase}.log",
            completed.stdout,
        )
        require(
            completed.returncode == 0,
            "integrity",
            f"{spec.tag} frozen campaign validation failed in {phase} (exit {completed.returncode})",
        )

    def completion_status(self, spec: CampaignSpec, campaign: dict, files: dict[str, Path]) -> str:
        path = files["completion"]
        if not path.is_file():
            return "missing"
        try:
            completion = load_toml(path)
        except Exception as exc:
            raise QueueError("integrity", f"cannot parse {spec.tag} completion: {exc}") from exc
        status = completion.get("status")
        if status == "partial":
            require(completion.get("execution_complete") is False, "integrity", f"{spec.tag} partial receipt claims complete execution")
            return "partial"
        if status == "complete_with_ineligible_cases":
            raise QueueError(
                "scientific",
                f"{spec.tag} completed with BER-ineligible cases; H3 is not authorized",
            )
        require(status == "complete", "integrity", f"{spec.tag} has unknown completion status {status!r}")
        expected = campaign["population"]
        checks = {
            "expected_cases": expected["expected_cases"],
            "completed_cases": expected["expected_cases"],
            "eligible_cases": expected["expected_cases"],
            "expected_cells": expected["expected_cells"],
            "complete_cells": expected["expected_cells"],
            "execution_complete": True,
            "ber_complete": True,
            "frozen_lock_sha256": campaign["provenance"]["frozen_lock_sha256"],
        }
        for field, expected_value in checks.items():
            require(
                completion.get(field) == expected_value,
                "integrity",
                f"{spec.tag} completion field {field} changed",
            )
        for label, field in (("frames", "frames_sha256"), ("aggregate", "aggregate_sha256")):
            require(files[label].is_file(), "integrity", f"{spec.tag} lacks {label}.csv")
            require(
                sha256(files[label]) == completion.get(field),
                "integrity",
                f"{spec.tag} {label}.csv is not authenticated by completion",
            )
        return "complete"

    def archive_stale_supervisor_pid(self, spec: CampaignSpec) -> bool:
        pid_path = spec.root / "logs" / "supervisor.pid"
        if not pid_path.is_file():
            return False
        try:
            pid = int(pid_path.read_text(encoding="utf-8").strip())
        except (OSError, ValueError) as exc:
            raise QueueError("integrity", f"invalid {spec.tag} supervisor PID file: {exc}") from exc
        alive = True
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            alive = False
        except PermissionError:
            alive = True
        command = b""
        if alive:
            try:
                command = Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ")
            except OSError:
                command = b""
        expected_root = str(spec.root).encode()
        if alive and expected_root in command and b"launch_detached.sh" in command:
            self.event("existing_supervisor_wait", campaign=spec.tag, pid=pid)
            self.state("running", "waiting_for_existing_supervisor", spec)
            while True:
                if self.received_signal is not None:
                    raise QueueInterrupted()
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(5)
            self.event("existing_supervisor_ended", campaign=spec.tag, pid=pid)
            return True

        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        archived = pid_path.with_name(f"supervisor.pid.stale-{QUEUE_ID.lower()}-{stamp}-{pid}")
        os.replace(pid_path, archived)
        fsync_directory(pid_path.parent)
        self.event(
            "stale_supervisor_pid_archived",
            campaign=spec.tag,
            pid=pid,
            reason="unrelated_live_pid" if alive else "dead_pid",
            archived=archived,
        )
        return False

    def launch_campaign(self, spec: CampaignSpec, launcher: Path) -> int:
        self.event("campaign_launch", campaign=spec.tag, root=spec.root, cpus=CPU_LIST)
        self.state("running", "campaign_workers", spec)
        command = ["/usr/bin/bash", str(launcher), str(spec.root), CPU_LIST]
        self.current_child = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            start_new_session=True,
        )
        output, _ = self.current_child.communicate()
        returncode = self.current_child.returncode
        self.current_child = None
        atomic_text(self.state_root / f"launcher-{spec.tag}-last.log", output)
        self.event("campaign_launcher_exit", campaign=spec.tag, returncode=returncode)
        if self.received_signal is not None:
            raise QueueInterrupted()
        return returncode

    def run_one(self, spec: CampaignSpec) -> str:
        self.state("running", "prelaunch_validation", spec)
        campaign, _, files = self.validate_contract(spec)
        self.run_validator(spec, require_complete=False, phase="before")
        status = self.completion_status(spec, campaign, files)
        if status == "complete":
            self.run_validator(spec, require_complete=True, phase="complete-skip")
            digest = completion_digest(spec.root)
            self.event("campaign_already_complete", campaign=spec.tag, completion_sha256=digest)
            return digest

        adopted = self.archive_stale_supervisor_pid(spec)
        if adopted:
            campaign, _, files = self.validate_contract(spec)
            self.run_validator(spec, require_complete=False, phase="after-existing-supervisor")
            status = self.completion_status(spec, campaign, files)
            require(
                status == "complete",
                "scientific",
                f"{spec.tag} existing supervisor ended without an authenticated complete campaign",
            )
            self.run_validator(spec, require_complete=True, phase="complete-after-existing-supervisor")
            return completion_digest(spec.root)

        returncode = self.launch_campaign(spec, files["launcher"])
        campaign, _, files = self.validate_contract(spec)
        self.run_validator(spec, require_complete=False, phase="after")
        status = self.completion_status(spec, campaign, files)
        if status == "complete":
            self.run_validator(spec, require_complete=True, phase="complete-after")
            digest = completion_digest(spec.root)
            self.event(
                "campaign_complete",
                campaign=spec.tag,
                launcher_returncode=returncode,
                completion_sha256=digest,
            )
            return digest
        if returncode != 0:
            raise QueueError(
                "scientific",
                f"{spec.tag} launcher exited {returncode} without an authenticated completion",
            )
        raise QueueError(
            "integrity",
            f"{spec.tag} launcher returned success without an authenticated completion",
        )

    def write_failure(self, error: QueueError, spec: CampaignSpec | None) -> None:
        record = {
            "schema_version": 1,
            "queue_id": QUEUE_ID,
            "status": "failed",
            "failed_utc": utc_now(),
            "failure_kind": error.kind,
            "campaign": "" if spec is None else spec.tag,
            "campaign_root": "" if spec is None else str(spec.root),
            "message": str(error),
            "automatic_retry_authorized": False,
        }
        atomic_text(self.state_root / "queue_failure.toml", flat_toml(record))

    def execute(self, acquire_lock: bool = True, install_signals: bool = True) -> int:
        if acquire_lock and not self.acquire_lock():
            return 0
        if install_signals:
            self.install_signal_handlers()
        active: CampaignSpec | None = None
        try:
            if (self.state_root / "queue_failure.toml").is_file():
                self.state("blocked", "failure_receipt_requires_review")
                self.event("queue_blocked_by_failure_receipt")
                return 2

            if (self.state_root / "queue_completion.toml").is_file():
                self.state("complete", "reauthenticating_completion")
                for active in self.campaigns:
                    campaign, _, files = self.validate_contract(active)
                    self.run_validator(active, require_complete=True, phase="queue-complete-reaudit")
                    require(
                        self.completion_status(active, campaign, files) == "complete",
                        "integrity",
                        f"{active.tag} no longer authenticates",
                    )
                self.state("complete", "finished")
                self.event("queue_already_complete")
                return 0

            self.event("queue_start", campaigns=",".join(spec.tag for spec in self.campaigns))
            digests: dict[str, str] = {}
            for active in self.campaigns:
                digests[active.tag] = self.run_one(active)
            completion = {
                "schema_version": 1,
                "queue_id": QUEUE_ID,
                "status": "complete",
                "finished_utc": utc_now(),
                "h2_campaign_root": str(self.campaigns[0].root),
                "h2_completion_sha256": digests["h2"],
                "h3_campaign_root": str(self.campaigns[1].root),
                "h3_completion_sha256": digests["h3"],
                "sequential_order": "h2_then_h3",
            }
            atomic_text(self.state_root / "queue_completion.toml", flat_toml(completion))
            self.state("complete", "finished")
            self.event("queue_complete", h2=digests["h2"], h3=digests["h3"])
            return 0
        except QueueInterrupted:
            self.state("paused", "signal_received", active)
            self.event("queue_paused", signal=self.received_signal, campaign="" if active is None else active.tag)
            return 0
        except QueueError as exc:
            self.write_failure(exc, active)
            self.state("failed", exc.kind, active)
            self.event("queue_failed", kind=exc.kind, campaign="" if active is None else active.tag, message=exc)
            return exc.exit_code
        except BaseException as exc:
            wrapped = QueueError("operational", f"unhandled queue exception: {exc}")
            self.write_failure(wrapped, active)
            self.state("failed", wrapped.kind, active)
            self.event("queue_failed", kind=wrapped.kind, campaign="" if active is None else active.tag, message=wrapped)
            return wrapped.exit_code
        finally:
            if self.lock_stream is not None:
                fcntl.flock(self.lock_stream.fileno(), fcntl.LOCK_UN)
                self.lock_stream.close()
                self.lock_stream = None


def main() -> int:
    if len(sys.argv) != 1:
        print("usage: run_queue.py", file=sys.stderr)
        return 64
    return QueueRunner().execute()


if __name__ == "__main__":
    raise SystemExit(main())
