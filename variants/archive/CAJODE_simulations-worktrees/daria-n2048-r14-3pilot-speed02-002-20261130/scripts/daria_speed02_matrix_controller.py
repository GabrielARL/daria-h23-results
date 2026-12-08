#!/usr/bin/python3.11
"""Fail-closed controller for the frozen 36-curve DARIA SPEED-02 matrix.

``--status`` is read-only. ``--run`` is the only mode that dispatches Julia.
The campaign is intentionally provenance-clean: all 36 curves are produced
under the frozen DARIA-SPEED-02 implementation with the retained SPEED-S3
specified-SNR budget. Historical SPEED-S3 curves are external comparisons,
not imports.
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tomllib
from typing import Callable, Iterable


ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "scripts" / "run_daria_speed02_matrix.jl"
LAUNCHER = ROOT / "scripts" / "launch_daria_speed02_matrix.sh"
PLAN_BUILDER = ROOT / "scripts" / "build_daria_speed02_matrix_plan.py"
POLICY_ADAPTER = ROOT / "scripts" / "daria_speed02_policy.jl"
EXPERIMENT_CARD = (
    ROOT / "experiments" / "DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-002.md"
)
DEFAULT_RUN_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "daria-n2048-r14-3pilot-speed02-002"
)
DEFAULT_PLAN_DIR = DEFAULT_RUN_ROOT / "plan"
DEFAULT_DATA_ROOT = Path(
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/"
    "2026-08-01-red-lite-search/data"
)
DEFAULT_JULIA = Path(
    "/home/gabiel/.julia/juliaup/"
    "julia-1.12.6+0.x64.linux.gnu/bin/julia"
)
ROUTE3_LOCK = Path("/tmp/jadejcade-r3-exclusive.lock")
SERVICE = "daria-n2048-r14-3pilot-speed02-002.service"
CAMPAIGN = "DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-002"
IMPLEMENTATION = "daria_speed_02_s3_policy"
IMPLEMENTATION_ATTEMPT = "DARIA-SPEED-02"
SCHEDULE_ATTEMPT = "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"
SOURCE_COMMIT = "4e259ef976861e923352660d055139db12f08963"
VENDOR_COMMIT = "486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af"
VENDOR_FACADE_SHA256 = (
    "93cc1ce046a32c02ff8fd5a2c671fe21714fed4bd5837b038447ea773a24eb26"
)
PARENT_CAMPAIGN = "R3-CAJODE-PAPER-FILL-005"
PARENT_PLAN_SHA256 = (
    "b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d"
)
BASELINE_SOURCE_COMMIT = "697142caa85be20ce890c818cc87f0096285ba07"
BASELINE_CATALOG_SHA256 = (
    "81a68ae609c81f3992e7d4d2969de34c04f152f1da3cb4ce1ed8c070a78de984"
)
ENVIRONMENT_PROJECT_SHA256 = (
    "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
)
ENVIRONMENT_MANIFEST_SHA256 = (
    "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
)
SOURCE_ARCHIVE_STAGE = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-parity-admm-temporal-speed-s1-002/timing-48"
)
SOURCE_ARCHIVE_SHA256 = (
    "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
)
SOURCE_ARCHIVE_FILE_COUNT = 167
SOURCE_ARCHIVE_MANIFEST_SHA256 = (
    "78c1dd3c5977145d9ad112157bcf2237b677cdd2e2544735888b64532c2503a0"
)
RECONSTRUCTION_RELATIVE = Path(
    "source/EVAL-001/experiments/current_routemap/"
    "run_joint_cbz_temporal_receiver_eval_001.jl"
)
RECONSTRUCTION_SHA256 = (
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
)
SONIQUE_LOCK_RELATIVE = Path(
    "source/EVAL-001/experiments/current_routemap/"
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256"
)
SONIQUE_LOCK_SHA256 = (
    "53b583c4cf4517fc893384ebabe0672692f93a0494322cc67d57e34cfc0c2bc6"
)
JADEJCADE_RUNTIME = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
)
JADEJCADE_RUNTIME_COMMIT = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
JADEJCADE_RUNTIME_FILES = 24
JADEJCADE_RUNTIME_SET_SHA256 = (
    "a6923d7344b09adbaddc0c2cabc110ff1fbc955c78d7dd32f069b80414e2445e"
)
SONIQUE_RUNTIME = Path(
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/"
    "jcade-paper-590347-20261004"
)
SONIQUE_RUNTIME_COMMIT = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
SONIQUE_RUNTIME_FILES = 22
SONIQUE_RUNTIME_SET_SHA256 = (
    "5eeb1db87031b2ab1ce4a1fb0f6db561e6aa078a23e989edf53b377dc8000455"
)
DEPENDENCY_LOCK_ENTRIES = 371
EXPECTED_JOBS = 36
EXPECTED_CASES = 27_072
CASES_PER_JOB = 752
LOW_SNR_THRESHOLD_DB = 2.0
LOW_SNR_MAXIMUM_UPDATES = 10
NORMAL_MAXIMUM_UPDATES = 50
MAXIMUM_UPDATES_CEILING = 50
PLAN_NAME = "manifest.toml"
SHA_RE = re.compile(r"[0-9a-f]{64}\Z")
COMMIT_RE = re.compile(r"[0-9a-f]{40}\Z")
CURVE_RE = re.compile(r"n2048-p(?:025|05|15)-red[1-4]-h[1-3]\Z")

CONFIG_SHA256 = {
    "n2048-p025": "995474f5badf50819151ee7fde13c561ffb31871c350db34b94e5083ef198335",
    "n2048-p05": "137b4f523242f85a97010ac27f3bc2821bbc7111c38df5111f28fa8ca26201a4",
    "n2048-p15": "78e2cf4523bace2636c25029000f2f9e92da489914836b2032a1c3c8701f9c38",
}
PAYLOAD_BITS = {
    "n2048-p025": 2744,
    "n2048-p05": 2432,
    "n2048-p15": 1208,
}
CAPTURE_SHA256 = {
    1: "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2: "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3: "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4: "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
}
SOURCE_FILE_FIELDS = {
    "coordinate": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_coordinate_admm.jl",
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    ),
    "robust": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_robust_admm.jl",
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    ),
    "temporal": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_admm.jl",
        "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    ),
    "receiver": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_receiver.jl",
        "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    ),
    "speed_s1": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_speed_s1.jl",
        "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    ),
    "speed_s2": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_speed_s2.jl",
        "f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd",
    ),
    "speed_s5": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_speed_s5.jl",
        "7d95c8ad429bd14284eb2500a6c6ab16feed0f1f4e3df4aa971403729328f773",
    ),
    "speed_s6": (
        ROOT / "frozen/daria_speed_02/current_routemap/"
               "joint_cbz_temporal_speed_s6.jl",
        "75343b944a9bad45200767919cac348b4ab2cbca39a36a89534fe64dc8ef02d7",
    ),
    "parity_polytope": (
        ROOT / "frozen/daria_speed_02/jade_red12/joint_parity_admm.jl",
        "6abad6f921e08ba5fbd8507f19d7004bbfc316ab3cff336718bf31505869573b",
    ),
}
THREAD_ENV = {
    name: "1"
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "FFTW_NUM_THREADS",
    )
}


class IntegrityError(RuntimeError):
    """Plan, source, receipt, filesystem, or worker integrity failure."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise IntegrityError(message)


def utc() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat().replace("+00:00", "Z")


def ordinary_file(path: Path) -> None:
    require(path.is_file() and not path.is_symlink(), f"not an ordinary file: {path}")


def ordinary_dir(path: Path) -> None:
    require(path.is_dir() and not path.is_symlink(), f"not an ordinary directory: {path}")


def sha_file(path: Path) -> str:
    ordinary_file(path)
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_toml(path: Path) -> dict:
    ordinary_file(path)
    with path.open("rb") as stream:
        value = tomllib.load(stream)
    require(isinstance(value, dict), f"TOML root is not a table: {path}")
    return value


def read_json(path: Path) -> dict:
    ordinary_file(path)
    with path.open("r", encoding="utf-8") as stream:
        value = json.load(stream)
    require(isinstance(value, dict), f"JSON root is not an object: {path}")
    return value


def fsync_dir(path: Path) -> None:
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def durable_mkdir(path: Path) -> None:
    if path.exists() or path.is_symlink():
        ordinary_dir(path)
        return
    path.mkdir(mode=0o700, parents=False)
    fsync_dir(path.parent)


def atomic_json(path: Path, value: dict, *, replace: bool) -> None:
    require(not path.is_symlink(), f"refusing symlink JSON target: {path}")
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(value, stream, sort_keys=True, indent=2, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        if not replace:
            require(not path.exists(), f"refusing to replace terminal record: {path}")
        os.replace(temporary, path)
        fsync_dir(path.parent)
    finally:
        if temporary.exists():
            temporary.unlink()


def git_text(repository: Path, *args: str) -> str:
    result = subprocess.run(
        ["git", "-C", str(repository), *args], capture_output=True,
        text=True, timeout=30, check=False,
    )
    require(result.returncode == 0,
            f"git {' '.join(args)} failed in {repository}: {result.stderr.strip()}")
    return result.stdout.strip()


def source_status_sha256() -> str:
    result = subprocess.run(
        ["git", "-C", str(ROOT), "status", "--porcelain=v1", "-z",
         "--untracked-files=all"], capture_output=True, timeout=30, check=False,
    )
    require(result.returncode == 0, "cannot inspect source checkout status")
    return hashlib.sha256(result.stdout).hexdigest()


def require_tracked_base(repository: Path) -> None:
    for args, label in (
        (("diff", "--quiet", "--no-ext-diff", "--"), "working-tree"),
        (("diff", "--cached", "--quiet", "--no-ext-diff", "--"), "index"),
    ):
        result = subprocess.run(
            ["git", "-C", str(repository), *args],
            capture_output=True, timeout=30, check=False,
        )
        require(result.returncode == 0,
                f"tracked source differs from base in the {label}")


def regular_files(root: Path) -> list[Path]:
    ordinary_dir(root)
    files: list[Path] = []
    for directory, directories, names in os.walk(root, followlinks=False):
        parent = Path(directory)
        for name in directories:
            require(not (parent / name).is_symlink(),
                    "runtime provenance contains a directory symlink")
        for name in names:
            path = parent / name
            ordinary_file(path)
            files.append(path)
    return sorted(files)


def canonical_set_sha256(records: list[tuple[str, Path, str]]) -> str:
    payload = "".join(
        f"{identity}\t{digest}\n"
        for identity, _path, digest in sorted(records)
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def runtime_dependency_groups() -> dict[str, list[tuple[str, Path, str]]]:
    project = ROOT / "Project.toml"
    environment_manifest = ROOT / "Manifest.toml"
    require(sha_file(project) == ENVIRONMENT_PROJECT_SHA256,
            "execution Project.toml changed")
    require(sha_file(environment_manifest) == ENVIRONMENT_MANIFEST_SHA256,
            "execution Manifest.toml changed")
    stage = SOURCE_ARCHIVE_STAGE.resolve()
    stage_manifest_path = stage / "manifest.toml"
    require(sha_file(stage_manifest_path) == SOURCE_ARCHIVE_MANIFEST_SHA256,
            "source-archive manifest changed")
    stage_manifest = read_toml(stage_manifest_path)
    require(stage_manifest.get("source_archive_sha256")
            == SOURCE_ARCHIVE_SHA256
            and stage_manifest.get("source_archive_file_count")
            == SOURCE_ARCHIVE_FILE_COUNT,
            "source-archive manifest identity changed")
    archive_records = [
        (path.relative_to(stage).as_posix(), path, sha_file(path))
        for path in (
            regular_files(stage / "source")
            + regular_files(stage / "runtime" / "JadeJcade")
        )
    ]
    archive_payload = "".join(
        f"{digest}  {identity}\n"
        for identity, _path, digest in sorted(archive_records)
    )
    require(len(archive_records) == SOURCE_ARCHIVE_FILE_COUNT
            and hashlib.sha256(archive_payload.encode("utf-8")).hexdigest()
            == SOURCE_ARCHIVE_SHA256,
            "frozen 167-file source archive changed")
    reconstruction = stage / RECONSTRUCTION_RELATIVE
    require(sha_file(reconstruction) == RECONSTRUCTION_SHA256,
            "frozen receiver reconstruction changed")

    active_manifest = read_toml(environment_manifest)
    jade_entries = active_manifest.get("deps", {}).get("JadeJcade", [])
    require(isinstance(jade_entries, list) and len(jade_entries) == 1
            and Path(jade_entries[0].get("path", "")).resolve()
            == JADEJCADE_RUNTIME.resolve(),
            "execution environment names another JadeJcade runtime")
    jade_root = JADEJCADE_RUNTIME.resolve()
    require(git_text(jade_root, "rev-parse", "HEAD")
            == JADEJCADE_RUNTIME_COMMIT,
            "JadeJcade runtime commit changed")
    require_tracked_base(jade_root)
    archived_runtime = stage / "runtime" / "JadeJcade"
    jade_records: list[tuple[str, Path, str]] = []
    for archived in regular_files(archived_runtime):
        relative = archived.relative_to(archived_runtime).as_posix()
        digest = sha_file(archived)
        active = jade_root / relative
        require(sha_file(active) == digest,
                f"JadeJcade runtime source changed: {relative}")
        jade_records.append((relative, active, digest))
    require(len(jade_records) == JADEJCADE_RUNTIME_FILES
            and canonical_set_sha256(jade_records)
            == JADEJCADE_RUNTIME_SET_SHA256,
            "JadeJcade runtime source set changed")

    sonique_root = SONIQUE_RUNTIME.resolve()
    require(git_text(sonique_root, "rev-parse", "HEAD")
            == SONIQUE_RUNTIME_COMMIT,
            "Sonique runtime commit changed")
    require_tracked_base(sonique_root)
    sonique_lock = stage / SONIQUE_LOCK_RELATIVE
    require(sha_file(sonique_lock) == SONIQUE_LOCK_SHA256,
            "Sonique runtime lock changed")
    sonique_records: list[tuple[str, Path, str]] = []
    for line in sonique_lock.read_text(encoding="utf-8").splitlines():
        pieces = line.split("  ", 1)
        require(len(pieces) == 2, "malformed Sonique runtime lock")
        digest, raw_path = pieces
        path = Path(raw_path)
        try:
            relative = path.relative_to(sonique_root).as_posix()
        except ValueError:
            continue
        require(sha_file(path) == digest,
                f"Sonique runtime source changed: {relative}")
        sonique_records.append((relative, path, digest))
    require(len(sonique_records) == SONIQUE_RUNTIME_FILES
            and len({identity for identity, _path, _digest
                     in sonique_records}) == SONIQUE_RUNTIME_FILES
            and canonical_set_sha256(sonique_records)
            == SONIQUE_RUNTIME_SET_SHA256,
            "Sonique runtime source set changed")
    return {
        "source_archive": archive_records,
        "source_archive_manifest": [(
            "timing-48/manifest.toml", stage_manifest_path,
            SOURCE_ARCHIVE_MANIFEST_SHA256,
        )],
        "environment": [
            ("Project.toml", project, ENVIRONMENT_PROJECT_SHA256),
            ("Manifest.toml", environment_manifest,
             ENVIRONMENT_MANIFEST_SHA256),
        ],
        "jadejcade_runtime_source": jade_records,
        "sonique_runtime_source": sonique_records,
    }


def registered_rows() -> list[dict]:
    rows: list[dict] = []
    for capture in range(1, 5):
        for hydrophone in range(1, 4):
            for suffix in ("p025", "p05", "p15"):
                configuration = f"n2048-{suffix}"
                rows.append({
                    "attempt_id": CAMPAIGN,
                    "rate": "1/4",
                    "configuration": configuration,
                    "capture": capture,
                    "hydrophone": hydrophone,
                    "curve_id": f"{configuration}-red{capture}-h{hydrophone}",
                    "cases": CASES_PER_JOB,
                    "baseline_signal_policy": (
                        "historical_audit" if hydrophone == 2
                        else "exact_linux_received"
                    ),
                })
    require(len(rows) == EXPECTED_JOBS, "internal registered matrix changed")
    return rows


def maximum_updates(snr_db: float) -> int:
    return LOW_SNR_MAXIMUM_UPDATES if snr_db <= LOW_SNR_THRESHOLD_DB \
        else NORMAL_MAXIMUM_UPDATES


def _expected_source_keys() -> set[str]:
    keys = {
        "harness_repository", "harness_commit", "source_status_sha256",
        "plan_builder_path", "plan_builder_sha256",
        "policy_adapter_path", "policy_adapter_sha256",
        "runner_path", "runner_sha256",
        "controller_path", "controller_sha256",
        "launcher_path", "launcher_sha256",
        "experiment_card_path", "experiment_card_sha256",
        "vendor_repository", "vendor_commit", "vendor_facade_path",
        "vendor_facade_sha256", "record_sha256",
        "environment_project_path", "environment_project_sha256",
        "environment_manifest_path", "environment_manifest_sha256",
        "source_archive_stage", "source_archive_sha256",
        "source_archive_file_count", "source_archive_manifest_path",
        "source_archive_manifest_sha256", "reconstruction_runner_path",
        "reconstruction_runner_sha256", "jadejcade_runtime_repository",
        "jadejcade_runtime_commit", "jadejcade_runtime_tracked_clean",
        "jadejcade_runtime_file_count", "jadejcade_runtime_set_sha256",
        "sonique_runtime_repository", "sonique_runtime_commit",
        "sonique_runtime_tracked_clean", "sonique_runtime_file_count",
        "sonique_runtime_set_sha256", "sonique_runtime_lock_path",
        "sonique_runtime_lock_sha256",
    }
    for label in SOURCE_FILE_FIELDS:
        keys.update((f"{label}_path", f"{label}_sha256"))
    return keys


def _authenticate_source_file(source: dict, *, label: str, path: Path,
                              expected_sha256: str | None = None) -> None:
    require(source[f"{label}_path"] == str(path.resolve()),
            f"source path changed: {label}")
    observed = sha_file(path)
    if expected_sha256 is not None:
        require(observed == expected_sha256,
                f"frozen source changed: {label}")
    require(source[f"{label}_sha256"] == observed,
            f"planned source digest changed: {label}")


def authenticate_source_checkout(source: dict) -> None:
    require(isinstance(source, dict) and set(source) == _expected_source_keys(),
            "source identity schema changed")
    require(source["harness_repository"] == str(ROOT.resolve()),
            "harness repository path changed")
    require(source["harness_commit"] == SOURCE_COMMIT
            and COMMIT_RE.fullmatch(source["harness_commit"]) is not None,
            "source commit identity changed")
    require(git_text(ROOT, "rev-parse", "HEAD") == SOURCE_COMMIT,
            "source checkout commit changed")
    require_tracked_base(ROOT)
    status_digest = source_status_sha256()
    require(source["source_status_sha256"] == status_digest
            and SHA_RE.fullmatch(status_digest) is not None,
            "source checkout dirty-state digest changed")
    _authenticate_source_file(
        source, label="plan_builder", path=PLAN_BUILDER)
    _authenticate_source_file(
        source, label="policy_adapter", path=POLICY_ADAPTER)
    _authenticate_source_file(source, label="runner", path=RUNNER)
    _authenticate_source_file(
        source, label="controller", path=Path(__file__).resolve())
    _authenticate_source_file(source, label="launcher", path=LAUNCHER)
    _authenticate_source_file(
        source, label="experiment_card", path=EXPERIMENT_CARD)
    for label, (path, expected) in SOURCE_FILE_FIELDS.items():
        _authenticate_source_file(
            source, label=label, path=path, expected_sha256=expected)
    vendor = ROOT / "vendor" / "CAJODE"
    facade = vendor / "src" / "CAJODE.jl"
    require(source["vendor_repository"] == str(vendor.resolve()),
            "vendor CAJODE repository path changed")
    require(source["vendor_commit"] == VENDOR_COMMIT
            and git_text(vendor, "rev-parse", "HEAD") == VENDOR_COMMIT,
            "vendor CAJODE commit changed")
    require(not git_text(vendor, "status", "--porcelain", "--untracked-files=all"),
            "vendor CAJODE checkout is dirty")
    _authenticate_source_file(
        source, label="vendor_facade", path=facade,
        expected_sha256=VENDOR_FACADE_SHA256)
    runtime_dependency_groups()
    runtime_expected = {
        "environment_project_path": str((ROOT / "Project.toml").resolve()),
        "environment_project_sha256": ENVIRONMENT_PROJECT_SHA256,
        "environment_manifest_path": str((ROOT / "Manifest.toml").resolve()),
        "environment_manifest_sha256": ENVIRONMENT_MANIFEST_SHA256,
        "source_archive_stage": str(SOURCE_ARCHIVE_STAGE.resolve()),
        "source_archive_sha256": SOURCE_ARCHIVE_SHA256,
        "source_archive_file_count": SOURCE_ARCHIVE_FILE_COUNT,
        "source_archive_manifest_path": str(
            (SOURCE_ARCHIVE_STAGE / "manifest.toml").resolve()
        ),
        "source_archive_manifest_sha256": SOURCE_ARCHIVE_MANIFEST_SHA256,
        "reconstruction_runner_path": str(
            (SOURCE_ARCHIVE_STAGE / RECONSTRUCTION_RELATIVE).resolve()
        ),
        "reconstruction_runner_sha256": RECONSTRUCTION_SHA256,
        "jadejcade_runtime_repository": str(JADEJCADE_RUNTIME.resolve()),
        "jadejcade_runtime_commit": JADEJCADE_RUNTIME_COMMIT,
        "jadejcade_runtime_tracked_clean": True,
        "jadejcade_runtime_file_count": JADEJCADE_RUNTIME_FILES,
        "jadejcade_runtime_set_sha256": JADEJCADE_RUNTIME_SET_SHA256,
        "sonique_runtime_repository": str(SONIQUE_RUNTIME.resolve()),
        "sonique_runtime_commit": SONIQUE_RUNTIME_COMMIT,
        "sonique_runtime_tracked_clean": True,
        "sonique_runtime_file_count": SONIQUE_RUNTIME_FILES,
        "sonique_runtime_set_sha256": SONIQUE_RUNTIME_SET_SHA256,
        "sonique_runtime_lock_path": str(
            (SOURCE_ARCHIVE_STAGE / SONIQUE_LOCK_RELATIVE).resolve()
        ),
        "sonique_runtime_lock_sha256": SONIQUE_LOCK_SHA256,
    }
    require(all(source.get(key) == value
                for key, value in runtime_expected.items()),
            "runtime provenance source record changed")
    canonical = json.dumps(
        {key: value for key, value in source.items()
         if key != "record_sha256"},
        sort_keys=True, separators=(",", ":"), allow_nan=False,
    ).encode("utf-8")
    require(source["record_sha256"] == hashlib.sha256(canonical).hexdigest(),
            "source-record digest changed")


def _verify_baseline_packet(plan_dir: Path, job: dict) -> None:
    curve_id = job["curve_id"]
    packet = Path(job["baseline_packet"])
    expected_packet = plan_dir / "baseline_packets" / curve_id
    require(packet.absolute() == expected_packet.absolute(),
            f"baseline packet is outside the frozen plan: {curve_id}")
    ordinary_dir(packet)
    hashes = job.get("baseline_hashes")
    require(isinstance(hashes, dict) and hashes,
            f"missing baseline hash map: {curve_id}")
    allowed = {
        "completion.json_sha256": "completion.json",
        "config.toml_sha256": "config.toml",
        "frames.csv_sha256": "frames.csv",
        "manifest.json_sha256": "manifest.json",
    }
    require(set(hashes) <= set(allowed)
            and {"completion.json_sha256", "frames.csv_sha256",
                 "manifest.json_sha256"} <= set(hashes),
            f"baseline hash schema changed: {curve_id}")
    for key, digest in hashes.items():
        require(isinstance(digest, str) and SHA_RE.fullmatch(digest) is not None,
                f"invalid baseline digest: {curve_id}/{key}")
        require(sha_file(packet / allowed[key]) == digest,
                f"baseline packet changed: {curve_id}/{allowed[key]}")
    completion = read_json(packet / "completion.json")
    require(completion.get("status") == "complete",
            f"baseline packet is not complete: {curve_id}")


def authenticate_dependency_lock(plan_dir: Path, manifest: dict,
                                 jobs: list[dict]) -> dict:
    expected_path = plan_dir / "dependency-lock.tsv"
    raw_path = manifest.get("dependency_lock")
    require(isinstance(raw_path, str) and Path(raw_path).is_absolute(),
            "dependency-lock path is not absolute")
    require(Path(raw_path).absolute() == expected_path.absolute(),
            "dependency lock is outside the frozen plan")
    ordinary_file(expected_path)
    digest = sha_file(expected_path)
    require(manifest.get("dependency_lock_sha256") == digest
            and SHA_RE.fullmatch(digest) is not None,
            "dependency-lock digest changed")
    require(manifest.get("dependency_lock_entries") == DEPENDENCY_LOCK_ENTRIES,
            "dependency-lock population changed")

    with expected_path.open("r", encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        require(reader.fieldnames == ["category", "identity", "path", "sha256"],
                "dependency-lock header changed")
        rows = list(reader)
    require(len(rows) == DEPENDENCY_LOCK_ENTRIES
            and all(None not in row and all(value is not None
                                            for value in row.values())
                    for row in rows),
            "dependency-lock row population/schema changed")
    require(rows == sorted(rows, key=lambda row: (row["category"], row["identity"])),
            "dependency-lock rows are not canonically ordered")
    identities = [(row["category"], row["identity"]) for row in rows]
    require(len(set(identities)) == len(identities),
            "dependency-lock identity is duplicated")
    expected_counts = {
        "execution_source": 6,
        "frozen_numerical_source": 9,
        "vendor_facade": 1,
        "source_archive": SOURCE_ARCHIVE_FILE_COUNT,
        "source_archive_manifest": 1,
        "environment": 2,
        "jadejcade_runtime_source": JADEJCADE_RUNTIME_FILES,
        "sonique_runtime_source": SONIQUE_RUNTIME_FILES,
        "configuration": 3,
        "capture": 4,
        "baseline_packet_artifact": 132,
    }
    observed_counts = {
        category: sum(row["category"] == category for row in rows)
        for category in expected_counts
    }
    require(observed_counts == expected_counts
            and set(row["category"] for row in rows) == set(expected_counts),
            "dependency-lock category population changed")
    for row in rows:
        path = Path(row["path"])
        require(path.is_absolute() and row["identity"],
                "dependency-lock path/identity is invalid")
        require(SHA_RE.fullmatch(row["sha256"]) is not None,
                f"dependency-lock digest is invalid: {row['identity']}")
        require(sha_file(path) == row["sha256"],
                f"dependency changed after planning: {row['identity']}")

    def category_pairs(category: str) -> set[tuple[str, str]]:
        return {
            (str(Path(row["path"]).resolve()), row["sha256"])
            for row in rows if row["category"] == category
        }

    def category_records(category: str) -> set[tuple[str, str, str]]:
        return {
            (row["identity"], str(Path(row["path"]).resolve()), row["sha256"])
            for row in rows if row["category"] == category
        }

    source = manifest["source"]
    execution_labels = (
        "plan_builder", "experiment_card", "policy_adapter", "runner",
        "controller", "launcher",
    )
    expected_execution = {
        (str(Path(source[f"{label}_path"]).resolve()),
         source[f"{label}_sha256"])
        for label in execution_labels
    }
    require(category_pairs("execution_source") == expected_execution,
            "dependency-lock execution-source population changed")
    expected_frozen = {
        (str(Path(source[f"{label}_path"]).resolve()),
         source[f"{label}_sha256"])
        for label in SOURCE_FILE_FIELDS
    }
    require(category_pairs("frozen_numerical_source") == expected_frozen,
            "dependency-lock frozen-source population changed")
    require(category_pairs("vendor_facade") == {
        (str(Path(source["vendor_facade_path"]).resolve()),
         source["vendor_facade_sha256"]),
    }, "dependency-lock vendor-facade population changed")
    runtime_groups = runtime_dependency_groups()
    for category, records in runtime_groups.items():
        expected = {
            (identity, str(path.resolve()), digest)
            for identity, path, digest in records
        }
        require(category_records(category) == expected,
                f"dependency-lock {category} population changed")
    expected_configs = {
        (str(Path(record["path"]).resolve()), record["sha256"])
        for record in manifest["configurations"]
    }
    require(category_pairs("configuration") == expected_configs,
            "dependency-lock configuration population changed")
    expected_captures = {
        (str(Path(record["path"]).resolve()), record["sha256"])
        for record in manifest["capture_files"]
    }
    require(category_pairs("capture") == expected_captures,
            "dependency-lock capture population changed")

    allowed = {
        "completion.json_sha256": "completion.json",
        "config.toml_sha256": "config.toml",
        "frames.csv_sha256": "frames.csv",
        "manifest.json_sha256": "manifest.json",
    }
    expected_baseline = {
        (str((Path(job["baseline_packet"]) / allowed[key]).resolve()), digest)
        for job in jobs for key, digest in job["baseline_hashes"].items()
    }
    observed_baseline = {
        (str(Path(row["path"]).resolve()), row["sha256"])
        for row in rows if row["category"] == "baseline_packet_artifact"
    }
    require(len(expected_baseline) == 132 and len(observed_baseline) == 132
            and observed_baseline == expected_baseline,
            "dependency-lock baseline population changed")
    return {"path": expected_path, "sha256": digest, "rows": rows}


def load_plan(plan_dir: Path, *, deep: bool = True) -> dict:
    ordinary_dir(plan_dir)
    path = plan_dir / PLAN_NAME
    manifest = read_toml(path)
    digest = sha_file(path)
    required = {
        "schema_version", "status", "campaign", "attempt_id",
        "attempt_ids", "implementation", "implementation_attempt_id",
        "output_identity", "schedule_attempt_id", "curve_count",
        "case_count", "planned_curves", "planned_cases",
        "dispatchable_curves", "dispatchable_cases",
        "dispatchable_speed02_curves", "dispatchable_speed02_cases",
        "new_curves", "new_cases", "rate_1_4_curves", "rate_1_4_cases",
        "imported_curves", "imported_cases", "parent_campaign",
        "parent_plan_sha256", "parent_results_reused", "rate", "fft_length",
        "ldpc_k", "ldpc_n", "cases_per_curve", "captures", "hydrophones",
        "pilot_labels", "frames", "snr_db", "baseline_source_commit",
        "baseline_catalog_sha256", "baseline_packets_snapshotted",
        "standard_payload_identity_oracle", "standard_signal_policy",
        "partial_fft_identity_oracle", "exact_received_input_curves",
        "historical_signal_audit_curves", "dependency_lock",
        "dependency_lock_sha256", "dependency_lock_entries",
        "configurations", "capture_files", "stopping_policy_input",
        "low_snr_threshold_db", "low_snr_maximum_updates",
        "normal_maximum_updates", "maximum_updates_ceiling",
        "strict_acceptance_early_stopping", "source", "jobs",
    }
    require(required <= set(manifest), "plan is missing required fields")
    require("schedule_id" not in manifest,
            "plan contains the legacy schedule_id alias")
    require(manifest["schema_version"] == 1 and manifest["status"] == "planned",
            "wrong plan schema/status")
    require(manifest["campaign"] == CAMPAIGN
            and manifest["attempt_id"] == CAMPAIGN
            and manifest["attempt_ids"] == [CAMPAIGN],
            "campaign identity changed")
    require(manifest["implementation"] == IMPLEMENTATION
            and manifest["output_identity"] == IMPLEMENTATION
            and manifest["implementation_attempt_id"] == IMPLEMENTATION_ATTEMPT
            and manifest["schedule_attempt_id"] == SCHEDULE_ATTEMPT,
            "implementation identity changed")
    require(manifest["curve_count"] == EXPECTED_JOBS
            and manifest["case_count"] == EXPECTED_CASES
            and manifest["planned_curves"] == EXPECTED_JOBS
            and manifest["planned_cases"] == EXPECTED_CASES
            and manifest["dispatchable_curves"] == EXPECTED_JOBS
            and manifest["dispatchable_cases"] == EXPECTED_CASES
            and manifest["dispatchable_speed02_curves"] == EXPECTED_JOBS
            and manifest["dispatchable_speed02_cases"] == EXPECTED_CASES
            and manifest["new_curves"] == EXPECTED_JOBS
            and manifest["new_cases"] == EXPECTED_CASES
            and manifest["rate_1_4_curves"] == EXPECTED_JOBS
            and manifest["rate_1_4_cases"] == EXPECTED_CASES
            and manifest["imported_curves"] == 0
            and manifest["imported_cases"] == 0
            and manifest["parent_results_reused"] is False,
            "plan is not the provenance-clean 36-curve population")
    require(manifest["parent_campaign"] == PARENT_CAMPAIGN
            and manifest["parent_plan_sha256"] == PARENT_PLAN_SHA256
            and manifest["baseline_source_commit"] == BASELINE_SOURCE_COMMIT
            and manifest["baseline_catalog_sha256"] == BASELINE_CATALOG_SHA256
            and manifest["baseline_packets_snapshotted"] is True,
            "baseline/parent provenance changed")
    require(manifest["rate"] == "1/4" and manifest["fft_length"] == 2048
            and manifest["ldpc_k"] == 3060 and manifest["ldpc_n"] == 12240
            and manifest["cases_per_curve"] == CASES_PER_JOB
            and manifest["captures"] == [1, 2, 3, 4]
            and manifest["hydrophones"] == [1, 2, 3]
            and manifest["pilot_labels"] == ["p025", "p05", "p15"]
            and manifest["frames"] == list(range(1, 48))
            and manifest["snr_db"] == [float(value) for value in range(0, 31, 2)],
            "registered rate/frame/SNR matrix changed")
    require(manifest["exact_received_input_curves"] == 24
            and manifest["historical_signal_audit_curves"] == 12
            and manifest["standard_payload_identity_oracle"] is True
            and manifest["standard_signal_policy"]
                == "per_packet_physical_input"
            and manifest["partial_fft_identity_oracle"] is False,
            "baseline comparison boundary changed")
    contradictory = [key for key, value in manifest.items()
                     if "import" in key.lower()
                     and key not in {"imported_curves", "imported_cases"}
                     and value not in (0, False, None, "")]
    require(not contradictory, "plan contains contradictory import evidence")
    require(manifest["stopping_policy_input"] == "specified_snr_db"
            and manifest["low_snr_threshold_db"] == LOW_SNR_THRESHOLD_DB
            and manifest["low_snr_maximum_updates"] == LOW_SNR_MAXIMUM_UPDATES
            and manifest["normal_maximum_updates"] == NORMAL_MAXIMUM_UPDATES
            and manifest["maximum_updates_ceiling"] == MAXIMUM_UPDATES_CEILING
            and manifest["strict_acceptance_early_stopping"] is True,
            "SPEED-S3 stopping policy changed")
    configurations = manifest["configurations"]
    require(isinstance(configurations, list) and len(configurations) == 3
            and [record.get("configuration") for record in configurations]
                == ["n2048-p025", "n2048-p05", "n2048-p15"]
            and all(record.get("sha256")
                    == CONFIG_SHA256[record["configuration"]]
                    for record in configurations),
            "configuration-plan population changed")
    capture_files = manifest["capture_files"]
    require(isinstance(capture_files, list) and len(capture_files) == 4
            and [record.get("capture") for record in capture_files]
                == [1, 2, 3, 4]
            and all(record.get("sha256") == CAPTURE_SHA256[record["capture"]]
                    for record in capture_files),
            "capture-plan population changed")
    source = manifest["source"]
    authenticate_source_checkout(source)
    jobs = manifest["jobs"]
    registered = registered_rows()
    require(isinstance(jobs, list) and len(jobs) == EXPECTED_JOBS,
            "plan does not contain exactly 36 jobs")
    by_id: dict[str, dict] = {}
    required_job = {
        "attempt_id", "rate", "configuration", "capture", "hydrophone",
        "curve_id", "cases", "baseline_packet", "baseline_hashes",
        "baseline_signal_policy",
    }
    for observed, expected in zip(jobs, registered, strict=True):
        require(isinstance(observed, dict) and required_job <= set(observed),
                "job schema changed")
        for key, value in expected.items():
            require(observed.get(key) == value,
                    f"registered job changed: {expected['curve_id']}/{key}")
        curve_id = observed["curve_id"]
        require(CURVE_RE.fullmatch(curve_id) is not None and curve_id not in by_id,
                f"invalid/duplicate curve ID: {curve_id}")
        hashes = observed["baseline_hashes"]
        config_digest = hashes.get("config.toml_sha256")
        if config_digest is not None:
            require(config_digest == CONFIG_SHA256[observed["configuration"]],
                    f"configuration hash changed: {curve_id}")
        if deep:
            _verify_baseline_packet(plan_dir, observed)
        by_id[curve_id] = observed
    dependency_lock = authenticate_dependency_lock(plan_dir, manifest, jobs)
    return {"path": path, "sha256": digest, "record": manifest,
            "jobs": jobs, "by_id": by_id, "source": source,
            "dependency_lock": dependency_lock}


def _safe_artifact(output: Path, relative: str) -> Path:
    require(relative and not relative.startswith("/") and ".." not in Path(relative).parts,
            f"unsafe artifact path: {relative}")
    path = output / relative
    ordinary_file(path)
    return path


def csv_bool(value: str, label: str) -> bool:
    require(value in ("true", "false"), f"invalid boolean {label}: {value}")
    return value == "true"


def authenticate_completion(output: Path, job: dict, plan: dict) -> dict:
    ordinary_dir(output)
    plan_sha256 = plan["sha256"]
    receipt_path = output / "completion.toml"
    receipt = read_toml(receipt_path)
    require("schedule_id" not in receipt,
            f"completion contains legacy schedule_id: {job['curve_id']}")
    expected = {
        "schema_version": 1, "status": "complete", "stage": "measured_curve",
        "campaign": CAMPAIGN, "attempt_id": CAMPAIGN,
        "implementation": IMPLEMENTATION,
        "implementation_attempt_id": IMPLEMENTATION_ATTEMPT,
        "output_identity": IMPLEMENTATION,
        "schedule_attempt_id": SCHEDULE_ATTEMPT,
        "curve_id": job["curve_id"], "configuration": job["configuration"],
        "capture": job["capture"], "hydrophone": job["hydrophone"],
        "rate": "1/4", "cases": CASES_PER_JOB,
        "plan_manifest_sha256": plan_sha256,
    }
    for key, value in expected.items():
        require(receipt.get(key) == value,
                f"completion identity mismatch: {job['curve_id']}/{key}")
    require(receipt.get("stopping_policy_input") == "specified_snr_db"
            and receipt.get("low_snr_threshold_db") == LOW_SNR_THRESHOLD_DB
            and receipt.get("low_snr_maximum_updates") == LOW_SNR_MAXIMUM_UPDATES
            and receipt.get("normal_maximum_updates") == NORMAL_MAXIMUM_UPDATES
            and receipt.get("maximum_updates_ceiling") == MAXIMUM_UPDATES_CEILING
            and receipt.get("strict_acceptance_early_stopping") is True,
            f"completion stopping policy changed: {job['curve_id']}")
    artifacts = receipt.get("artifacts")
    require(isinstance(artifacts, dict) and "completion.toml" not in artifacts,
            f"invalid completion artifact map: {job['curve_id']}")
    expected_traces = {
        f"traces/f{frame}_s{snr}.json"
        for frame in range(1, 48) for snr in range(0, 31, 2)
    }
    expected_artifacts = {"config.toml", "frames.csv", "manifest.toml"} | expected_traces
    require(set(artifacts) == expected_artifacts,
            f"completion artifact population changed: {job['curve_id']}")
    for relative, digest in artifacts.items():
        require(isinstance(digest, str) and SHA_RE.fullmatch(digest) is not None,
                f"invalid artifact digest: {job['curve_id']}/{relative}")
        require(sha_file(_safe_artifact(output, relative)) == digest,
                f"artifact changed: {job['curve_id']}/{relative}")
    run_manifest = read_toml(output / "manifest.toml")
    require(run_manifest.get("curve_id") == job["curve_id"]
            and run_manifest.get("configuration") == job["configuration"]
            and run_manifest.get("capture") == job["capture"]
            and run_manifest.get("hydrophone") == job["hydrophone"]
            and run_manifest.get("expected_rows") == CASES_PER_JOB
            and run_manifest.get("plan_manifest_sha256") == plan_sha256
            and run_manifest.get("implementation") == IMPLEMENTATION
            and run_manifest.get("output_identity") == IMPLEMENTATION
            and run_manifest.get("implementation_attempt_id") == IMPLEMENTATION_ATTEMPT
            and run_manifest.get("schedule_attempt_id") == SCHEDULE_ATTEMPT
            and run_manifest.get("source") == plan["source"],
            f"run manifest identity changed: {job['curve_id']}")
    require(receipt.get("manifest_sha256") == artifacts["manifest.toml"],
            f"completion/run-manifest binding mismatch: {job['curve_id']}")

    with (output / "frames.csv").open("r", encoding="utf-8", newline="") as stream:
        rows = list(csv.DictReader(stream))
    require(len(rows) == CASES_PER_JOB, f"wrong row count: {job['curve_id']}")
    needed = {
        "configuration", "capture", "hydrophone", "snr_db", "frame",
        "source_receiver_id", "bit_errors", "decoded_bits", "payload_ber",
        "frame_success", "crc_valid",
        "syndrome_valid", "known_bits_valid", "strict_accepted",
        "stopping_policy_input", "maximum_updates", "updates",
        "update_attempts", "numerical_status", "termination_reason",
        "cache_valid", "bit_workspace_builds", "bit_workspace_refills",
        "csc_pattern_builds", "csc_numeric_refills", "csc_topology_checks",
        "csc_poison_events", "csc_fallbacks", "evaluation_cache_builds",
        "channel_buffer_resizes", "decoder_calls", "baseline_signal_policy",
        "baseline_reference_complete", "baseline_physical_input_hashes_match",
        "baseline_corrected_hash_status", "trace", "trace_sha256",
    }
    require(rows and needed <= set(rows[0]),
            f"frames schema changed: {job['curve_id']}")
    observed: set[tuple[int, float]] = set()
    for row in rows:
        frame = int(row["frame"])
        snr = float(row["snr_db"])
        key = (frame, snr)
        require(key not in observed and frame in range(1, 48)
                and snr in {float(x) for x in range(0, 31, 2)},
                f"invalid/duplicate case: {job['curve_id']}/{key}")
        observed.add(key)
        require(row["configuration"] == job["configuration"]
                and int(row["capture"]) == job["capture"]
                and int(row["hydrophone"]) == job["hydrophone"]
                and row["source_receiver_id"] == IMPLEMENTATION,
                f"row identity changed: {job['curve_id']}/{key}")
        bit_errors = int(row["bit_errors"])
        decoded_bits = int(row["decoded_bits"])
        require(decoded_bits == PAYLOAD_BITS[job["configuration"]]
                and 0 <= bit_errors <= decoded_bits
                and float(row["payload_ber"]) == bit_errors / decoded_bits
                and csv_bool(row["frame_success"], "frame_success")
                    == (bit_errors == 0),
                f"BER accounting changed: {job['curve_id']}/{key}")
        selected = maximum_updates(snr)
        attempts = int(row["update_attempts"])
        updates = int(row["updates"])
        require(row["stopping_policy_input"] == "specified_snr_db"
                and int(row["maximum_updates"]) == selected
                and 0 <= updates <= attempts <= selected,
                f"update policy changed: {job['curve_id']}/{key}")
        require(int(row["decoder_calls"]) == 0,
                f"external decoder call: {job['curve_id']}/{key}")
        require(int(row["bit_workspace_builds"]) == 1
                and int(row["bit_workspace_refills"]) == attempts,
                f"workspace accounting changed: {job['curve_id']}/{key}")
        require(int(row["csc_pattern_builds"]) == 1
                and int(row["csc_numeric_refills"]) == max(attempts - 1, 0)
                and int(row["csc_topology_checks"]) == attempts
                and int(row["csc_poison_events"]) == 0
                and int(row["csc_fallbacks"]) == 0
                and int(row["evaluation_cache_builds"]) == 1
                and int(row["channel_buffer_resizes"]) <= 1,
                f"SPEED-02 cache accounting changed: {job['curve_id']}/{key}")
        numerical = row["numerical_status"]
        if numerical == "passed":
            require(updates == attempts and csv_bool(row["cache_valid"], "cache_valid"),
                    f"passed-case accounting changed: {job['curve_id']}/{key}")
        else:
            require(numerical == "failed",
                    f"unknown numerical status: {job['curve_id']}/{key}")
        strict = csv_bool(row["strict_accepted"], "strict_accepted")
        strict_expected = (
            bit_errors == 0
            and csv_bool(row["crc_valid"], "crc_valid")
            and csv_bool(row["syndrome_valid"], "syndrome_valid")
            and csv_bool(row["known_bits_valid"], "known_bits_valid")
            and numerical == "passed"
        )
        require(strict == strict_expected,
                f"strict acceptance changed: {job['curve_id']}/{key}")
        require(row["baseline_signal_policy"] == job["baseline_signal_policy"],
                f"baseline policy changed: {job['curve_id']}/{key}")
        if job["baseline_signal_policy"] == "exact_linux_received":
            require(csv_bool(row["baseline_reference_complete"],
                             "baseline_reference_complete")
                    and csv_bool(row["baseline_physical_input_hashes_match"],
                                 "baseline_physical_input_hashes_match")
                    and row["baseline_corrected_hash_status"]
                        in ("match", "mismatch"),
                    f"exact-input identity mismatch: {job['curve_id']}/{key}")
        trace_relative = row["trace"]
        require(trace_relative in expected_traces
                and row["trace_sha256"] == artifacts[trace_relative],
                f"trace row binding changed: {job['curve_id']}/{key}")
        trace = read_json(output / trace_relative)
        require(int(trace.get("iterations_requested", -1)) == selected
                and int(trace.get("iterations_run", -1)) == updates
                and int(trace.get("update_attempts", -1)) == attempts,
                f"trace stopping semantics changed: {job['curve_id']}/{key}")
    require(observed == {(frame, float(snr)) for frame in range(1, 48)
                         for snr in range(0, 31, 2)},
            f"case grid changed: {job['curve_id']}")
    return receipt


def authenticate_gate(path: Path, *, stage: str, plan: dict) -> dict:
    record = read_toml(path)
    require("schedule_id" not in record,
            f"gate contains legacy schedule_id: {stage}")
    require(record.get("schema_version") == 1
            and record.get("stage") == stage
            and record.get("status") in ("complete", "passed")
            and record.get("gate_passed") is True
            and record.get("campaign") == CAMPAIGN
            and record.get("plan_manifest_sha256") == plan["sha256"]
            and record.get("implementation") == IMPLEMENTATION
            and record.get("output_identity") == IMPLEMENTATION
            and record.get("implementation_attempt_id") == IMPLEMENTATION_ATTEMPT
            and record.get("schedule_attempt_id") == SCHEDULE_ATTEMPT
            and record.get("source") == plan["source"],
            f"gate identity/status changed: {stage}")
    artifacts = record.get("artifacts", {})
    require(isinstance(artifacts, dict), f"gate artifact map changed: {stage}")
    for relative, digest in artifacts.items():
        require(relative != path.name and isinstance(digest, str)
                and SHA_RE.fullmatch(digest) is not None,
                f"invalid gate artifact: {stage}/{relative}")
        require(sha_file(_safe_artifact(path.parent, relative)) == digest,
                f"gate artifact changed: {stage}/{relative}")
    return record


def authenticate_gates(run_root: Path, plan: dict) -> dict:
    preflight = authenticate_gate(
        run_root / "gates" / "generated-preflight" / "completion.toml",
        stage="generated_preflight", plan=plan,
    )
    bridge = authenticate_gate(
        run_root / "gates" / "speed02-policy-bridge" / "completion.toml",
        stage="speed02_policy_bridge", plan=plan,
    )
    require(preflight.get("configuration_count") == 3,
            "generated preflight did not cover all three configurations")
    expected_gate_artifacts = {
        "run_daria_speed02_matrix.jl", "daria_speed02_policy.jl",
    }
    require(set(preflight.get("artifacts", {})) == expected_gate_artifacts,
            "generated preflight artifact population changed")
    require(set(bridge.get("artifacts", {})) == expected_gate_artifacts,
            "SPEED-02 policy-bridge artifact population changed")
    require(isinstance(bridge.get("case_count"), int) and bridge["case_count"] > 0,
            "SPEED-02 policy bridge has no cases")
    return {"generated_preflight": preflight, "speed02_policy_bridge": bridge}


def inventory(run_root: Path, plan: dict) -> dict:
    jobs_root = run_root / "jobs"
    completed: list[str] = []
    partial: list[str] = []
    errors: list[str] = []
    if jobs_root.exists() or jobs_root.is_symlink():
        try:
            ordinary_dir(jobs_root)
        except IntegrityError as exc:
            return {"completed": [], "partial": [],
                    "pending": list(plan["by_id"]), "errors": [str(exc)]}
        extras = sorted(path.name for path in jobs_root.iterdir()
                        if path.name not in plan["by_id"])
        errors.extend(f"unregistered job output: {name}" for name in extras)
    for job in plan["jobs"]:
        curve_id = job["curve_id"]
        output = jobs_root / curve_id
        if not output.exists() and not output.is_symlink():
            continue
        try:
            ordinary_dir(output)
            completion = output / "completion.toml"
            if not completion.exists() and not completion.is_symlink():
                partial.append(curve_id)
            else:
                authenticate_completion(output, job, plan)
                completed.append(curve_id)
        except (IntegrityError, OSError, ValueError, TypeError, KeyError) as exc:
            errors.append(f"{curve_id}: {exc}")
    pending = [job["curve_id"] for job in plan["jobs"]
               if job["curve_id"] not in completed]
    return {"completed": completed, "partial": partial,
            "pending": pending, "errors": errors}


def process_start_ticks(pid: int) -> str | None:
    try:
        return Path(f"/proc/{pid}/stat").read_text(encoding="utf-8").split()[21]
    except (OSError, IndexError, ValueError):
        return None


def service_status() -> dict:
    result = subprocess.run(
        ["systemctl", "--user", "show", SERVICE,
         "--property=LoadState,ActiveState,SubState,MainPID"],
        capture_output=True, text=True, timeout=30, check=False,
    )
    fields = {"name": SERVICE, "query_exit_code": result.returncode}
    for line in result.stdout.splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            fields[key] = value
    return fields


def verify_data_root(data_root: Path) -> None:
    ordinary_dir(data_root)
    for capture, expected in CAPTURE_SHA256.items():
        require(sha_file(data_root / f"red_{capture}.mat") == expected,
                f"RED capture changed: red_{capture}.mat")


def campaign_status(run_root: Path, plan_dir: Path, data_root: Path,
                    *, deep: bool = True) -> dict:
    errors: list[str] = []
    gates = None
    try:
        plan = load_plan(plan_dir, deep=deep)
        verify_data_root(data_root)
        inv = inventory(run_root, plan)
        errors.extend(inv["errors"])
        try:
            gates = authenticate_gates(run_root, plan)
        except (IntegrityError, OSError, ValueError, TypeError, KeyError) as exc:
            errors.append(str(exc))
    except (IntegrityError, OSError, ValueError, TypeError, KeyError) as exc:
        errors.append(str(exc))
        plan = None
        inv = {"completed": [], "partial": [], "pending": [], "errors": []}
    controller = None
    active_path = run_root / "_controller" / "status.json"
    if active_path.exists() or active_path.is_symlink():
        try:
            controller = read_json(active_path)
            ticks = process_start_ticks(int(controller.get("controller_pid", -1)))
            controller["controller_process_live"] = (
                ticks is not None and ticks == controller.get("controller_start_ticks")
            )
        except (IntegrityError, OSError, ValueError, TypeError) as exc:
            errors.append(str(exc))
    completed = len(inv["completed"])
    return {
        "campaign": CAMPAIGN, "observed_utc": utc(),
        "run_root": str(run_root), "plan_dir": str(plan_dir),
        "manifest_sha256": plan["sha256"] if plan else None,
        "plan_authenticated": plan is not None,
        "source_authenticated": plan is not None,
        "gates_authenticated": gates is not None,
        "coverage_authenticated": plan is not None and not errors,
        "completed_jobs": completed, "expected_jobs": EXPECTED_JOBS,
        "completed_cases": completed * CASES_PER_JOB,
        "expected_cases": EXPECTED_CASES,
        "imported_jobs": 0, "imported_cases": 0,
        "planned_new_jobs": EXPECTED_JOBS,
        "planned_new_cases": EXPECTED_CASES,
        "remaining_jobs": EXPECTED_JOBS - completed,
        "remaining_cases": EXPECTED_CASES - completed * CASES_PER_JOB,
        "partial_jobs": inv["partial"],
        "next_job": inv["pending"][0] if inv["pending"] else None,
        "aggregate_ready": plan is not None and not errors
                           and completed == EXPECTED_JOBS,
        "integrity_errors": errors, "controller": controller,
        "service": service_status(),
    }


def worker_command(job: dict, plan: dict, data_root: Path,
                   output: Path, julia: Path) -> list[str]:
    return [
        str(julia), "--startup-file=no", "--depwarn=no", "--threads=1",
        "--heap-size-hint=2G", f"--project={ROOT}", str(RUNNER), "run-job",
        str(plan["path"]), job["curve_id"], str(data_root), str(output),
    ]


def authenticate_live_bindings(plan: dict) -> None:
    require(sha_file(plan["path"]) == plan["sha256"],
            "plan changed during controller run")
    require(sha_file(plan["dependency_lock"]["path"])
            == plan["dependency_lock"]["sha256"],
            "dependency lock changed during controller run")
    authenticate_source_checkout(plan["source"])


def _next_number(parent: Path, prefix: str) -> int:
    number = 1
    while any(parent.glob(f"{prefix}{number:04d}*")):
        number += 1
    return number


def quarantine_partial(output: Path, controller_root: Path) -> Path:
    ordinary_dir(output)
    require(not (output / "completion.toml").exists(),
            f"refusing to quarantine terminal output: {output}")
    quarantine = controller_root / "quarantine"
    durable_mkdir(quarantine)
    number = _next_number(quarantine, "item-")
    target = quarantine / f"item-{number:04d}-{output.name}"
    os.replace(output, target)
    fsync_dir(output.parent)
    fsync_dir(quarantine)
    atomic_json(
        quarantine / f"item-{number:04d}-{output.name}.json",
        {"schema_version": 1, "status": "quarantined_partial",
         "quarantined_utc": utc(), "curve_id": output.name,
         "source": str(output), "preserved_at": str(target)},
        replace=False,
    )
    return target


def _finalize_log(stream, temporary: Path, final: Path) -> None:
    stream.flush()
    os.fsync(stream.fileno())
    stream.close()
    os.replace(temporary, final)
    fsync_dir(final.parent)


def run_controller(
    run_root: Path, plan_dir: Path, data_root: Path, julia: Path, *,
    lock_path: Path = ROUTE3_LOCK,
    command_builder: Callable[[dict, dict, Path, Path, Path], list[str]] = worker_command,
) -> dict:
    ordinary_dir(run_root)
    ordinary_file(julia)
    verify_data_root(data_root)
    lock_fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise IntegrityError("exclusive Route-3 lock is already held") from exc
        plan = load_plan(plan_dir, deep=True)
        authenticate_gates(run_root, plan)
        inv = inventory(run_root, plan)
        require(not inv["errors"],
                "job authentication failed: " + "; ".join(inv["errors"][:3]))
    except BaseException:
        os.close(lock_fd)
        raise

    controller_root = run_root / "_controller"
    durable_mkdir(controller_root)
    jobs_root = run_root / "jobs"
    durable_mkdir(jobs_root)
    logs_root = controller_root / "logs"
    durable_mkdir(logs_root)
    run_number = _next_number(controller_root, "run-")
    run_record = controller_root / f"run-{run_number:04d}"
    durable_mkdir(run_record)
    completed = set(inv["completed"])
    dispatched = 0
    current: subprocess.Popen | None = None
    interrupted: list[int] = []
    old_handlers: dict[int, object] = {}

    def handle_signal(number, _frame) -> None:
        interrupted.append(number)
        if current is not None and current.poll() is None:
            try:
                os.killpg(current.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass

    def publish(state: str, **extra) -> None:
        atomic_json(
            controller_root / "status.json",
            {"schema_version": 1, "campaign": CAMPAIGN, "state": state,
             "updated_utc": utc(), "controller_pid": os.getpid(),
             "controller_start_ticks": process_start_ticks(os.getpid()),
             "manifest_sha256": plan["sha256"],
             "completed_jobs": len(completed),
             "expected_jobs": EXPECTED_JOBS,
             "completed_cases": len(completed) * CASES_PER_JOB,
             "expected_cases": EXPECTED_CASES,
             "run_record": str(run_record), **extra},
            replace=True,
        )

    atomic_json(
        run_record / "started.json",
        {"schema_version": 1, "status": "started", "started_utc": utc(),
         "pid": os.getpid(), "process_start_ticks": process_start_ticks(os.getpid()),
         "manifest_path": str(plan["path"]), "manifest_sha256": plan["sha256"],
         "jobs_completed_at_start": len(completed),
         "jobs_pending_at_start": EXPECTED_JOBS - len(completed),
         "julia": str(julia), "julia_threads": 1,
         "julia_heap_size_hint": "2G", "route3_lock": str(lock_path)},
        replace=False,
    )
    for sig in (signal.SIGINT, signal.SIGTERM):
        old_handlers[sig] = signal.signal(sig, handle_signal)
    env = {
        **os.environ, **THREAD_ENV, "JULIA_HEAP_SIZE_HINT": "2G",
        "PAPER_FILL_SOURCE_BASE": SOURCE_COMMIT,
        "PAPER_FILL_ROUTE3_LOCK_FD": str(lock_fd),
        "DARIA_SPEED02_MATRIX_SOURCE_BASE": SOURCE_COMMIT,
        "DARIA_SPEED02_MATRIX_LOCK_FD": str(lock_fd),
    }
    try:
        publish("running", active_curve=None, dispatched_jobs=0)
        for job in plan["jobs"]:
            curve_id = job["curve_id"]
            if curve_id in completed:
                continue
            if interrupted:
                raise KeyboardInterrupt
            authenticate_live_bindings(plan)
            output = jobs_root / curve_id
            if output.exists() or output.is_symlink():
                require(not output.is_symlink(), f"symlink job output: {output}")
                quarantine_partial(output, controller_root)
            log_number = _next_number(logs_root, "job-")
            log_final = logs_root / f"job-{log_number:04d}-{curve_id}.log"
            log_temporary = log_final.with_suffix(
                log_final.suffix + f".partial-{os.getpid()}")
            log_fd = os.open(log_temporary,
                             os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                             0o600)
            log = os.fdopen(log_fd, "w", encoding="utf-8", buffering=1)
            command = command_builder(job, plan, data_root, output, julia)
            require(isinstance(command, list)
                    and all(isinstance(item, str) for item in command),
                    f"invalid worker command: {curve_id}")
            log.write(json.dumps({"event": "worker_start", "utc": utc(),
                                  "curve_id": curve_id, "command": command},
                                 sort_keys=True) + "\n")
            publish("running", active_curve=curve_id,
                    active_log=str(log_temporary), dispatched_jobs=dispatched)
            try:
                current = subprocess.Popen(
                    command, cwd=ROOT, env=env, stdout=log,
                    stderr=subprocess.STDOUT, start_new_session=True,
                    pass_fds=(lock_fd,), text=True,
                )
                returncode = current.wait()
            except KeyboardInterrupt:
                if current is not None and current.poll() is None:
                    try:
                        os.killpg(current.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    current.wait()
                log.write(json.dumps({"event": "worker_launch_interrupted",
                                      "utc": utc(), "curve_id": curve_id,
                                      "signals": interrupted}, sort_keys=True) + "\n")
                _finalize_log(log, log_temporary, log_final)
                current = None
                raise
            except BaseException as exc:
                log.write(json.dumps({"event": "worker_launch_exception",
                                      "utc": utc(), "curve_id": curve_id,
                                      "error": repr(exc)}, sort_keys=True) + "\n")
                _finalize_log(log, log_temporary, log_final)
                failure = {"schema_version": 1, "status": "worker_exception",
                           "failed_utc": utc(), "curve_id": curve_id,
                           "error": repr(exc), "log": str(log_final),
                           "output_preserved": output.exists()}
                atomic_json(run_record / "failure.json", failure, replace=False)
                publish("stopped_on_worker_exception", active_curve=None,
                        failure=failure)
                raise
            current = None
            log.write(json.dumps({"event": "worker_exit", "utc": utc(),
                                  "curve_id": curve_id,
                                  "returncode": returncode}, sort_keys=True) + "\n")
            _finalize_log(log, log_temporary, log_final)
            dispatched += 1
            if interrupted:
                raise KeyboardInterrupt
            if returncode != 0:
                failure = {"schema_version": 1, "status": "child_failed",
                           "failed_utc": utc(), "curve_id": curve_id,
                           "returncode": returncode, "log": str(log_final),
                           "output_preserved": output.exists()}
                atomic_json(run_record / "failure.json", failure, replace=False)
                publish("stopped_on_child_failure", active_curve=None,
                        failure=failure)
                return failure
            try:
                authenticate_live_bindings(plan)
                authenticate_completion(output, job, plan)
            except (IntegrityError, OSError, ValueError, TypeError, KeyError) as exc:
                failure = {"schema_version": 1,
                           "status": "child_output_unauthenticated",
                           "failed_utc": utc(), "curve_id": curve_id,
                           "error": str(exc), "log": str(log_final),
                           "output_preserved": output.exists()}
                atomic_json(run_record / "failure.json", failure, replace=False)
                publish("stopped_on_child_failure", active_curve=None,
                        failure=failure)
                return failure
            completed.add(curve_id)
            atomic_json(
                run_record / f"completed-{dispatched:04d}-{curve_id}.json",
                {"schema_version": 1, "status": "authenticated_complete",
                 "completed_utc": utc(), "curve_id": curve_id,
                 "completion_sha256": sha_file(output / "completion.toml"),
                 "log": str(log_final)}, replace=False,
            )
            publish("running", active_curve=None, dispatched_jobs=dispatched)

        final_plan = load_plan(plan_dir, deep=True)
        require(final_plan["sha256"] == plan["sha256"],
                "plan changed during controller run")
        authenticate_gates(run_root, final_plan)
        final_inventory = inventory(run_root, final_plan)
        require(not final_inventory["errors"] and not final_inventory["partial"],
                "final job authentication failed")
        require(set(final_inventory["completed"]) == set(final_plan["by_id"]),
                "final completed curve set changed")
        completed = set(final_inventory["completed"])
        terminal = {"schema_version": 1, "status": "complete",
                    "finished_utc": utc(), "manifest_sha256": plan["sha256"],
                    "completed_jobs": EXPECTED_JOBS,
                    "completed_cases": EXPECTED_CASES,
                    "dispatched_jobs": dispatched}
        atomic_json(run_record / "finished.json", terminal, replace=False)
        publish("complete", active_curve=None, dispatched_jobs=dispatched)
        return terminal
    except KeyboardInterrupt:
        interruption = {"schema_version": 1, "status": "interrupted",
                        "finished_utc": utc(), "signals": interrupted,
                        "completed_jobs": len(completed),
                        "completed_cases": len(completed) * CASES_PER_JOB,
                        "dispatched_jobs": dispatched}
        atomic_json(run_record / "interrupted.json", interruption, replace=False)
        publish("interrupted", active_curve=None, interruption=interruption)
        return interruption
    finally:
        for sig, handler in old_handlers.items():
            signal.signal(sig, handler)
        os.close(lock_fd)


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--status", action="store_true",
                      help="read-only authenticated status")
    mode.add_argument("--run", action="store_true",
                      help="run pending jobs sequentially")
    parser.add_argument("--run-root", type=Path, default=DEFAULT_RUN_ROOT)
    parser.add_argument("--plan-dir", type=Path, default=DEFAULT_PLAN_DIR)
    parser.add_argument("--data-root", type=Path, default=DEFAULT_DATA_ROOT)
    parser.add_argument("--julia", type=Path, default=DEFAULT_JULIA)
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        if args.status:
            record = campaign_status(
                args.run_root, args.plan_dir, args.data_root, deep=True)
            print(json.dumps(record, sort_keys=True, indent=2, allow_nan=False))
            return 0 if not record["integrity_errors"] else 1
        result = run_controller(
            args.run_root, args.plan_dir, args.data_root, args.julia)
        print(json.dumps(result, sort_keys=True, indent=2, allow_nan=False))
        return 0 if result["status"] == "complete" else 1
    except (IntegrityError, OSError, ValueError, TypeError, KeyError) as exc:
        print(f"controller refused: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
