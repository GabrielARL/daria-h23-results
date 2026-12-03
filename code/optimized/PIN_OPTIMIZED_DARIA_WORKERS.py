"""Pin each optimized DARIA Julia worker lane to a distinct WSL CPU."""

from __future__ import annotations

import fcntl
import os
from pathlib import Path
import time


LOCK = Path("/tmp/daria-optimized-affinity-manager.lock")


def command_line(process: Path) -> list[str]:
    try:
        return [
            value.decode("utf-8", "replace")
            for value in (process / "cmdline").read_bytes().split(b"\0")
            if value
        ]
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        return []


def main() -> int:
    lock = LOCK.open("w")
    try:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0

    idle_checks = 0
    while idle_checks < 30:
        parent_active = False
        workers = 0
        for process in Path("/proc").iterdir():
            if not process.name.isdigit():
                continue
            args = command_line(process)
            if not args:
                continue
            joined = " ".join(args)
            if "OPTIMIZED_LINUX_RUN.py" in joined:
                parent_active = True
            if "run_campaign_worker.jl" not in joined:
                continue
            try:
                marker = args.index("--worker-index")
                worker_index = int(args[marker + 1])
                os.sched_setaffinity(int(process.name), {worker_index - 1})
                workers += 1
            except (ValueError, IndexError, OSError, ProcessLookupError):
                continue
        idle_checks = 0 if parent_active or workers else idle_checks + 1
        time.sleep(2)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
