"""Run the frozen DARIA H2/H3 campaign in WSL with four workers.

The packaged candidate, inputs, scaffold pins, receipt verification, anchor,
screen, per-case validation, and aggregation remain unchanged.  The only
execution changes use the verified Julia 1.12.6 Linux binary.  Four active
single-threaded workers match the package's original four-core execution model
while retaining the pinned cross-platform physical-identity waveform.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "app"))

import portable_runner as runner  # noqa: E402


WORKERS = 4
LINUX_DEPOT = Path("/opt/daria-depot")
_packaged_paths = runner.paths


def linux_paths() -> dict[str, Path]:
    """Use the frozen package through WSL-native executables."""

    item = _packaged_paths()
    item["julia"] = item["root"] / "runtime" / "julia-linux" / "bin" / "julia"
    item["python"] = Path(sys.executable)
    return item


def linux_execution_environment() -> dict[str, str]:
    item = linux_paths()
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
    env["OMP_DYNAMIC"] = "FALSE"
    env["MKL_DYNAMIC"] = "FALSE"
    env["JULIA_DEPOT_PATH"] = os.pathsep.join(
        (str(LINUX_DEPOT), str(item["depot"]))
    )
    env["JULIA_PKG_OFFLINE"] = "true"
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["DARIA_PORTABLE_RUN"] = "1"
    env["DARIA_DATA_ROOT"] = str(item["data"])
    env["DARIA_REFERENCE_ROOT"] = str(item["old"])
    env["PYTHONUTF8"] = "1"
    return env


runner.paths = linux_paths
runner.execution_environment = linux_execution_environment


def start_result_publisher() -> None:
    """Start the Windows-side authenticated result publisher if available."""

    command = Path("/mnt/c/Windows/System32/cmd.exe")
    batch = ROOT / "START_RESULT_PUBLISHER.bat"
    if not command.is_file() or not batch.is_file():
        return
    converted = subprocess.run(
        ["wslpath", "-w", str(batch)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    completed = subprocess.run(
        [str(command), "/d", "/c", converted],
        check=False,
        capture_output=True,
        text=True,
    )
    if completed.returncode:
        print(
            "WARNING: result publisher did not start: "
            + (completed.stderr.strip() or completed.stdout.strip()),
            flush=True,
        )


def memory_kib() -> tuple[int, int]:
    values: dict[str, int] = {}
    with Path("/proc/meminfo").open(encoding="ascii") as handle:
        for line in handle:
            name, value = line.split(":", 1)
            fields = value.split()
            if fields:
                values[name] = int(fields[0])
    return values.get("MemTotal", 0), values.get("MemAvailable", 0)


def low_memory_resources() -> dict[str, float | int]:
    if os.name != "posix" or not Path("/proc/sys/fs/binfmt_misc/WSLInterop").exists():
        raise runner.PackageError("this compatibility launcher must run inside WSL")
    if sys.maxsize <= 2**32:
        raise runner.PackageError("this launcher requires 64-bit Python")

    item = linux_paths()
    if not item["julia"].is_file():
        raise runner.PackageError(f"Linux Julia executable is absent: {item['julia']}")
    if not LINUX_DEPOT.is_dir():
        raise runner.PackageError(f"WSL-native Julia depot is absent: {LINUX_DEPOT}")

    logical = os.cpu_count() or 0
    if logical < WORKERS:
        raise runner.PackageError("WSL reports no usable logical processor")

    gib = 1024**3
    total_kib, available_kib = memory_kib()
    free = shutil.disk_usage(ROOT).free
    if free < 12 * gib:
        raise runner.PackageError(
            f"at least 12 GiB free disk is required; only {free / gib:.1f} GiB is free"
        )
    return {
        "logical_processors": logical,
        "workers": WORKERS,
        "installed_ram_gib": round(total_kib * 1024 / gib, 2),
        "available_ram_gib": round(available_kib * 1024 / gib, 2),
        "free_disk_gib": round(free / gib, 2),
    }


def run() -> int:
    resources = low_memory_resources()
    start_result_publisher()
    print(
        "FOUR-CORE WSL MODE: four active single-threaded workers; "
        "all packaged integrity and scientific gates remain enabled.",
        flush=True,
    )
    print(
        "Resource check: "
        f"{resources['logical_processors']} logical processors, "
        f"{resources['installed_ram_gib']} GiB WSL RAM, "
        f"{resources['available_ram_gib']} GiB available WSL RAM, "
        f"{resources['free_disk_gib']} GiB free disk.",
        flush=True,
    )

    codes: dict[int, int] = {}
    with runner.package_run_lock():
        try:
            print(f"Verifying {runner.PACKAGE_ID} ...", flush=True)
            verification = runner.verify_package()
            print(
                f"Verified candidate {verification['candidate_sha256']} and "
                f"{verification['receipt_entries']} packaged files.",
                flush=True,
            )
            for hydrophone in (2, 3):
                print(
                    f"\n=== H{hydrophone}: {runner.ATTEMPT_IDS[hydrophone]} ===",
                    flush=True,
                )
                codes[hydrophone] = runner.run_hydrophone(hydrophone, WORKERS)
                if codes[hydrophone] == 3:
                    break
        except (runner.PackageError, OSError, subprocess.SubprocessError) as error:
            try:
                runner.write_terminal_receipt(codes, failure=str(error))
            except OSError:
                pass
            raise
        runner.write_terminal_receipt(codes)

    if any(code == 3 for code in codes.values()):
        return 3
    return 2 if any(code == 2 for code in codes.values()) else 0


if __name__ == "__main__":
    try:
        raise SystemExit(run())
    except (runner.PackageError, OSError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise SystemExit(3)
