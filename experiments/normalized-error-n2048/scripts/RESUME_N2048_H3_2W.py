#!/usr/bin/env python3
"""Resume the frozen H3 N=2048 campaign with two independent workers.

The frozen campaign manifest intentionally remains single-worker and the Julia
worker intentionally remains single-threaded.  This controller runs two
disjoint chunks concurrently, keeping the same worker-index (1) required by
that manifest while pinning the processes to separate physical CPUs.  It does
not alter the candidate, cost function, source snapshot, or case geometry.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import tomllib


CASES_PER_CHUNK = 188
EXPECTED_CASES = 9024
EXPECTED_CHUNKS = 48
ATTEMPT_ID = "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-N2048-ALGOPT-ACTIVESET-SINGLE-005"
CANDIDATE_SHA256 = "7b037d402c10d364520f4075c2da403a0def39fe20e489de4b605b738676e42c"
CONFIG = (
    "beta=0.8",
    "expected_variance_weight=1.0",
    "frequency_weight=0.2",
    "lambda=4.0",
    "noise_subtraction=1.0",
    "rho=3.0",
    "temporal_weight=1.0",
)


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def bounds(index: int) -> tuple[int, int, str]:
    start = index * CASES_PER_CHUNK + 1
    stop = start + CASES_PER_CHUNK - 1
    return start, stop, f"ordinal-{start:04d}-{stop:04d}"


def chunk_done(campaign: Path, index: int) -> bool:
    start, stop, label = bounds(index)
    path = campaign / "chunks" / f"{label}.toml"
    if not path.is_file():
        return False
    try:
        with path.open("rb") as handle:
            record = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError):
        return False
    return (
        record.get("status") == "finished"
        and record.get("attempt_id") == ATTEMPT_ID
        and record.get("ordinal_start") == start
        and record.get("ordinal_stop") == stop
    )


def environment() -> dict[str, str]:
    env = os.environ.copy()
    for name in (
        "JULIA_NUM_THREADS",
        "OPENBLAS_NUM_THREADS",
        "OMP_NUM_THREADS",
        "MKL_NUM_THREADS",
        "BLIS_NUM_THREADS",
        "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS",
        "NUMEXPR_NUM_THREADS",
        "FFTW_NUM_THREADS",
    ):
        env[name] = "1"
    env.update(
        {
            "OMP_DYNAMIC": "FALSE",
            "MKL_DYNAMIC": "FALSE",
            "JULIA_DEPOT_PATH": "/opt/daria-depot:/mnt/c/DARIA_H23/runtime/depot",
            "JULIA_PKG_OFFLINE": "true",
            "JULIA_PKG_PRECOMPILE_AUTO": "0",
            "JULIA_HEAP_SIZE_HINT": "2800M",
            "MALLOC_ARENA_MAX": "2",
            "MALLOC_TRIM_THRESHOLD_": "131072",
            "DARIA_PORTABLE_RUN": "1",
            "DARIA_DATA_ROOT": "/mnt/c/DARIA_H23/inputs/data",
            "DARIA_REFERENCE_ROOT": "/mnt/c/DARIA_H23/inputs/old_daria",
            "PYTHONUTF8": "1",
        }
    )
    return env


def worker_command(campaign: Path, scaffold: Path, index: int, cpu: int) -> list[str]:
    start, stop, label = bounds(index)
    command = [
        "taskset",
        "-c",
        str(cpu),
        "/mnt/c/DARIA_H23/runtime/julia-linux/bin/julia",
        "--startup-file=no",
        "--history-file=no",
        f"--project={scaffold / 'frozen' / 'environment'}",
        str(campaign / "source-snapshot" / "run_campaign_worker.jl"),
        "--campaign",
        str(campaign),
        "--scaffold",
        str(scaffold),
        "--ordinal-start",
        str(start),
        "--ordinal-stop",
        str(stop),
        "--chunk-label",
        label,
        # The frozen manifest requires maximum_workers=1.  The processes are
        # nevertheless safe to run concurrently because their chunks are
        # disjoint and all case writes are atomic.
        "--worker-index",
        "1",
        "--rss-limit-mib",
        "2800",
        "--candidate-source",
        str(campaign / "source-snapshot" / "candidate.jl"),
        "--source-sha256",
        CANDIDATE_SHA256,
        "--attempt-id",
        ATTEMPT_ID,
        "--outer-updates",
        "50",
        "--time-limit",
        "60",
        "--bit-kkt-tolerance",
        "1e-8",
        "--bit-max-sweeps",
        "50",
        "--channel-kkt-tolerance",
        "1e-10",
    ]
    for value in CONFIG:
        command.extend(("--config", value))
    return command


def run_chunk(campaign: Path, scaffold: Path, index: int, cpu: int) -> None:
    if chunk_done(campaign, index):
        return
    _, _, label = bounds(index)
    log_path = campaign / "logs" / f"{label}.log"
    command = worker_command(campaign, scaffold, index, cpu)
    retries = 0
    with log_path.open("a", encoding="utf-8", errors="backslashreplace") as log:
        while True:
            log.write(f"\nPARALLEL_CONTROLLER_UTC: {utc_now()} CPU: {cpu}\n")
            log.write("COMMAND: " + subprocess.list2cmdline(command) + "\n")
            log.flush()
            completed = subprocess.run(
                command,
                cwd="/mnt/c/DARIA_H23",
                env=environment(),
                stdout=log,
                stderr=subprocess.STDOUT,
                check=False,
            )
            log.write(f"EXIT: {completed.returncode}\n")
            log.flush()
            if completed.returncode == 0:
                if not chunk_done(campaign, index):
                    raise RuntimeError(f"{label} exited cleanly without a receipt")
                return
            if completed.returncode != 75:
                raise RuntimeError(f"{label} exited {completed.returncode}; see {log_path}")
            retries += 1
            if retries > CASES_PER_CHUNK:
                raise RuntimeError(f"{label} restarted excessively")


def atomic_json(path: Path, value: object) -> None:
    temporary = path.with_name(f".{path.name}.tmp")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaign", type=Path, required=True)
    parser.add_argument("--scaffold", type=Path, required=True)
    args = parser.parse_args()
    campaign = args.campaign.resolve(strict=True)
    scaffold = args.scaffold.resolve(strict=True)
    source = campaign / "source-snapshot" / "candidate.jl"
    worker = campaign / "source-snapshot" / "run_campaign_worker.jl"
    manifest = campaign / "campaign.toml"
    if sha256(source) != CANDIDATE_SHA256:
        raise RuntimeError("candidate source hash differs")
    if not worker.is_file() or not manifest.is_file():
        raise RuntimeError("campaign source or manifest is absent")

    pending = [index for index in range(EXPECTED_CHUNKS) if not chunk_done(campaign, index)]
    metadata = campaign / "parallel-2worker.json"
    atomic_json(
        metadata,
        {
            "status": "running",
            "workers": 2,
            "cpus": [0, 2],
            "worker_threads_each": 1,
            "manifest_sha256": sha256(manifest),
            "candidate_sha256": CANDIDATE_SHA256,
            "attempt_id": ATTEMPT_ID,
            "pending_chunks_at_start": len(pending),
            "started_utc": utc_now(),
        },
    )
    print(f"pending_chunks={len(pending)}", flush=True)
    assignments = [pending[lane::2] for lane in range(2)]
    lane_cpus = (0, 2)

    def lane_run(lane: int, indices: list[int]) -> None:
        cpu = lane_cpus[lane]
        for index in indices:
            run_chunk(campaign, scaffold, index, cpu)
            _, _, label = bounds(index)
            print(f"lane={lane + 1} cpu={cpu} complete {label}", flush=True)

    with ThreadPoolExecutor(max_workers=2) as executor:
        futures = {
            executor.submit(lane_run, lane, indices): lane
            for lane, indices in enumerate(assignments)
            if indices
        }
        for future in as_completed(futures):
            future.result()

    remaining = [index for index in range(EXPECTED_CHUNKS) if not chunk_done(campaign, index)]
    if remaining:
        atomic_json(metadata, {"status": "error", "remaining_chunks": remaining, "finished_utc": utc_now()})
        raise RuntimeError(f"chunks remain after controller exit: {remaining}")
    final = campaign / "aggregation" / "final"
    if not (final / "completion.json").is_file():
        final.mkdir(parents=True, exist_ok=True)
        aggregate = subprocess.run(
            [
                sys.executable,
                str(campaign / "source-snapshot" / "campaign_aggregate.py"),
                "--campaign",
                str(campaign),
                "--out",
                str(final),
            ],
            env=environment(),
            check=False,
        )
        if aggregate.returncode != 0:
            atomic_json(metadata, {"status": "aggregate_error", "finished_utc": utc_now()})
            raise RuntimeError("campaign aggregation failed")
    atomic_json(
        metadata,
        {
            "status": "complete",
            "workers": 2,
            "cpus": [0, 2],
            "aggregate_completion": str(final / "completion.json"),
            "finished_utc": utc_now(),
        },
    )
    print("status=complete", flush=True)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise
