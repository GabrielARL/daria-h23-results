#!/usr/bin/env python3
"""Run the authenticated DARIA H2/H3 transfer on native 64-bit Windows.

Four independent Julia processes are used.  Every Julia process, BLAS, FFTW,
and OpenMP remains single-threaded, so concurrency changes only wall-clock
execution and not the registered receiver schedule.
"""

from __future__ import annotations

import argparse
from contextlib import contextmanager
import csv
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import threading
import tomllib
from typing import Iterable, Mapping, Sequence


PACKAGE_ID = "DARIA_H23_WINDOWS_4CORE_001"
CANDIDATE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
)
EXPECTED_CASES = 9_024
CASES_PER_CHUNK = 188
EXPECTED_CHUNKS = 48
DEFAULT_WORKERS = 4
CASE_ARTIFACTS = {
    "input.toml",
    "lfm_trace.bin",
    "trace.bin",
    "payload.bin",
    "decoder-bits.bin",
    "posterior.bin",
    "terminal-channel.bin",
    "result.toml",
}
AGGREGATE_ARTIFACTS = {
    "summary.json",
    "frames.csv",
    "cells.csv",
    "diagnostics.json",
}
PILOTS = ("p025", "p05", "p15")
SNRS = tuple(range(0, 31, 2))
CONFIG = (
    "beta=0.8",
    "expected_variance_weight=1.0",
    "frequency_weight=0.2",
    "lambda=4.0",
    "noise_subtraction=1.0",
    "rho=3.0",
    "temporal_weight=1.0",
)
ATTEMPT_IDS = {
    2: "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-WIN4-001",
    3: "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-WIN4-001",
}
CASE_REGISTRY_SHA256 = {
    2: "c6a11ddfcb6dbd0a61a102c79ed99f8d855835636bf238980a4012b739576d50",
    3: "69a6f71370cade3b5910a38de2fceb8a84f57204f4bb7794c75dba5c8a289752",
}
SCAFFOLD_PINS = {
    2: {
        "campaign.toml": "a91d9b80f4c229d63e41f5a546662b42998e90e8092e6ac66c3679f12cea096b",
        "frozen_sha256.csv": "ffb0ddab69e2531ef85fcfe0f87c71498c21e1c78f6c3d2c2b7cd087d083eda7",
        "frozen/evidence/reference_index.csv": "7d07642bfd183a2a47ace028f329a76d16db55611303fc6c599ea7bd966a9a89",
        "frozen/evidence/reference_receipt.toml": "595e5beadc802569fedce29313fc2f64bfb6e86ba39e209ec6e0ad939bd227ec",
    },
    3: {
        "campaign.toml": "5de850e4da65a0f84fb82064bb6e54c88d532c7b3b4b795b0e1f6b1043d6f035",
        "frozen_sha256.csv": "6dca93832eb3cc195e670d0226bc79d7f5809779f100541c7c1d11f05c93afc0",
        "frozen/evidence/reference_index.csv": "56a0352965ed6a6f4c2f1792b4058ff3c671357de542651143f3522d82ce623d",
        "frozen/evidence/reference_receipt.toml": "3123decf2a3f883e678c34cbe6536ecaf76e3d8bc8ee5c6da581f9796aa2e39e",
    },
}
DATA_PINS = {
    "red_1.mat": "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    "red_2.mat": "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    "red_3.mat": "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    "red_4.mat": "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
}
OLD_DARIA_PINS = {
    2: {
        1: "396539666aca3624cd5ffd0750ec35ebbc057772385dc5c3ae277362cb1233c2",
        2: "8e0afc25ad5f597ceaea73f1a8d1b1645007c470eda82caab929f371f3e8b56f",
        3: "b1d3ee1ddc07391eb4de4ae9a699e2d67565e9d8cf9479c338fa47acfe1ac968",
        4: "900bf73a6311f56c0f14f17800e29f53426b2d59302ce94724c1a00bdec39079",
    },
    3: {
        1: "ddfab2940c0fa42001065bb2129cde193216b615dc35732cd7719ff79ba6d579",
        2: "26b0c6b45ee58710cce2a9e53c0f257d2be8dafbc927d2548538d0715f721dee",
        3: "1fa058b16b1ca898c21ee40b0c8a343892fd1f3955d048bf8bd7a4be02d4933a",
        4: "2720e3abfe11a03864b652b0ac19b1eb9d74df4a93cc2256e24d98fa0bb573c7",
    },
}


class PackageError(RuntimeError):
    """The portable package or a campaign artifact failed validation."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def package_root() -> Path:
    return Path(__file__).resolve().parents[1]


def paths() -> dict[str, Path]:
    root = package_root()
    return {
        "root": root,
        "harness": root / "app" / "harness",
        "scaffold2": root / "app" / "scaffolds" / "h2",
        "scaffold3": root / "app" / "scaffolds" / "h3",
        "data": root / "inputs" / "data",
        "old": root / "inputs" / "old_daria",
        "julia": root / "runtime" / "julia" / "bin" / "julia.exe",
        "depot": root / "runtime" / "depot",
        "python": root / "runtime" / "python" / "python.exe",
        "results": root / "results",
    }


def verify_hash(path: Path, expected: str, label: str) -> None:
    if not path.is_file():
        raise PackageError(f"{label} is absent: {path}")
    actual = sha256_file(path)
    if actual != expected:
        raise PackageError(f"{label} hash differs: {actual} != {expected}")


def verify_frozen_source_lock(scaffold: Path, hydrophone: int) -> int:
    """Verify every file pinned by the reconstruction scaffold's source lock."""

    lock = scaffold / "frozen_sha256.csv"
    checked = 0
    with lock.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle)
        if reader.fieldnames != ["sha256", "bytes", "relative_path"]:
            raise PackageError(f"H{hydrophone} frozen source lock columns differ")
        for row in reader:
            relative = row["relative_path"]
            candidate = (scaffold / "frozen" / relative).resolve(strict=True)
            if not candidate.is_relative_to((scaffold / "frozen").resolve(strict=True)):
                raise PackageError(
                    f"H{hydrophone} frozen source path escapes its root: {relative}"
                )
            if candidate.stat().st_size != int(row["bytes"]):
                raise PackageError(
                    f"H{hydrophone} frozen source size differs: {relative}"
                )
            verify_hash(
                candidate,
                row["sha256"],
                f"H{hydrophone} frozen source {relative}",
            )
            checked += 1
    if checked != 195:
        raise PackageError(
            f"H{hydrophone} frozen source lock has {checked} entries, expected 195"
        )
    return checked


def verify_release_receipt(root: Path) -> int:
    """Verify the finalizer's critical-file receipt, when present."""

    receipt_path = root / "PACKAGE_SHA256SUMS.txt"
    if not receipt_path.is_file():
        raise PackageError("PACKAGE_SHA256SUMS.txt is absent; package is not finalized")
    checked = 0
    for number, raw in enumerate(
        receipt_path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        try:
            digest, relative = line.split("  ", 1)
        except ValueError as error:
            raise PackageError(
                f"malformed PACKAGE_SHA256SUMS.txt line {number}"
            ) from error
        if len(digest) != 64 or any(ch not in "0123456789abcdef" for ch in digest):
            raise PackageError(f"invalid digest on receipt line {number}")
        candidate = (root / relative).resolve(strict=True)
        if not candidate.is_relative_to(root):
            raise PackageError(f"receipt path escapes package: {relative}")
        verify_hash(candidate, digest, f"receipt entry {relative}")
        checked += 1
    if checked == 0:
        raise PackageError("PACKAGE_SHA256SUMS.txt contains no entries")
    return checked


def verify_package(*, receipt: bool = True, runtime_probe: bool = True) -> dict:
    item = paths()
    root = item["root"]
    receipt_entries = verify_release_receipt(root) if receipt else 0
    verify_hash(
        item["harness"] / "candidate.jl", CANDIDATE_SHA256, "candidate source"
    )
    for hydrophone in (2, 3):
        verify_hash(
            item["harness"] / f"cases-h{hydrophone}.toml",
            CASE_REGISTRY_SHA256[hydrophone],
            f"H{hydrophone} case registry",
        )
        scaffold = item[f"scaffold{hydrophone}"]
        for relative, digest in SCAFFOLD_PINS[hydrophone].items():
            verify_hash(
                scaffold / relative,
                digest,
                f"H{hydrophone} scaffold {relative}",
            )
        verify_frozen_source_lock(scaffold, hydrophone)
        for capture, digest in OLD_DARIA_PINS[hydrophone].items():
            verify_hash(
                item["old"] / f"h{hydrophone}" / f"red{capture}.csv",
                digest,
                f"H{hydrophone} old-DARIA Red {capture}",
            )
    for name, digest in DATA_PINS.items():
        verify_hash(item["data"] / name, digest, f"received-data source {name}")
    for label in ("julia", "python"):
        if not item[label].is_file():
            raise PackageError(f"bundled {label} executable is absent: {item[label]}")
    if not item["depot"].is_dir():
        raise PackageError(f"bundled Julia depot is absent: {item['depot']}")

    if runtime_probe:
        project = item["scaffold2"] / "frozen" / "environment"
        completed = subprocess.run(
            [
                str(item["julia"]),
                "--startup-file=no",
                "--history-file=no",
                f"--project={project}",
                "-e",
                (
                    "using FFTW, MAT, SignalAnalysis, JadeJcade, JunaCore; "
                    "length(fft(ComplexF64.(1:8))) == 8 || error(\"FFT smoke failed\"); "
                    "print(\"DARIA_RUNTIME_OK Julia \", VERSION)"
                ),
            ],
            cwd=root,
            env=execution_environment(),
            check=False,
            capture_output=True,
            text=True,
            timeout=600,
        )
        version_text = (completed.stdout + completed.stderr).strip()
        if completed.returncode != 0 or "DARIA_RUNTIME_OK Julia 1.12.6" not in version_text:
            raise PackageError(
                f"bundled offline Julia dependency check failed ({completed.returncode}): "
                f"{version_text}"
            )
    return {
        "package_id": PACKAGE_ID,
        "status": "verified",
        "receipt_entries": receipt_entries,
        "candidate_sha256": CANDIDATE_SHA256,
        "julia_version": "1.12.6",
        "finished_utc": utc_now(),
    }


def windows_memory() -> tuple[int, int]:
    """Return installed and currently available physical memory in bytes."""

    if os.name != "nt":
        return 0, 0
    import ctypes

    class MemoryStatus(ctypes.Structure):
        _fields_ = [
            ("length", ctypes.c_ulong),
            ("memory_load", ctypes.c_ulong),
            ("total_phys", ctypes.c_ulonglong),
            ("avail_phys", ctypes.c_ulonglong),
            ("total_page_file", ctypes.c_ulonglong),
            ("avail_page_file", ctypes.c_ulonglong),
            ("total_virtual", ctypes.c_ulonglong),
            ("avail_virtual", ctypes.c_ulonglong),
            ("avail_extended_virtual", ctypes.c_ulonglong),
        ]

    status = MemoryStatus()
    status.length = ctypes.sizeof(status)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)):
        raise PackageError("Windows could not report physical-memory capacity")
    return int(status.total_phys), int(status.avail_phys)


def check_windows_resources(workers: int) -> dict[str, float | int]:
    """Fail early when four independent receiver processes cannot run safely."""

    if os.name != "nt":
        raise PackageError("RUN_H2_H3_4CORE.bat requires 64-bit Windows")
    if sys.maxsize <= 2**32:
        raise PackageError("the package requires 64-bit Windows and 64-bit Python")
    logical = os.cpu_count() or 0
    if logical < workers:
        raise PackageError(
            f"{workers} worker processes require at least {workers} logical processors; "
            f"Windows reports {logical}"
        )
    root = package_root()
    if len(str(root)) > 70:
        raise PackageError(
            "the extracted path is too long; move the folder to a short local path "
            r"such as C:\DARIA_H23"
        )
    gib = 1024**3
    total, available = windows_memory()
    if total < 12 * gib:
        raise PackageError(
            f"at least 12 GiB installed RAM is required; Windows reports {total / gib:.1f} GiB"
        )
    if available < 8 * gib:
        raise PackageError(
            f"at least 8 GiB RAM must be available before launch; only "
            f"{available / gib:.1f} GiB is available. Close other applications and retry."
        )
    free = shutil.disk_usage(root).free
    if free < 12 * gib:
        raise PackageError(
            f"at least 12 GiB free space is required after extraction; only "
            f"{free / gib:.1f} GiB is free"
        )
    return {
        "logical_processors": logical,
        "workers": workers,
        "installed_ram_gib": round(total / gib, 2),
        "available_ram_gib": round(available / gib, 2),
        "free_disk_gib": round(free / gib, 2),
    }


def execution_environment() -> dict[str, str]:
    item = paths()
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
    env["JULIA_DEPOT_PATH"] = str(item["depot"])
    env["JULIA_PKG_OFFLINE"] = "true"
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["DARIA_PORTABLE_RUN"] = "1"
    env["DARIA_DATA_ROOT"] = str(item["data"])
    env["DARIA_REFERENCE_ROOT"] = str(item["old"])
    env["PYTHONUTF8"] = "1"
    return env


def common_candidate_args(hydrophone: int, candidate: Path) -> list[str]:
    result = [
        "--candidate-source",
        str(candidate),
        "--source-sha256",
        CANDIDATE_SHA256,
        "--attempt-id",
        ATTEMPT_IDS[hydrophone],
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
    for assignment in CONFIG:
        result.extend(("--config", assignment))
    return result


def julia_command(scaffold: Path, script: Path) -> list[str]:
    item = paths()
    environment = scaffold / "frozen" / "environment"
    if not (environment / "Project.toml").is_file():
        raise PackageError(f"frozen Julia environment is absent: {environment}")
    return [
        str(item["julia"]),
        "--startup-file=no",
        "--history-file=no",
        f"--project={environment}",
        str(script),
    ]


def run_logged(
    command: Sequence[str],
    *,
    env: Mapping[str, str],
    log: Path,
    accepted: Iterable[int] = (0,),
) -> int:
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("a", encoding="utf-8", errors="backslashreplace") as handle:
        handle.write(f"\n[{utc_now()}] COMMAND: {subprocess.list2cmdline(command)}\n")
        handle.flush()
        completed = subprocess.run(
            list(command),
            cwd=package_root(),
            env=dict(env),
            stdout=handle,
            stderr=subprocess.STDOUT,
            check=False,
        )
        handle.write(f"[{utc_now()}] EXIT: {completed.returncode}\n")
    if completed.returncode not in set(accepted):
        raise PackageError(
            f"command failed with exit {completed.returncode}; see {log}"
        )
    return completed.returncode


def quarantine(path: Path, reason: str) -> Path:
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    destination = path.with_name(path.name + f".quarantine-{stamp}")
    counter = 1
    while destination.exists():
        destination = path.with_name(path.name + f".quarantine-{stamp}-{counter}")
        counter += 1
    path.rename(destination)
    note = destination / "QUARANTINE_REASON.txt" if destination.is_dir() else None
    if note is not None:
        note.write_text(reason + "\n", encoding="utf-8")
    return destination


def process_identity(pid: int) -> str | None:
    """Return a live-process identity that also detects PID reuse."""

    if pid <= 0:
        return None
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes

        process_query_limited_information = 0x1000
        still_active = 259
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        open_process = kernel32.OpenProcess
        open_process.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        open_process.restype = wintypes.HANDLE
        get_exit_code = kernel32.GetExitCodeProcess
        get_exit_code.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
        get_exit_code.restype = wintypes.BOOL
        get_process_times = kernel32.GetProcessTimes
        get_process_times.argtypes = [
            wintypes.HANDLE,
            ctypes.POINTER(wintypes.FILETIME),
            ctypes.POINTER(wintypes.FILETIME),
            ctypes.POINTER(wintypes.FILETIME),
            ctypes.POINTER(wintypes.FILETIME),
        ]
        get_process_times.restype = wintypes.BOOL
        close_handle = kernel32.CloseHandle
        close_handle.argtypes = [wintypes.HANDLE]
        close_handle.restype = wintypes.BOOL

        handle = open_process(process_query_limited_information, False, pid)
        if not handle:
            return None
        try:
            exit_code = wintypes.DWORD()
            if not get_exit_code(handle, ctypes.byref(exit_code)):
                return None
            if exit_code.value != still_active:
                return None
            creation = wintypes.FILETIME()
            exit_time = wintypes.FILETIME()
            kernel_time = wintypes.FILETIME()
            user_time = wintypes.FILETIME()
            if not get_process_times(
                handle,
                ctypes.byref(creation),
                ctypes.byref(exit_time),
                ctypes.byref(kernel_time),
                ctypes.byref(user_time),
            ):
                return None
            created = (creation.dwHighDateTime << 32) | creation.dwLowDateTime
            return f"windows:{pid}:{created}"
        finally:
            close_handle(handle)

    stat_path = Path("/proc") / str(pid) / "stat"
    try:
        raw = stat_path.read_text(encoding="ascii")
        closing = raw.rfind(")")
        if closing < 0:
            return None
        fields_after_name = raw[closing + 2 :].split()
        start_ticks = fields_after_name[19]
        return f"posix:{pid}:{start_ticks}"
    except (OSError, IndexError):
        try:
            os.kill(pid, 0)
        except (OSError, ValueError):
            return None
        return f"posix:{pid}:unknown"


@contextmanager
def package_run_lock(results_root: Path | None = None):
    """Exclude concurrent launches with an OS-owned one-byte file lock."""

    results = paths()["results"] if results_root is None else results_root
    results.mkdir(parents=True, exist_ok=True)
    lock_path = results / ".run.lock"
    owner_path = results / ".run-lock-owner.json"
    handle = lock_path.open("a+b")
    try:
        if handle.seek(0, os.SEEK_END) == 0:
            handle.write(b"\0")
            handle.flush()
        handle.seek(0)
        if os.name == "nt":
            import msvcrt

            msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl

            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except (OSError, BlockingIOError) as error:
        handle.close()
        active = ""
        try:
            owner = json.loads(owner_path.read_text(encoding="utf-8"))
            if isinstance(owner.get("pid"), int):
                active = f" (process {owner['pid']})"
        except (OSError, json.JSONDecodeError):
            pass
        raise PackageError(
            f"another {PACKAGE_ID} run is active{active}; use STATUS.bat "
            "instead of launching a second copy"
        ) from error

    nonce = hashlib.sha256(os.urandom(32)).hexdigest()
    owner = {
        "schema_version": 1,
        "package_id": PACKAGE_ID,
        "pid": os.getpid(),
        "process_identity": process_identity(os.getpid()),
        "started_utc": utc_now(),
        "nonce": nonce,
    }
    temporary = results / ".run-lock-owner.json.tmp"
    try:
        if owner_path.exists():
            moved = quarantine(owner_path, "stale package run-lock owner record")
            print(f"Preserved stale run-lock owner record: {moved.name}")
        temporary.write_text(
            json.dumps(owner, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        os.replace(temporary, owner_path)
    except BaseException:
        temporary.unlink(missing_ok=True)
        if os.name == "nt":
            import msvcrt

            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl

            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
        raise

    try:
        yield
    finally:
        try:
            current = json.loads(owner_path.read_text(encoding="utf-8"))
            if current.get("nonce") == nonce:
                owner_path.unlink()
        except (OSError, json.JSONDecodeError):
            # The OS lock remains authoritative even if owner metadata is damaged.
            pass
        if os.name == "nt":
            import msvcrt

            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl

            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def profile_complete(root: Path, profile: str, hydrophone: int) -> bool:
    try:
        completion = load_toml(root / "completion.toml")
        manifest = load_toml(root / "manifest.toml")
    except (OSError, tomllib.TOMLDecodeError):
        return False
    if completion.get("status") != "complete_passed":
        return False
    expected = {
        "profile": profile,
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "hydrophone": hydrophone,
        "candidate_source_sha256": CANDIDATE_SHA256,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
    }
    if any(completion.get(key) != value for key, value in expected.items()):
        return False
    hashes = completion.get("artifact_sha256")
    if not isinstance(hashes, dict) or not hashes:
        return False
    try:
        resolved = root.resolve(strict=True)
        for relative, digest in hashes.items():
            artifact = (root / str(relative)).resolve(strict=True)
            if not artifact.is_relative_to(resolved) or sha256_file(artifact) != digest:
                return False
    except OSError:
        return False
    return manifest.get("profile") == profile


def run_profile(hydrophone: int, profile: str, output: Path) -> None:
    item = paths()
    scaffold = item[f"scaffold{hydrophone}"]
    if output.exists():
        if profile_complete(output, profile, hydrophone):
            print(f"H{hydrophone} {profile}: existing authenticated result reused")
            return
        moved = quarantine(output, f"invalid or incomplete H{hydrophone} {profile}")
        print(f"H{hydrophone} {profile}: quarantined {moved.name}")
    command = julia_command(scaffold, item["harness"] / "run_profile.jl")
    command.extend(
        [
            "--campaign",
            str(scaffold),
            "--cases",
            str(item["harness"] / f"cases-h{hydrophone}.toml"),
            "--profile",
            profile,
            "--out",
            str(output),
        ]
    )
    command.extend(
        common_candidate_args(hydrophone, item["harness"] / "candidate.jl")
    )
    run_logged(
        command,
        env=execution_environment(),
        log=output.parent / f"{profile}.log",
    )


def campaign_manifest_valid(campaign: Path, hydrophone: int) -> bool:
    try:
        manifest = load_toml(campaign / "campaign.toml")
    except (OSError, tomllib.TOMLDecodeError):
        return False
    config = {
        key: float(value)
        for key, value in (assignment.split("=", 1) for assignment in CONFIG)
    }
    candidate = manifest.get("candidate", {})
    execution = manifest.get("execution", {})
    return (
        manifest.get("schema_version") == 1
        and manifest.get("status") == "prepared"
        and manifest.get("attempt_id") == ATTEMPT_IDS[hydrophone]
        and candidate.get("sha256") == CANDIDATE_SHA256
        and candidate.get("config") == config
        and candidate.get("outer_updates") == 50
        and candidate.get("bit_max_sweeps") == 50
        and candidate.get("bit_kkt_tolerance") == 1e-8
        and candidate.get("channel_kkt_tolerance") == 1e-10
        and manifest.get("population", {}).get("hydrophone") == hydrophone
        and manifest.get("population", {}).get("expected_cases") == EXPECTED_CASES
        and execution.get("initial_workers") == 4
        and execution.get("maximum_workers") == 4
        and execution.get("cases_per_chunk") == CASES_PER_CHUNK
        and execution.get("expected_chunks") == EXPECTED_CHUNKS
        and manifest.get("anchor", {}).get("anchor_gate_passed") is True
        and manifest.get("screen", {}).get("campaign_launch_authorized") is True
    )


def prepare_campaign(hydrophone: int, base: Path) -> Path:
    item = paths()
    campaign = base / "campaign"
    if campaign.exists():
        if campaign_manifest_valid(campaign, hydrophone):
            print(f"H{hydrophone}: existing prepared campaign reused")
            return campaign
        raise PackageError(
            f"H{hydrophone} campaign exists but its identity is invalid: {campaign}"
        )
    command = [
        str(item["python"]),
        "-B",
        str(item["harness"] / "prepare_campaign.py"),
        "--scaffold",
        str(item[f"scaffold{hydrophone}"]),
        "--hydrophone",
        str(hydrophone),
        "--cases",
        str(item["harness"] / f"cases-h{hydrophone}.toml"),
        "--anchor",
        str(base / "gates" / "anchor"),
        "--screen",
        str(base / "gates" / "screen5"),
        "--out",
        str(campaign),
    ]
    command.extend(
        common_candidate_args(hydrophone, item["harness"] / "candidate.jl")
    )
    run_logged(
        command,
        env=execution_environment(),
        log=base / "logs" / "prepare.log",
    )
    if not campaign_manifest_valid(campaign, hydrophone):
        raise PackageError(f"H{hydrophone} prepared campaign failed validation")
    return campaign


def chunk_spec(index: int) -> tuple[int, int, str]:
    start = index * CASES_PER_CHUNK + 1
    stop = start + CASES_PER_CHUNK - 1
    label = f"ordinal-{start:04d}-{stop:04d}"
    return start, stop, label


def ordinal_case_path(campaign: Path, hydrophone: int, ordinal: int) -> Path:
    remainder = ordinal - 1
    frame = remainder % 47 + 1
    remainder //= 47
    snr = SNRS[remainder % len(SNRS)]
    remainder //= len(SNRS)
    capture = remainder % 4 + 1
    pilot_index = remainder // 4
    if not 0 <= pilot_index < len(PILOTS):
        raise PackageError(f"invalid case ordinal {ordinal}")
    return (
        campaign
        / "cases"
        / PILOTS[pilot_index]
        / f"red{capture}"
        / f"h{hydrophone}"
        / f"s{snr:02d}"
        / f"f{frame:02d}"
    )


def case_completion_digest(campaign: Path, hydrophone: int) -> str | None:
    """Hash the ordered completion receipts that an aggregate represents."""

    digest = hashlib.sha256()
    for ordinal in range(1, EXPECTED_CASES + 1):
        completion = ordinal_case_path(
            campaign, hydrophone, ordinal
        ) / "completion.toml"
        if not completion.is_file():
            return None
        relative = completion.relative_to(campaign).as_posix()
        digest.update(relative.encode("utf-8"))
        digest.update(b"\0")
        digest.update(sha256_file(completion).encode("ascii"))
        digest.update(b"\n")
    return digest.hexdigest()


def atomic_case_valid(
    campaign: Path,
    hydrophone: int,
    ordinal: int,
    *,
    verify_hashes: bool,
) -> bool:
    root = ordinal_case_path(campaign, hydrophone, ordinal)
    try:
        completion = load_toml(root / "completion.toml")
        input_record = load_toml(root / "input.toml")
        result = load_toml(root / "result.toml")
    except (OSError, tomllib.TOMLDecodeError):
        return False
    case_id = completion.get("case_id")
    hashes = completion.get("artifact_sha256")
    if not (
        completion.get("schema_version") == 1
        and completion.get("atomic_complete") is True
        and completion.get("ordinal") == ordinal
        and isinstance(case_id, str)
        and case_id
        and isinstance(hashes, dict)
        and set(hashes) == CASE_ARTIFACTS
        and input_record.get("case_id") == case_id
        and input_record.get("reference_match") is True
        and result.get("schema_version") == 1
        and result.get("case_id") == case_id
        and result.get("ordinal") == ordinal
        and result.get("campaign_attempt_id") == ATTEMPT_IDS[hydrophone]
    ):
        return False
    for name, digest in hashes.items():
        artifact = root / name
        if not (
            isinstance(digest, str)
            and len(digest) == 64
            and artifact.is_file()
        ):
            return False
        if verify_hashes and sha256_file(artifact) != digest:
            return False
    return True


def chunk_complete(campaign: Path, hydrophone: int, index: int) -> bool:
    start, stop, label = chunk_spec(index)
    receipt = campaign / "chunks" / f"{label}.toml"
    if not receipt.is_file():
        return False
    try:
        record = load_toml(receipt)
    except (OSError, tomllib.TOMLDecodeError):
        return False
    expected = {
        "status": "finished",
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "chunk_label": label,
        "ordinal_start": start,
        "ordinal_stop": stop,
        "source_identity_verified_after_chunk": True,
        "scaffold_verified_after_chunk": True,
    }
    if any(record.get(key) != value for key, value in expected.items()):
        return False
    return all(
        atomic_case_valid(
            campaign,
            hydrophone,
            ordinal,
            verify_hashes=True,
        )
        for ordinal in range(start, stop + 1)
    )


def repair_incomplete_chunk(campaign: Path, hydrophone: int, index: int) -> None:
    """Quarantine invalid resumable state before reconstructing the chunk."""

    start, stop, label = chunk_spec(index)
    receipt = campaign / "chunks" / f"{label}.toml"
    if receipt.exists():
        moved = quarantine(receipt, "invalid or incomplete chunk receipt")
        print(f"H{hydrophone}: quarantined {moved.name}")
    for ordinal in range(start, stop + 1):
        root = ordinal_case_path(campaign, hydrophone, ordinal)
        if root.exists() and not atomic_case_valid(
            campaign,
            hydrophone,
            ordinal,
            verify_hashes=True,
        ):
            moved = quarantine(root, f"invalid atomic case at ordinal {ordinal}")
            print(f"H{hydrophone}: quarantined invalid case {moved}")


def run_chunk(
    hydrophone: int,
    campaign: Path,
    index: int,
    worker_index: int,
    print_lock: threading.Lock,
) -> None:
    if chunk_complete(campaign, hydrophone, index):
        with print_lock:
            print(f"H{hydrophone} chunk {index + 1:02d}/48 already complete")
        return
    repair_incomplete_chunk(campaign, hydrophone, index)
    item = paths()
    scaffold = item[f"scaffold{hydrophone}"]
    snapshot = campaign / "source-snapshot"
    candidate = snapshot / "candidate.jl"
    start, stop, label = chunk_spec(index)
    command = julia_command(scaffold, snapshot / "run_campaign_worker.jl")
    command.extend(
        [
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
            "--worker-index",
            str(worker_index),
            "--rss-limit-mib",
            "4600",
        ]
    )
    command.extend(common_candidate_args(hydrophone, candidate))
    log = campaign / "logs" / f"{label}.log"
    restarts = 0
    while True:
        code = run_logged(
            command,
            env=execution_environment(),
            log=log,
            accepted=(0, 75),
        )
        if code == 0:
            break
        restarts += 1
        if restarts > CASES_PER_CHUNK:
            raise PackageError(f"excessive bounded restarts for {label}")
        with print_lock:
            print(f"H{hydrophone} {label}: bounded memory restart {restarts}")
    if not chunk_complete(campaign, hydrophone, index):
        raise PackageError(f"worker returned success without a valid receipt: {label}")
    with print_lock:
        print(
            f"H{hydrophone} chunk {index + 1:02d}/48 complete "
            f"(worker lane {worker_index})"
        )


def run_chunks(hydrophone: int, campaign: Path, workers: int) -> None:
    if not 1 <= workers <= 4:
        raise PackageError("workers must be between 1 and 4")
    pending = [
        index
        for index in range(EXPECTED_CHUNKS)
        if not chunk_complete(campaign, hydrophone, index)
    ]
    if not pending:
        print(f"H{hydrophone}: all 48 chunks already complete")
        return
    print(
        f"H{hydrophone}: running {len(pending)} remaining chunks with "
        f"{workers} single-threaded workers"
    )
    lanes = [pending[lane::workers] for lane in range(workers)]
    print_lock = threading.Lock()
    stop_requested = threading.Event()

    def run_lane(lane_index: int, indices: Sequence[int]) -> None:
        for index in indices:
            if stop_requested.is_set():
                return
            try:
                run_chunk(hydrophone, campaign, index, lane_index + 1, print_lock)
            except BaseException:
                stop_requested.set()
                raise

    with ThreadPoolExecutor(max_workers=workers) as executor:
        futures = [
            executor.submit(run_lane, lane, indices)
            for lane, indices in enumerate(lanes)
            if indices
        ]
        for future in as_completed(futures):
            future.result()


def aggregate_complete(
    root: Path, campaign: Path, hydrophone: int
) -> tuple[bool, int]:
    try:
        completion = json.loads((root / "completion.json").read_text(encoding="utf-8"))
        summary = json.loads((root / "summary.json").read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return False, 3
    hashes = completion.get("artifact_sha256")
    if (
        completion.get("schema_version") != 1
        or not isinstance(hashes, dict)
        or set(hashes) != AGGREGATE_ARTIFACTS
    ):
        return False, 3
    try:
        for relative in AGGREGATE_ARTIFACTS:
            digest = hashes.get(relative)
            artifact = root / relative
            if (
                not isinstance(digest, str)
                or len(digest) != 64
                or not artifact.is_file()
                or sha256_file(artifact) != digest
            ):
                return False, 3
        if summary.get("campaign_manifest_sha256") != sha256_file(
            campaign / "campaign.toml"
        ):
            return False, 3
    except OSError:
        return False, 3
    if (
        summary.get("schema_version") != 1
        or summary.get("hydrophone") != hydrophone
        or summary.get("expected_cases") != EXPECTED_CASES
        or summary.get("atomic_cases") != EXPECTED_CASES
        or summary.get("scored_payloads") != EXPECTED_CASES
        or summary.get("missing_cases") != 0
        or summary.get("invalid_cases") != 0
        or summary.get("identity_failures") != 0
        or summary.get("ineligible_cases") != 0
    ):
        return False, 3
    if summary.get("attempt_id") != ATTEMPT_IDS[hydrophone]:
        return False, 3
    candidate = summary.get("verified_provenance", {}).get("candidate", {})
    if candidate.get("sha256") != CANDIDATE_SHA256:
        return False, 3
    current_case_digest = case_completion_digest(campaign, hydrophone)
    if (
        current_case_digest is None
        or summary.get("case_completion_digest_sha256") != current_case_digest
    ):
        return False, 3
    gates = summary.get("gates")
    if not isinstance(gates, dict) or gates.get("integrity_complete") is not True:
        return False, 3
    status = completion.get("status")
    full_gate = gates.get("full_performance_gate_passed")
    if status == "complete_passed" and full_gate is True:
        return True, 0
    if status == "complete_failed" and full_gate is False:
        return True, 2
    return False, 3


def aggregate(hydrophone: int, campaign: Path, base: Path) -> int:
    final = campaign / "aggregation" / "final"
    if final.exists():
        valid, code = aggregate_complete(final, campaign, hydrophone)
        if valid:
            print(
                f"H{hydrophone}: existing authenticated aggregate reused "
                f"({'pass' if code == 0 else 'scientific miss'})"
            )
            return code
        moved = quarantine(final, f"invalid H{hydrophone} aggregate")
        print(f"H{hydrophone}: quarantined invalid aggregate {moved.name}")
    snapshot = campaign / "source-snapshot"
    item = paths()
    command = [
        str(item["python"]),
        "-B",
        str(snapshot / "campaign_aggregate.py"),
        "--campaign",
        str(campaign),
        "--out",
        str(final),
    ]
    code = run_logged(
        command,
        env=execution_environment(),
        log=base / "logs" / "aggregate.log",
        accepted=(0, 2, 3),
    )
    valid, recorded_code = aggregate_complete(final, campaign, hydrophone)
    if not valid or code != recorded_code:
        raise PackageError(
            f"H{hydrophone} aggregation did not produce a valid terminal report"
        )
    return code


def run_hydrophone(hydrophone: int, workers: int) -> int:
    item = paths()
    base = item["results"] / f"h{hydrophone}"
    (base / "logs").mkdir(parents=True, exist_ok=True)
    campaign = base / "campaign"
    if not campaign.exists():
        gates = base / "gates"
        run_profile(hydrophone, "anchor", gates / "anchor")
        run_profile(hydrophone, "screen5", gates / "screen5")
        campaign = prepare_campaign(hydrophone, base)
    elif not campaign_manifest_valid(campaign, hydrophone):
        raise PackageError(f"H{hydrophone} campaign identity is invalid")
    run_chunks(hydrophone, campaign, workers)
    return aggregate(hydrophone, campaign, base)


def case_completion_count(campaign: Path, hydrophone: int) -> int:
    cases = campaign / "cases"
    if not cases.is_dir():
        return 0
    return sum(
        atomic_case_valid(
            campaign,
            hydrophone,
            ordinal,
            verify_hashes=False,
        )
        for ordinal in range(1, EXPECTED_CASES + 1)
    )


def status() -> dict:
    item = paths()
    report: dict[str, object] = {
        "package_id": PACKAGE_ID,
        "generated_utc": utc_now(),
        "hydrophones": {},
    }
    for hydrophone in (2, 3):
        base = item["results"] / f"h{hydrophone}"
        campaign = base / "campaign"
        chunk_count = 0
        if campaign.is_dir():
            for index in range(EXPECTED_CHUNKS):
                try:
                    chunk_count += int(chunk_complete(campaign, hydrophone, index))
                except PackageError:
                    pass
        aggregate_root = campaign / "aggregation" / "final"
        aggregate_status = "not_ready"
        if aggregate_root.is_dir():
            valid, code = aggregate_complete(aggregate_root, campaign, hydrophone)
            aggregate_status = (
                "complete_passed"
                if valid and code == 0
                else "complete_scientific_miss"
                if valid and code == 2
                else "invalid"
            )
        report["hydrophones"][f"h{hydrophone}"] = {
            "attempt_id": ATTEMPT_IDS[hydrophone],
            "anchor": profile_complete(
                base / "gates" / "anchor", "anchor", hydrophone
            ),
            "screen5": profile_complete(
                base / "gates" / "screen5", "screen5", hydrophone
            ),
            "campaign_prepared": (
                campaign.is_dir() and campaign_manifest_valid(campaign, hydrophone)
            ),
            "completed_chunks": chunk_count,
            "expected_chunks": EXPECTED_CHUNKS,
            "structurally_valid_atomic_case_receipts": case_completion_count(
                campaign, hydrophone
            ),
            "expected_cases": EXPECTED_CASES,
            "aggregation": aggregate_status,
        }
    return report


def write_terminal_receipt(
    codes: Mapping[int, int], *, failure: str | None = None
) -> None:
    destination = paths()["results"] / "WINDOWS_RUN_SUMMARY.json"
    destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        record = status()
    except (PackageError, OSError, tomllib.TOMLDecodeError) as error:
        record = {
            "package_id": PACKAGE_ID,
            "generated_utc": utc_now(),
            "hydrophones": {},
            "status_collection_error": str(error),
        }
    record["exit_codes"] = {f"h{key}": value for key, value in codes.items()}
    record["meaning"] = {
        "0": "integrity complete and within the provisional old-DARIA error gate",
        "2": "integrity complete but outside that provisional error gate",
        "3": "integrity or execution failure",
    }
    if failure is not None:
        record["failure"] = failure
    temporary = destination.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(temporary, destination)


def command_run(workers: int) -> int:
    codes: dict[int, int] = {}
    if workers != 4:
        raise PackageError(
            "this frozen Windows protocol requires exactly four workers"
        )
    resources = check_windows_resources(workers)
    print(
        "Resource check: "
        f"{resources['logical_processors']} logical processors, "
        f"{resources['available_ram_gib']} GiB available RAM, "
        f"{resources['free_disk_gib']} GiB free disk."
    )
    with package_run_lock():
        try:
            print(f"Verifying {PACKAGE_ID} ...")
            verification = verify_package()
            print(
                f"Verified candidate {verification['candidate_sha256']} and "
                f"{verification['receipt_entries']} packaged files."
            )
            for hydrophone in (2, 3):
                print(f"\n=== H{hydrophone}: {ATTEMPT_IDS[hydrophone]} ===")
                codes[hydrophone] = run_hydrophone(hydrophone, workers)
                if codes[hydrophone] == 3:
                    break
        except (PackageError, OSError, subprocess.SubprocessError) as error:
            try:
                write_terminal_receipt(codes, failure=str(error))
            except OSError:
                pass
            raise
        write_terminal_receipt(codes)
    if any(code == 3 for code in codes.values()):
        return 3
    return 2 if any(code == 2 for code in codes.values()) else 0


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    run_parser = subparsers.add_parser("run", help="verify, resume, and run H2 then H3")
    run_parser.add_argument("--workers", type=int, default=DEFAULT_WORKERS)
    subparsers.add_parser(
        "status", help="print current structurally checked progress"
    )
    verify_parser = subparsers.add_parser("verify", help="verify package inputs")
    verify_parser.add_argument(
        "--skip-runtime-probe",
        action="store_true",
        help=argparse.SUPPRESS,
    )
    verify_parser.add_argument(
        "--skip-release-receipt",
        action="store_true",
        help=argparse.SUPPRESS,
    )
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            return command_run(args.workers)
        if args.command == "status":
            print(json.dumps(status(), indent=2, sort_keys=True))
            return 0
        if args.command == "verify":
            result = verify_package(
                receipt=not args.skip_release_receipt,
                runtime_probe=not args.skip_runtime_probe,
            )
            print(json.dumps(result, indent=2, sort_keys=True))
            return 0
        raise AssertionError(args.command)
    except (PackageError, OSError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        return 3


if __name__ == "__main__":
    raise SystemExit(main())
