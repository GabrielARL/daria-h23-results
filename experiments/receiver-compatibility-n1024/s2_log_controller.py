#!/usr/bin/env python3
"""Single-worker, no-retry supervisor for the frozen s2-log hydrophone run.

The Julia worker owns scientific validation and resumable case receipts. This
controller owns process exclusivity, durable launch/status records, and shutdown.
It never treats progress alone, or a zero exit code alone, as completion.
"""
from __future__ import annotations

import argparse
import dataclasses
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import socket
import subprocess
import sys
import tempfile
import time
import tomllib
import uuid

TOTAL_CASES = 3 * 4 * 16 * 47
NUMERICAL_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
PROGRESS_READ_ATTEMPTS = 8
PROGRESS_READ_DELAY_SECONDS = 0.01


def timestamp():
    return datetime.now(timezone.utc).isoformat()


def sha256(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def atomic_json(path, document):
    """Replace one JSON receipt durably, without truncating its predecessor."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump(document, stream, indent=2, sort_keys=True, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


@dataclasses.dataclass(frozen=True)
class Configuration:
    hydrophone: int
    output: Path
    source_commit: str
    runner_dir: Path
    max_new_cases: int | None = None
    poll_seconds: float = 5.0
    stop_grace_seconds: float = 30.0
    numerical_lock: Path = NUMERICAL_LOCK

    def validate(self):
        if self.hydrophone not in (1, 2, 3):
            raise ValueError("hydrophone must be 1, 2, or 3")
        if not re.fullmatch(r"[0-9a-f]{40}", self.source_commit):
            raise ValueError("source commit must be a full lowercase 40-character SHA")
        if not self.output.is_absolute() or not self.runner_dir.is_absolute():
            raise ValueError("output and runner directory must be absolute paths")
        if self.max_new_cases is not None and self.max_new_cases <= 0:
            raise ValueError("max-new-cases must be positive")
        if self.poll_seconds <= 0 or self.stop_grace_seconds <= 0:
            raise ValueError("poll and stop-grace intervals must be positive")
        for name in ("run_julia.sh", "s2_log_campaign.jl"):
            if not (self.runner_dir / name).is_file():
                raise ValueError(f"missing worker source: {name}")


def prepare_plan(config):
    """Reject source or assignment drift when explicitly resuming this root."""
    document = {
        "schema_version": 1,
        "receiver": "s2-log",
        "hydrophone": config.hydrophone,
        "source_commit": config.source_commit,
        "runner_dir": str(config.runner_dir),
        "output": str(config.output),
        "total_cases": TOTAL_CASES,
        "max_new_cases": config.max_new_cases,
        "numerical_lock": str(config.numerical_lock),
        "source_sha256": {
            name: sha256(config.runner_dir / name)
            for name in ("run_julia.sh", "s2_log_campaign.jl")
        } | {"s2_log_controller.py": sha256(__file__)},
    }
    path = config.output / "controller_plan.json"
    if path.exists():
        if json.loads(path.read_text(encoding="utf-8")) != document:
            raise ValueError("controller plan differs: refusing assignment/source drift")
    else:
        atomic_json(path, document)
    return document


def worker_command(config):
    command = ["/usr/bin/flock", "-n", "--no-fork", str(config.numerical_lock), "bash",
               str(config.runner_dir / "run_julia.sh"), "s2_log_campaign.jl",
               "--hydrophone", str(config.hydrophone), "--output", str(config.output),
               "--source-commit", config.source_commit]
    if config.max_new_cases is not None:
        command += ["--max-new-cases", str(config.max_new_cases)]
    return command


def read_progress(config):
    path = config.output / "progress.toml"
    if not path.exists():
        return None
    document = None
    for attempt in range(PROGRESS_READ_ATTEMPTS):
        try:
            with path.open("rb") as stream:
                document = tomllib.load(stream)
            break
        except FileNotFoundError:
            # The Julia worker replaces progress.toml through a temporary
            # pathname.  A reader can observe the tiny rename window; that
            # is transient and must not be treated as worker corruption.
            if attempt + 1 == PROGRESS_READ_ATTEMPTS:
                return None
        except tomllib.TOMLDecodeError:
            # Likewise, retry if the reader caught the temporary file between
            # flush and rename.  Persistent malformed TOML still propagates.
            if attempt + 1 == PROGRESS_READ_ATTEMPTS:
                raise
        time.sleep(PROGRESS_READ_DELAY_SECONDS)
    if document is None:
        return None
    completed = document.get("completed_cases")
    total = document.get("total_cases")
    if (type(completed) is not int or type(total) is not int
            or total != TOTAL_CASES or not 0 <= completed <= total):
        raise ValueError("worker progress has invalid case counts")
    for key, expected in (("hydrophone", config.hydrophone),
                          ("source_commit", config.source_commit)):
        if key in document and document[key] != expected:
            raise ValueError(f"worker progress has foreign {key}")
    return document


def verify_completion(config):
    """Bind complete worker identities to both archived run and summary receipts."""
    path = config.output / "completion.toml"
    with path.open("rb") as stream:
        document = tomllib.load(stream)
    expected = {"status": "complete", "completed_cases": TOTAL_CASES,
                "total_cases": TOTAL_CASES, "hydrophone": config.hydrophone,
                "source_commit": config.source_commit}
    for key, value in expected.items():
        if document.get(key) != value:
            raise ValueError(f"completion has wrong {key}")
    if document.get("run_sha256") != sha256(config.output / "run.toml"):
        raise ValueError("completion run hash mismatch")
    summary_path = config.output / "summary.toml"
    if document.get("summary_sha256") != sha256(summary_path):
        raise ValueError("completion summary hash mismatch")
    with summary_path.open("rb") as stream:
        summary = tomllib.load(stream)
    for key, value in expected.items():
        if summary.get(key) != value:
            raise ValueError(f"summary has wrong {key}")
    if summary.get("run_sha256") != document["run_sha256"]:
        raise ValueError("summary has wrong run_sha256")
    return document


def supervise(config):
    """Run at most one child; failures require a new, explicit invocation."""
    config.validate()
    config.output.mkdir(parents=True, exist_ok=True)
    with (config.output / "controller.lock").open("a+") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("another controller owns this output root") from None
        prepare_plan(config)
        launch_id = str(uuid.uuid4())
        state = {"schema_version": 1, "launch_id": launch_id,
                 "hostname": socket.gethostname(), "controller_pid": os.getpid(),
                 "worker_pid": None, "hydrophone": config.hydrophone,
                 "source_commit": config.source_commit, "total_cases": TOTAL_CASES,
                 "completed_cases": 0, "current_case": "", "status": "starting",
                 "started_at": timestamp(), "updated_at": timestamp(),
                 "command": worker_command(config), "automatic_retries": 0}
        launch_path = config.output / "controller_launches" / f"{launch_id}.json"

        def persist():
            state["updated_at"] = timestamp()
            atomic_json(config.output / "status.json", state)
            atomic_json(launch_path, state)
            atomic_json(config.output / "controller_launch.json", state)

        requested = {"signal": None, "reason": None}

        def on_signal(number, _frame):
            if requested["reason"] is None:
                requested.update(signal=number, reason=signal.Signals(number).name)

        previous = {number: signal.signal(number, on_signal)
                    for number in (signal.SIGTERM, signal.SIGINT)}
        process = None
        termination_started = None
        integrity_error = None
        try:
            persist()
            if (config.output / "STOP").exists():
                state.update(status="paused", reason="STOP exists; no worker launched",
                             ended_at=timestamp())
                persist()
                return 0
            if requested["reason"]:
                state.update(status="interrupted", reason=requested["reason"],
                             ended_at=timestamp())
                persist()
                return 128 + requested["signal"]
            with (config.output / "worker.log").open("ab", buffering=0) as log:
                process = subprocess.Popen(state["command"], cwd=config.runner_dir,
                                           stdin=subprocess.DEVNULL, stdout=log,
                                           stderr=subprocess.STDOUT, start_new_session=True)
                state.update(status="running", worker_pid=process.pid)
                persist()
                while True:
                    exit_code = process.poll()
                    try:
                        progress = read_progress(config)
                        if progress:
                            state["worker_progress"] = progress
                            for key in ("completed_cases", "current_case"):
                                if key in progress:
                                    state[key] = progress[key]
                    except (OSError, ValueError, tomllib.TOMLDecodeError) as error:
                        integrity_error = f"invalid worker progress: {error}"
                        requested.update(reason="integrity failure", signal=signal.SIGTERM)
                    if exit_code is not None:
                        break
                    if (config.output / "STOP").exists() and requested["reason"] is None:
                        requested.update(reason="STOP", signal=signal.SIGTERM)
                    if requested["reason"]:
                        state.update(status="stopping", reason=requested["reason"])
                        if termination_started is None:
                            termination_started = time.monotonic()
                            try:
                                os.killpg(process.pid, requested["signal"])
                            except ProcessLookupError:
                                pass
                        elif time.monotonic() - termination_started > config.stop_grace_seconds:
                            try:
                                os.killpg(process.pid, signal.SIGKILL)
                            except ProcessLookupError:
                                pass
                    persist()
                    time.sleep(config.poll_seconds)
                process.wait()
            state.update(worker_exit_code=exit_code, ended_at=timestamp())
            if integrity_error:
                state.update(status="failed", reason=integrity_error)
                result = 1
            elif requested["reason"]:
                state.update(status="paused" if requested["reason"] == "STOP" else "interrupted",
                             reason=requested["reason"])
                result = 0 if requested["reason"] == "STOP" else 128 + requested["signal"]
            elif exit_code != 0:
                state.update(status="failed", reason="worker exited unsuccessfully; no retry")
                result = 1
            else:
                try:
                    completion = verify_completion(config)
                except (OSError, ValueError, tomllib.TOMLDecodeError) as error:
                    if (config.max_new_cases is not None
                            and not (config.output / "completion.toml").exists()
                            and state["completed_cases"] < TOTAL_CASES
                            and state.get("worker_progress", {}).get("status") == "paused"):
                        state.update(status="paused", reason="explicit max-new-cases limit",
                                     completion_note=str(error))
                        result = 0
                    else:
                        state.update(status="failed", reason=f"completion validation failed: {error}")
                        result = 1
                else:
                    state.update(status="complete", completed_cases=TOTAL_CASES,
                                 completion_sha256=sha256(config.output / "completion.toml"),
                                 worker_completion=completion)
                    result = 0
            persist()
            return result
        except BaseException as error:
            if process is not None and process.poll() is None:
                try:
                    os.killpg(process.pid, signal.SIGTERM)
                    process.wait(timeout=config.stop_grace_seconds)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
                except ProcessLookupError:
                    process.wait()
            state.update(status="failed", reason=f"controller failure: {type(error).__name__}: {error}",
                         ended_at=timestamp())
            persist()
            raise
        finally:
            for number, handler in previous.items():
                signal.signal(number, handler)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hydrophone", type=int, choices=(1, 2, 3), required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--runner-dir", "--repo", dest="runner_dir", type=Path,
                        default=Path(__file__).resolve().parent,
                        help="absolute path containing run_julia.sh and s2_log_campaign.jl")
    parser.add_argument("--max-new-cases", type=int)
    args = parser.parse_args(argv)
    try:
        return supervise(Configuration(**vars(args)))
    except (OSError, RuntimeError, ValueError) as error:
        print(f"s2-log controller: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
