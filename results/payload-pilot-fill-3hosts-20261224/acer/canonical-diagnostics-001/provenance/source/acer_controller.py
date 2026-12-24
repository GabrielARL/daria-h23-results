"""Windows host-bound controller for the Acer assignment.

The numerical worker remains the frozen Julia baseline worker and one Julia
thread. This adapter only supplies Windows locking, path binding, durable log
ownership, and an exact batch boundary; it never retries a failed batch.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import msvcrt
from pathlib import Path
import os
import subprocess
import sys
import tomllib


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--registration", required=True)
    parser.add_argument("--batch", required=True)
    args = parser.parse_args()
    registration_path = Path(args.registration).resolve()
    registration = tomllib.loads(registration_path.read_text(encoding="utf-8"))
    if registration.get("numerical_launch_authorized") is not True:
        raise SystemExit("registration does not authorize numerical launch")
    if registration.get("host_ack_verified") is not True:
        raise SystemExit("host acknowledgement gate is not verified")
    if registration.get("automatic_retry") is not False:
        raise SystemExit("automatic retry must remain disabled")
    run = Path(registration["output_root"]).resolve()
    lock_path = Path(registration["lock_path"]).resolve()
    owner_path = Path(registration["lock_owner_file"]).resolve()
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    if not lock_path.exists():
        lock_path.write_bytes(b"\0")
    lock = lock_path.open("r+b")
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError as error:
        lock.close()
        raise SystemExit(f"numerical lock is already held: {lock_path}") from error
    owner_path.write_text(str(registration["lock_token"]), encoding="utf-8", newline="")
    logs = run / "logs"
    logs.mkdir(exist_ok=True)
    started = {"status": "started", "started_utc": now(),
               "registration": str(registration_path),
               "batch": str(Path(args.batch).resolve()), "automatic_retry": False}
    (logs / "controller-started.json").write_text(
        json.dumps(started, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    julia = Path(registration["julia"])
    # The capsule keeps the runnable Julia project under project_root.  The
    # scaffold manifest is a publication reference and its relative package
    # siblings are not present in the Windows package tree.
    project = Path(registration["project_root"])
    worker = Path(registration["implementation_root"]) / "baseline_worker_windows.jl"
    command = [str(julia), "--startup-file=no", "--threads=1", f"--project={project}",
               str(worker), "--registration", str(registration_path),
               "--case-list", str(Path(args.batch).resolve())]
    env = os.environ.copy()
    env.update({
        "JULIA_NUM_THREADS": "1", "OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1",
        "MKL_NUM_THREADS": "1", "BLIS_NUM_THREADS": "1", "GOTO_NUM_THREADS": "1",
        "VECLIB_MAXIMUM_THREADS": "1", "NUMEXPR_NUM_THREADS": "1", "FFTW_NUM_THREADS": "1",
        "OMP_DYNAMIC": "FALSE", "MKL_DYNAMIC": "FALSE", "JULIA_PKG_OFFLINE": "true",
        "JULIA_PKG_PRECOMPILE_AUTO": "0", "JULIA_DEPOT_PATH": str(registration["julia_depot"]),
        "DARIA_PACKAGE_ROOT": str(registration["package_root"]),
    })
    log_path = logs / ("worker-" + Path(args.batch).stem + ".log")
    try:
        with log_path.open("xb") as log:
            result = subprocess.run(command, cwd=run, env=env, stdout=log,
                                    stderr=subprocess.STDOUT, check=False)
        terminal = {"status": "passed" if result.returncode == 0 else "failed_requires_review",
                    "exit_code": result.returncode, "finished_utc": now(),
                    "automatic_retry": False, "log": str(log_path)}
        (logs / "controller-terminal.json").write_text(
            json.dumps(terminal, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        return result.returncode
    finally:
        try:
            owner_path.unlink()
        except FileNotFoundError:
            pass
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)
        finally:
            lock.close()


if __name__ == "__main__":
    raise SystemExit(main())
