"""Run the allocation- and algorithm-optimized DARIA H2/H3 campaign in WSL."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys


PACKAGE_ROOT = Path("/mnt/c/DARIA_H23")
WORK_ROOT = Path(__file__).resolve().parent
HARNESS = WORK_ROOT / "opt_harness"
LINUX_DEPOT = Path("/opt/daria-depot")
NATIVE_RESULTS = Path("/opt/daria-optgc-results")
WINDOWS_RESULTS = Path("/mnt/c/DARIA_H23_OPTGC_RESULTS")
WORKERS = 2
RSS_LIMIT_MIB = 2000
CANDIDATE_SHA256 = (
    "d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a"
)
ATTEMPT_IDS = {
    2: "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-OPTGC-002",
    3: "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-OPTGC-002",
}

sys.path.insert(0, str(PACKAGE_ROOT / "app"))
import portable_runner as runner  # noqa: E402


ORIGINAL_PATHS = runner.paths
ORIGINAL_RUN_LOGGED = runner.run_logged


def release_linux_paths() -> dict[str, Path]:
    item = ORIGINAL_PATHS()
    item["julia"] = item["root"] / "runtime" / "julia-linux" / "bin" / "julia"
    item["python"] = Path(sys.executable)
    return item


def optimized_paths() -> dict[str, Path]:
    item = release_linux_paths()
    item["harness"] = HARNESS
    item["julia"] = item["root"] / "runtime" / "julia-linux" / "bin" / "julia"
    item["python"] = Path(sys.executable)
    item["results"] = NATIVE_RESULTS
    return item


def optimized_environment() -> dict[str, str]:
    item = optimized_paths()
    env = os.environ.copy()
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    ):
        env[name] = "1"
    env["OMP_DYNAMIC"] = "FALSE"
    env["MKL_DYNAMIC"] = "FALSE"
    env["JULIA_DEPOT_PATH"] = os.pathsep.join(
        (str(LINUX_DEPOT), str(item["depot"]))
    )
    env["JULIA_PKG_OFFLINE"] = "true"
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["JULIA_HEAP_SIZE_HINT"] = "2G"
    env["MALLOC_ARENA_MAX"] = "2"
    env["MALLOC_TRIM_THRESHOLD_"] = "131072"
    env["DARIA_PORTABLE_RUN"] = "1"
    env["DARIA_DATA_ROOT"] = str(item["data"])
    env["DARIA_REFERENCE_ROOT"] = str(item["old"])
    env["PYTHONUTF8"] = "1"
    return env


def optimized_run_logged(command, *, env, log, accepted=(0,)) -> int:
    """Apply a bounded-RSS restart policy without changing frozen sources."""
    adjusted = list(command)
    if any(str(value).endswith("run_campaign_worker.jl") for value in adjusted):
        try:
            marker = adjusted.index("--rss-limit-mib")
            adjusted[marker + 1] = str(RSS_LIMIT_MIB)
        except (ValueError, IndexError):
            pass
    return ORIGINAL_RUN_LOGGED(
        adjusted, env=env, log=log, accepted=accepted
    )


def install_optimized_identity() -> None:
    runner.PACKAGE_ID = "DARIA_H23_OPTGC_WINDOWS_2CORE_002"
    runner.CANDIDATE_SHA256 = CANDIDATE_SHA256
    runner.ATTEMPT_IDS = ATTEMPT_IDS
    runner.paths = optimized_paths
    runner.execution_environment = optimized_environment
    runner.run_logged = optimized_run_logged


def sync_results_to_windows(hydrophone: int | None = None) -> None:
    names = [f"h{hydrophone}"] if hydrophone is not None else ["h2", "h3"]
    WINDOWS_RESULTS.mkdir(parents=True, exist_ok=True)
    for name in names:
        source = NATIVE_RESULTS / name
        if not source.is_dir():
            continue
        destination = WINDOWS_RESULTS / name
        destination.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["rsync", "-a", f"{source}/", f"{destination}/"], check=True
        )
    summary = NATIVE_RESULTS / "WINDOWS_RUN_SUMMARY.json"
    if summary.is_file():
        subprocess.run(["rsync", "-a", str(summary), f"{WINDOWS_RESULTS}/"], check=True)


def start_affinity_manager() -> None:
    subprocess.Popen(
        [sys.executable, str(WORK_ROOT / "PIN_OPTIMIZED_DARIA_WORKERS.py")],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def start_publisher() -> None:
    script = WORK_ROOT / "PUBLISH_OPTIMIZED_RESULTS.py"
    windows_python = PACKAGE_ROOT / "runtime" / "python" / "python.exe"
    if not script.is_file() or not windows_python.is_file():
        return
    WINDOWS_RESULTS.mkdir(parents=True, exist_ok=True)
    windows_script = subprocess.run(
        ["wslpath", "-w", str(script)], check=True, capture_output=True, text=True
    ).stdout.strip()
    try:
        log = (WINDOWS_RESULTS / "publisher.log").open("ab", buffering=0)
        subprocess.Popen(
            [str(windows_python), windows_script, "--watch"],
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
    except OSError as error:
        # A Windows watcher may already own the append handle.  Publication is
        # deliberately independent and must never block offline computation.
        print(f"Publisher startup deferred: {error}", flush=True)


def resource_record() -> dict[str, float | int]:
    if not Path("/proc/sys/fs/binfmt_misc/WSLInterop").exists():
        raise runner.PackageError("the optimized launcher must run inside WSL")
    item = optimized_paths()
    if not item["julia"].is_file() or not LINUX_DEPOT.is_dir():
        raise runner.PackageError("the verified Linux Julia runtime or depot is absent")
    logical = os.cpu_count() or 0
    if logical < WORKERS:
        raise runner.PackageError(
            f"fewer than {WORKERS} logical processors are available"
        )
    values: dict[str, int] = {}
    with Path("/proc/meminfo").open(encoding="ascii") as handle:
        for line in handle:
            name, value = line.split(":", 1)
            fields = value.split()
            if fields:
                values[name] = int(fields[0])
    gib = 1024**3
    free = shutil.disk_usage(NATIVE_RESULTS).free
    if free < 12 * gib:
        raise runner.PackageError("at least 12 GiB free native disk is required")
    return {
        "logical_processors": logical,
        "installed_ram_gib": round(values.get("MemTotal", 0) * 1024 / gib, 2),
        "available_ram_gib": round(values.get("MemAvailable", 0) * 1024 / gib, 2),
        "free_disk_gib": round(free / gib, 2),
    }


def run() -> int:
    # Authenticate the untouched release before installing the new candidate
    # identity and separate results root.
    runner.paths = release_linux_paths
    runner.execution_environment = optimized_environment
    print(f"Verifying pinned source package {runner.PACKAGE_ID} ...", flush=True)
    # The finalizer's 10,666-file release receipt was authenticated before the
    # archived campaign.  Recheck every scientific/source pin and the runtime
    # smoke test here without rereading the unchanged bundled depot bytewise.
    verification = runner.verify_package(receipt=False)
    print(
        f"Verified pinned release candidate {verification['candidate_sha256']} "
        "and frozen scientific inputs.", flush=True,
    )
    install_optimized_identity()
    NATIVE_RESULTS.mkdir(parents=True, exist_ok=True)
    resources = resource_record()
    start_affinity_manager()
    start_publisher()
    print(
        "GC-OPTIMIZED PHYSICAL-CORE WSL MODE: two pinned single-threaded workers, "
        f"2 GiB heap hint, {RSS_LIMIT_MIB} MiB bounded-RSS restart, "
        "authenticated gates and per-case receipts enabled.",
        flush=True,
    )
    print(
        "Resource check: "
        f"{resources['logical_processors']} logical processors, "
        f"{resources['installed_ram_gib']} GiB WSL RAM, "
        f"{resources['available_ram_gib']} GiB available WSL RAM, "
        f"{resources['free_disk_gib']} GiB free native disk.", flush=True,
    )

    codes: dict[int, int] = {}
    with runner.package_run_lock(NATIVE_RESULTS):
        try:
            for hydrophone in (2, 3):
                print(f"\n=== H{hydrophone}: {ATTEMPT_IDS[hydrophone]} ===", flush=True)
                codes[hydrophone] = runner.run_hydrophone(hydrophone, WORKERS)
                sync_results_to_windows(hydrophone)
                if codes[hydrophone] == 3:
                    break
        except (runner.PackageError, OSError, subprocess.SubprocessError) as error:
            try:
                runner.write_terminal_receipt(codes, failure=str(error))
                sync_results_to_windows()
            except (OSError, subprocess.SubprocessError):
                pass
            raise
        runner.write_terminal_receipt(codes)
        sync_results_to_windows()
    if any(code == 3 for code in codes.values()):
        return 3
    return 2 if any(code == 2 for code in codes.values()) else 0


def status() -> int:
    install_optimized_identity()
    print(runner.json.dumps(runner.status(), indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(status() if len(sys.argv) > 1 and sys.argv[1] == "status" else run())
    except (runner.PackageError, OSError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise SystemExit(3)
