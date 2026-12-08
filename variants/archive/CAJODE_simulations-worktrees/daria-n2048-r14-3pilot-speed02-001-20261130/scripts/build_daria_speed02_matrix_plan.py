#!/usr/bin/python3.11
"""Build the immutable, zero-import DARIA-SPEED-02 36-curve plan.

This program authenticates and snapshots inputs only.  It never launches a
receiver worker and refuses to overwrite an existing run root.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import tomllib
from datetime import datetime, timezone
from typing import Any


ATTEMPT_ID = "DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-001"
CAMPAIGN = ATTEMPT_ID
IMPLEMENTATION = "daria_speed_02_s3_policy"
IMPLEMENTATION_ATTEMPT_ID = "DARIA-SPEED-02"
OUTPUT_IDENTITY = "daria_speed_02_s3_policy"
SCHEDULE_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"

DEFAULT_PARENT_PLAN = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-cajode-paper-fill-001/attempt-005/plan/manifest.toml"
)
EXPECTED_PARENT_PLAN_SHA256 = (
    "b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d"
)
EXPECTED_PARENT_CAMPAIGN = "R3-CAJODE-PAPER-FILL-005"
EXPECTED_PARENT_IMPLEMENTATION = "cajode_speed_s3"
EXPECTED_PARENT_IMPLEMENTATION_ATTEMPT = (
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"
)
EXPECTED_PARENT_JOB_COUNT = 145
EXPECTED_BASELINE_SOURCE_COMMIT = "697142caa85be20ce890c818cc87f0096285ba07"
STANDARD_SIGNAL_POLICY = "per_packet_physical_input"

DEFAULT_RUN_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "daria-n2048-r14-3pilot-speed02-001"
)
DEFAULT_CONFIG_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JunaV2/experiments/two_lfm/configs"
)
DEFAULT_DATA_ROOT = Path(
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/"
    "2026-08-01-red-lite-search/data"
)

EXPECTED_HARNESS_COMMIT = "4e259ef976861e923352660d055139db12f08963"
EXPECTED_VENDOR_COMMIT = "486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af"
EXPECTED_VENDOR_FACADE_SHA256 = (
    "93cc1ce046a32c02ff8fd5a2c671fe21714fed4bd5837b038447ea773a24eb26"
)
EXPECTED_SUBSET_CATALOG_SHA256 = (
    "81a68ae609c81f3992e7d4d2969de34c04f152f1da3cb4ce1ed8c070a78de984"
)
EXPECTED_ENVIRONMENT_PROJECT_SHA256 = (
    "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
)
EXPECTED_ENVIRONMENT_MANIFEST_SHA256 = (
    "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
)
SOURCE_ARCHIVE_STAGE = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-parity-admm-temporal-speed-s1-002/timing-48"
)
EXPECTED_SOURCE_ARCHIVE_SHA256 = (
    "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
)
EXPECTED_SOURCE_ARCHIVE_FILE_COUNT = 167
EXPECTED_SOURCE_ARCHIVE_MANIFEST_SHA256 = (
    "78c1dd3c5977145d9ad112157bcf2237b677cdd2e2544735888b64532c2503a0"
)
RECONSTRUCTION_RELATIVE = Path(
    "source/EVAL-001/experiments/current_routemap/"
    "run_joint_cbz_temporal_receiver_eval_001.jl"
)
EXPECTED_RECONSTRUCTION_SHA256 = (
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
)
SONIQUE_RUNTIME_LOCK_RELATIVE = Path(
    "source/EVAL-001/experiments/current_routemap/"
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256"
)
EXPECTED_SONIQUE_RUNTIME_LOCK_SHA256 = (
    "53b583c4cf4517fc893384ebabe0672692f93a0494322cc67d57e34cfc0c2bc6"
)
EXPECTED_JADEJCADE_RUNTIME = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
)
EXPECTED_JADEJCADE_RUNTIME_COMMIT = (
    "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
)
EXPECTED_JADEJCADE_RUNTIME_FILES = 24
EXPECTED_JADEJCADE_RUNTIME_SET_SHA256 = (
    "a6923d7344b09adbaddc0c2cabc110ff1fbc955c78d7dd32f069b80414e2445e"
)
EXPECTED_SONIQUE_RUNTIME = Path(
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/"
    "jcade-paper-590347-20261004"
)
EXPECTED_SONIQUE_RUNTIME_COMMIT = (
    "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
)
EXPECTED_SONIQUE_RUNTIME_FILES = 22
EXPECTED_SONIQUE_RUNTIME_SET_SHA256 = (
    "5eeb1db87031b2ab1ce4a1fb0f6db561e6aa078a23e989edf53b377dc8000455"
)

PILOT_LABELS = ("p025", "p05", "p15")
CONFIGURATIONS = tuple(f"n2048-{label}" for label in PILOT_LABELS)
CAPTURES = (1, 2, 3, 4)
HYDROPHONES = (1, 2, 3)
FRAMES = tuple(range(1, 48))
SNR_DB = tuple(float(value) for value in range(0, 31, 2))
CASES_PER_CURVE = len(FRAMES) * len(SNR_DB)
CURVE_COUNT = len(CONFIGURATIONS) * len(CAPTURES) * len(HYDROPHONES)
CASE_COUNT = CURVE_COUNT * CASES_PER_CURVE
LOW_SNR_CASES = CURVE_COUNT * len(FRAMES) * 2
NORMAL_SNR_CASES = CASE_COUNT - LOW_SNR_CASES

EXPECTED_CONFIGS = {
    "n2048-p025": {
        "file": "n2048-p025.toml",
        "sha256": "995474f5badf50819151ee7fde13c561ffb31871c350db34b94e5083ef198335",
        "pilot_fraction": 0.024509803921568627,
        "payload_bits": 2744,
        "known_coordinates": 300,
        "pilot_tones": 150,
    },
    "n2048-p05": {
        "file": "n2048-p05.toml",
        "sha256": "137b4f523242f85a97010ac27f3bc2821bbc7111c38df5111f28fa8ca26201a4",
        "pilot_fraction": 0.05,
        "payload_bits": 2432,
        "known_coordinates": 612,
        "pilot_tones": 306,
    },
    "n2048-p15": {
        "file": "n2048-p15.toml",
        "sha256": "78e2cf4523bace2636c25029000f2f9e92da489914836b2032a1c3c8701f9c38",
        "pilot_fraction": 0.15,
        "payload_bits": 1208,
        "known_coordinates": 1836,
        "pilot_tones": 918,
    },
}

EXPECTED_CAPTURES = {
    1: "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2: "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3: "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4: "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
}

FROZEN_SOURCE_FILES = {
    "coordinate": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_coordinate_admm.jl"),
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    ),
    "robust": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_robust_admm.jl"),
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    ),
    "temporal": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_admm.jl"),
        "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    ),
    "receiver": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_receiver.jl"),
        "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    ),
    "speed_s1": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_speed_s1.jl"),
        "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    ),
    "speed_s2": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_speed_s2.jl"),
        "f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd",
    ),
    "speed_s5": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_speed_s5.jl"),
        "7d95c8ad429bd14284eb2500a6c6ab16feed0f1f4e3df4aa971403729328f773",
    ),
    "speed_s6": (
        Path("frozen/daria_speed_02/current_routemap/joint_cbz_temporal_speed_s6.jl"),
        "75343b944a9bad45200767919cac348b4ab2cbca39a36a89534fe64dc8ef02d7",
    ),
    "parity_polytope": (
        Path("frozen/daria_speed_02/jade_red12/joint_parity_admm.jl"),
        "6abad6f921e08ba5fbd8507f19d7004bbfc316ab3cff336718bf31505869573b",
    ),
}

EXECUTION_FILES = {
    "plan_builder": Path("scripts/build_daria_speed02_matrix_plan.py"),
    "policy_adapter": Path("scripts/daria_speed02_policy.jl"),
    "runner": Path("scripts/run_daria_speed02_matrix.jl"),
    "controller": Path("scripts/daria_speed02_matrix_controller.py"),
    "launcher": Path("scripts/launch_daria_speed02_matrix.sh"),
    "experiment_card": Path(
        "experiments/DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-001.md"
    ),
}

DEPENDENCY_LOCK_HEADER = ("category", "identity", "path", "sha256")
EXPECTED_DEPENDENCY_CATEGORIES = {
    "execution_source": len(EXECUTION_FILES),
    "frozen_numerical_source": len(FROZEN_SOURCE_FILES),
    "vendor_facade": 1,
    "source_archive": EXPECTED_SOURCE_ARCHIVE_FILE_COUNT,
    "source_archive_manifest": 1,
    "environment": 2,
    "jadejcade_runtime_source": EXPECTED_JADEJCADE_RUNTIME_FILES,
    "sonique_runtime_source": EXPECTED_SONIQUE_RUNTIME_FILES,
    "configuration": len(CONFIGURATIONS),
    "capture": len(CAPTURES),
    "baseline_packet_artifact": 24 * 4 + 12 * 3,
}
DEPENDENCY_LOCK_ENTRIES = sum(EXPECTED_DEPENDENCY_CATEGORIES.values())

REQUIRED_BASELINE_COLUMNS = {
    "capture",
    "hydrophone",
    "frame",
    "snr_db",
    "receiver",
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
}
IDENTITY_HASH_FIELDS = (
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
)
OPTIONAL_SIGNAL_HASH_FIELDS = (
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)


class PlanError(RuntimeError):
    """A fail-closed plan construction error."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise PlanError(message)


def ordinary_file(path: Path) -> None:
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode), f"not an ordinary file: {path}")


def ordinary_directory(path: Path) -> None:
    info = path.lstat()
    require(stat.S_ISDIR(info.st_mode), f"not an ordinary directory: {path}")


def sha_file(path: Path) -> str:
    ordinary_file(path)
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def git_head(repository: Path) -> str:
    result = subprocess.run(
        ["git", "-C", str(repository), "rev-parse", "HEAD"],
        check=False,
        capture_output=True,
        text=True,
        timeout=30,
    )
    require(result.returncode == 0, f"cannot resolve Git head: {repository}")
    return result.stdout.strip()


def git_status_sha256(repository: Path) -> str:
    result = subprocess.run(
        [
            "git", "-C", str(repository), "status", "--porcelain=v1", "-z",
            "--untracked-files=all",
        ],
        check=False,
        capture_output=True,
        timeout=30,
    )
    require(result.returncode == 0,
            f"cannot resolve Git status: {repository}")
    return hashlib.sha256(result.stdout).hexdigest()


def require_clean_git(repository: Path, label: str) -> None:
    result = subprocess.run(
        [
            "git", "-C", str(repository), "status", "--porcelain=v1", "-z",
            "--untracked-files=all",
        ],
        check=False,
        capture_output=True,
        timeout=30,
    )
    require(result.returncode == 0,
            f"cannot resolve {label} Git status: {repository}")
    require(not result.stdout, f"{label} checkout is dirty: {repository}")


def require_tracked_git_clean(repository: Path, label: str) -> None:
    for arguments, description in (
        (("diff", "--quiet", "--no-ext-diff", "--"), "working tree"),
        (("diff", "--cached", "--quiet", "--no-ext-diff", "--"), "index"),
    ):
        result = subprocess.run(
            ["git", "-C", str(repository), *arguments],
            check=False,
            capture_output=True,
            timeout=30,
        )
        require(result.returncode in (0, 1),
                f"cannot inspect tracked {label} {description}")
        require(result.returncode == 0,
                f"tracked {label} {description} is dirty")


def regular_files(root: Path) -> list[Path]:
    ordinary_directory(root)
    files: list[Path] = []
    for directory, directories, names in os.walk(root, followlinks=False):
        parent = Path(directory)
        for name in directories:
            path = parent / name
            require(not path.is_symlink(),
                    f"source closure contains a directory symlink: {path}")
        for name in names:
            path = parent / name
            info = path.lstat()
            require(stat.S_ISREG(info.st_mode) and not path.is_symlink(),
                    f"source closure contains a non-regular file: {path}")
            files.append(path)
    return sorted(files)


def canonical_set_sha256(
    records: list[tuple[str, Path, str]],
) -> str:
    payload = "".join(
        f"{identity}\t{digest}\n"
        for identity, _path, digest in sorted(records)
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def runtime_provenance(
    harness_root: Path,
) -> tuple[dict[str, Any], dict[str, list[tuple[str, Path, str]]]]:
    project = harness_root / "Project.toml"
    environment_manifest = harness_root / "Manifest.toml"
    require(sha_file(project) == EXPECTED_ENVIRONMENT_PROJECT_SHA256,
            "execution Project.toml changed")
    require(sha_file(environment_manifest)
            == EXPECTED_ENVIRONMENT_MANIFEST_SHA256,
            "execution Manifest.toml changed")

    stage = SOURCE_ARCHIVE_STAGE.resolve()
    stage_manifest_path = stage / "manifest.toml"
    require(sha_file(stage_manifest_path)
            == EXPECTED_SOURCE_ARCHIVE_MANIFEST_SHA256,
            "frozen source-archive manifest changed")
    stage_manifest = read_toml(stage_manifest_path)
    require(
        stage_manifest.get("source_archive_sha256")
        == EXPECTED_SOURCE_ARCHIVE_SHA256
        and stage_manifest.get("source_archive_file_count")
        == EXPECTED_SOURCE_ARCHIVE_FILE_COUNT
        and stage_manifest.get("environment_project_sha256")
        == EXPECTED_ENVIRONMENT_PROJECT_SHA256
        and stage_manifest.get("environment_manifest_sha256")
        == EXPECTED_ENVIRONMENT_MANIFEST_SHA256,
        "frozen source-archive manifest identity changed",
    )
    archive_paths = (
        regular_files(stage / "source")
        + regular_files(stage / "runtime" / "JadeJcade")
    )
    archive_records = [
        (path.relative_to(stage).as_posix(), path, sha_file(path))
        for path in archive_paths
    ]
    archive_payload = "".join(
        f"{digest}  {identity}\n"
        for identity, _path, digest in sorted(archive_records)
    )
    require(
        len(archive_records) == EXPECTED_SOURCE_ARCHIVE_FILE_COUNT
        and hashlib.sha256(archive_payload.encode("utf-8")).hexdigest()
        == EXPECTED_SOURCE_ARCHIVE_SHA256,
        "frozen 167-file source archive changed",
    )
    reconstruction = stage / RECONSTRUCTION_RELATIVE
    require(sha_file(reconstruction) == EXPECTED_RECONSTRUCTION_SHA256,
            "frozen receiver reconstruction changed")

    active_manifest = read_toml(environment_manifest)
    jade_entries = active_manifest.get("deps", {}).get("JadeJcade", [])
    require(isinstance(jade_entries, list) and len(jade_entries) == 1,
            "execution Manifest.toml has another JadeJcade dependency shape")
    jade_root = EXPECTED_JADEJCADE_RUNTIME.resolve()
    require(Path(jade_entries[0].get("path", "")).resolve() == jade_root,
            "execution Manifest.toml names another JadeJcade runtime")
    require(git_head(jade_root) == EXPECTED_JADEJCADE_RUNTIME_COMMIT,
            "JadeJcade runtime commit changed")
    require_tracked_git_clean(jade_root, "JadeJcade runtime")
    archived_runtime_root = stage / "runtime" / "JadeJcade"
    jade_records: list[tuple[str, Path, str]] = []
    for archived in regular_files(archived_runtime_root):
        relative = archived.relative_to(archived_runtime_root).as_posix()
        digest = sha_file(archived)
        active = jade_root / relative
        require(sha_file(active) == digest,
                f"JadeJcade runtime source changed: {relative}")
        jade_records.append((relative, active, digest))
    require(
        len(jade_records) == EXPECTED_JADEJCADE_RUNTIME_FILES
        and canonical_set_sha256(jade_records)
        == EXPECTED_JADEJCADE_RUNTIME_SET_SHA256,
        "JadeJcade runtime source set changed",
    )

    sonique_root = EXPECTED_SONIQUE_RUNTIME.resolve()
    require(git_head(sonique_root) == EXPECTED_SONIQUE_RUNTIME_COMMIT,
            "Sonique runtime commit changed")
    require_tracked_git_clean(sonique_root, "Sonique runtime")
    sonique_lock = stage / SONIQUE_RUNTIME_LOCK_RELATIVE
    require(sha_file(sonique_lock) == EXPECTED_SONIQUE_RUNTIME_LOCK_SHA256,
            "frozen Sonique runtime lock changed")
    sonique_records: list[tuple[str, Path, str]] = []
    for line in sonique_lock.read_text(encoding="utf-8").splitlines():
        pieces = line.split("  ", 1)
        require(len(pieces) == 2,
                "frozen Sonique runtime lock contains a malformed line")
        digest, raw_path = pieces
        path = Path(raw_path)
        try:
            relative = path.relative_to(sonique_root).as_posix()
        except ValueError:
            continue
        require(sha_file(path) == digest,
                f"Sonique runtime source changed: {relative}")
        sonique_records.append((relative, path, digest))
    require(
        len(sonique_records) == EXPECTED_SONIQUE_RUNTIME_FILES
        and len({identity for identity, _path, _digest in sonique_records})
        == EXPECTED_SONIQUE_RUNTIME_FILES
        and canonical_set_sha256(sonique_records)
        == EXPECTED_SONIQUE_RUNTIME_SET_SHA256,
        "Sonique runtime source set changed",
    )

    groups = {
        "source_archive": archive_records,
        "source_archive_manifest": [(
            "timing-48/manifest.toml", stage_manifest_path,
            EXPECTED_SOURCE_ARCHIVE_MANIFEST_SHA256,
        )],
        "environment": [
            ("Project.toml", project, EXPECTED_ENVIRONMENT_PROJECT_SHA256),
            ("Manifest.toml", environment_manifest,
             EXPECTED_ENVIRONMENT_MANIFEST_SHA256),
        ],
        "jadejcade_runtime_source": jade_records,
        "sonique_runtime_source": sonique_records,
    }
    fields: dict[str, Any] = {
        "environment_project_path": str(project.resolve()),
        "environment_project_sha256": EXPECTED_ENVIRONMENT_PROJECT_SHA256,
        "environment_manifest_path": str(environment_manifest.resolve()),
        "environment_manifest_sha256": EXPECTED_ENVIRONMENT_MANIFEST_SHA256,
        "source_archive_stage": str(stage),
        "source_archive_sha256": EXPECTED_SOURCE_ARCHIVE_SHA256,
        "source_archive_file_count": EXPECTED_SOURCE_ARCHIVE_FILE_COUNT,
        "source_archive_manifest_path": str(stage_manifest_path.resolve()),
        "source_archive_manifest_sha256":
            EXPECTED_SOURCE_ARCHIVE_MANIFEST_SHA256,
        "reconstruction_runner_path": str(reconstruction.resolve()),
        "reconstruction_runner_sha256": EXPECTED_RECONSTRUCTION_SHA256,
        "jadejcade_runtime_repository": str(jade_root),
        "jadejcade_runtime_commit": EXPECTED_JADEJCADE_RUNTIME_COMMIT,
        "jadejcade_runtime_tracked_clean": True,
        "jadejcade_runtime_file_count": EXPECTED_JADEJCADE_RUNTIME_FILES,
        "jadejcade_runtime_set_sha256":
            EXPECTED_JADEJCADE_RUNTIME_SET_SHA256,
        "sonique_runtime_repository": str(sonique_root),
        "sonique_runtime_commit": EXPECTED_SONIQUE_RUNTIME_COMMIT,
        "sonique_runtime_tracked_clean": True,
        "sonique_runtime_file_count": EXPECTED_SONIQUE_RUNTIME_FILES,
        "sonique_runtime_set_sha256": EXPECTED_SONIQUE_RUNTIME_SET_SHA256,
        "sonique_runtime_lock_path": str(sonique_lock.resolve()),
        "sonique_runtime_lock_sha256": EXPECTED_SONIQUE_RUNTIME_LOCK_SHA256,
    }
    return fields, groups


def read_json(path: Path) -> dict[str, Any]:
    ordinary_file(path)
    with path.open("r", encoding="utf-8") as stream:
        value = json.load(stream)
    require(isinstance(value, dict), f"JSON root is not an object: {path}")
    return value


def read_toml(path: Path) -> dict[str, Any]:
    ordinary_file(path)
    with path.open("rb") as stream:
        value = tomllib.load(stream)
    require(isinstance(value, dict), f"TOML root is not a table: {path}")
    return value


def expected_curve_ids() -> list[str]:
    return [
        f"{configuration}-red{capture}-h{hydrophone}"
        for capture in CAPTURES
        for hydrophone in HYDROPHONES
        for configuration in CONFIGURATIONS
    ]


def _packet_file_for_hash_key(key: str) -> str:
    suffix = "_sha256"
    require(key.endswith(suffix), f"invalid baseline hash key: {key}")
    return key[: -len(suffix)]


def verify_configuration_files(config_root: Path) -> list[dict[str, Any]]:
    ordinary_directory(config_root)
    records: list[dict[str, Any]] = []
    for configuration in CONFIGURATIONS:
        expected = EXPECTED_CONFIGS[configuration]
        path = config_root / str(expected["file"])
        require(sha_file(path) == expected["sha256"],
                f"configuration digest changed: {configuration}")
        config = read_toml(path)
        campaign = config.get("campaign")
        modem = config.get("modem")
        require(isinstance(campaign, dict) and isinstance(modem, dict),
                f"configuration tables are missing: {configuration}")
        require(
            modem.get("nc") == 2048
            and modem.get("ldpc_k") == 3060
            and modem.get("ldpc_n") == 12240
            and modem.get("ldpc_method") == "frame_sparse"
            and modem.get("ldpc_seed") == 169_616_412,
            f"code identity changed: {configuration}",
        )
        require(campaign.get("payload_bits") == expected["payload_bits"],
                f"payload size changed: {configuration}")
        observed_fraction = float(campaign.get("pilot_fraction", -1.0))
        require(observed_fraction == expected["pilot_fraction"],
                f"pilot fraction changed: {configuration}")
        records.append({
            "configuration": configuration,
            "path": str(path.resolve()),
            "sha256": expected["sha256"],
            "pilot_fraction": observed_fraction,
            "payload_bits": expected["payload_bits"],
            "known_coordinates": expected["known_coordinates"],
            "pilot_tones": expected["pilot_tones"],
        })
    return records


def verify_capture_files(data_root: Path) -> list[dict[str, Any]]:
    ordinary_directory(data_root)
    records: list[dict[str, Any]] = []
    for capture in CAPTURES:
        path = data_root / f"red_{capture}.mat"
        observed = sha_file(path)
        require(observed == EXPECTED_CAPTURES[capture],
                f"Red capture digest changed: {capture}")
        records.append({
            "capture": capture,
            "path": str(path.resolve()),
            "sha256": observed,
            "bytes": path.stat().st_size,
        })
    return records


def verify_source_files(harness_root: Path) -> dict[str, Any]:
    ordinary_directory(harness_root)
    require(git_head(harness_root) == EXPECTED_HARNESS_COMMIT,
            "harness base commit changed")
    require_tracked_git_clean(harness_root, "harness")
    status_sha256 = git_status_sha256(harness_root)

    vendor_root = harness_root / "vendor" / "CAJODE"
    ordinary_directory(vendor_root)
    require(git_head(vendor_root) == EXPECTED_VENDOR_COMMIT,
            "vendor CAJODE commit changed")
    require_tracked_git_clean(vendor_root, "vendor CAJODE")
    require_clean_git(vendor_root, "vendor CAJODE")
    vendor_facade = vendor_root / "src" / "CAJODE.jl"
    require(sha_file(vendor_facade) == EXPECTED_VENDOR_FACADE_SHA256,
            "vendor CAJODE facade changed")

    source: dict[str, Any] = {
        "harness_repository": str(harness_root.resolve()),
        "harness_commit": EXPECTED_HARNESS_COMMIT,
        "source_status_sha256": status_sha256,
    }
    for label, relative in EXECUTION_FILES.items():
        path = harness_root / relative
        source[f"{label}_path"] = str(path.resolve())
        source[f"{label}_sha256"] = sha_file(path)

    source.update({
        "vendor_repository": str(vendor_root.resolve()),
        "vendor_commit": EXPECTED_VENDOR_COMMIT,
        "vendor_facade_path": str(vendor_facade.resolve()),
        "vendor_facade_sha256": EXPECTED_VENDOR_FACADE_SHA256,
    })
    for label, (relative, expected_sha256) in FROZEN_SOURCE_FILES.items():
        path = harness_root / relative
        require(sha_file(path) == expected_sha256,
                f"frozen DARIA-SPEED-02 source changed: {label}")
        source[f"{label}_path"] = str(path.resolve())
        source[f"{label}_sha256"] = expected_sha256
    runtime_fields, _runtime_groups = runtime_provenance(harness_root)
    source.update(runtime_fields)
    require(git_status_sha256(harness_root) == status_sha256,
            "source checkout changed during authentication")
    canonical = json.dumps(source, sort_keys=True, separators=(",", ":"))
    source["record_sha256"] = hashlib.sha256(canonical.encode()).hexdigest()
    expected_keys = {
        "harness_repository", "harness_commit", "source_status_sha256",
        "vendor_repository", "vendor_commit", "vendor_facade_path",
        "vendor_facade_sha256", "record_sha256",
    }
    for label in EXECUTION_FILES:
        expected_keys.update((f"{label}_path", f"{label}_sha256"))
    for label in FROZEN_SOURCE_FILES:
        expected_keys.update((f"{label}_path", f"{label}_sha256"))
    expected_keys.update(runtime_fields)
    require(set(source) == expected_keys, "source record schema changed")
    return source


def build_dependency_lock(
    source: dict[str, Any],
    configurations: list[dict[str, Any]],
    captures: list[dict[str, Any]],
    jobs: list[dict[str, Any]],
    temporary_packet_root: Path,
    final_run_root: Path,
) -> tuple[str, int]:
    rows: list[tuple[str, str, str, str]] = []

    def add(category: str, identity: str, recorded_path: Path,
            actual_path: Path, digest: str) -> None:
        values = (category, identity, str(recorded_path), digest)
        require(all("\t" not in value and "\n" not in value
                    and "\r" not in value for value in values),
                f"dependency-lock value is not TSV-safe: {identity}")
        require(recorded_path.is_absolute(),
                f"dependency path is not absolute: {identity}")
        require(len(digest) == 64
                and all(character in "0123456789abcdef"
                        for character in digest),
                f"dependency digest is invalid: {identity}")
        require(sha_file(actual_path) == digest,
                f"dependency changed while locking: {identity}")
        rows.append(values)

    for label in EXECUTION_FILES:
        path = Path(source[f"{label}_path"])
        add("execution_source", label, path, path,
            source[f"{label}_sha256"])
    for label in FROZEN_SOURCE_FILES:
        path = Path(source[f"{label}_path"])
        add("frozen_numerical_source", label, path, path,
            source[f"{label}_sha256"])
    vendor_facade = Path(source["vendor_facade_path"])
    add("vendor_facade", "CAJODE.jl", vendor_facade, vendor_facade,
        source["vendor_facade_sha256"])
    runtime_fields, runtime_groups = runtime_provenance(
        Path(source["harness_repository"])
    )
    require(all(source.get(key) == value
                for key, value in runtime_fields.items()),
            "runtime provenance changed before dependency locking")
    for category, records in runtime_groups.items():
        for identity, path, digest in records:
            add(category, identity, path, path, digest)
    for record in configurations:
        path = Path(record["path"])
        add("configuration", record["configuration"], path, path,
            record["sha256"])
    for record in captures:
        path = Path(record["path"])
        add("capture", f"red{record['capture']}", path, path,
            record["sha256"])
    for job in jobs:
        curve_id = job["curve_id"]
        for hash_key, digest in sorted(job["baseline_hashes"].items()):
            filename = _packet_file_for_hash_key(hash_key)
            recorded = (
                final_run_root / "plan" / "baseline_packets" / curve_id
                / filename
            )
            actual = temporary_packet_root / curve_id / filename
            add("baseline_packet_artifact", f"{curve_id}/{filename}",
                recorded, actual, digest)

    rows.sort(key=lambda row: (row[0], row[1]))
    require(len(rows) == DEPENDENCY_LOCK_ENTRIES,
            "dependency-lock entry count changed")
    require(len({(row[0], row[1]) for row in rows}) == len(rows),
            "dependency-lock identity is duplicated")
    observed_categories = {
        category: sum(row[0] == category for row in rows)
        for category in EXPECTED_DEPENDENCY_CATEGORIES
    }
    require(observed_categories == EXPECTED_DEPENDENCY_CATEGORIES,
            "dependency-lock category population changed")
    lines = ["\t".join(DEPENDENCY_LOCK_HEADER)]
    lines.extend("\t".join(row) for row in rows)
    return "\n".join(lines) + "\n", len(rows)


def validate_dependency_lock(path: Path, expected_sha256: str,
                             expected_entries: int,
                             verify_files: bool) -> None:
    require(sha_file(path) == expected_sha256,
            "dependency-lock digest changed")
    with path.open("r", encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        require(tuple(reader.fieldnames or ()) == DEPENDENCY_LOCK_HEADER,
                "dependency-lock header changed")
        rows = list(reader)
    require(len(rows) == expected_entries == DEPENDENCY_LOCK_ENTRIES,
            "dependency-lock entry count changed")
    require(rows == sorted(rows, key=lambda row: (
        row["category"], row["identity"]
    )), "dependency-lock order changed")
    require(len({(row["category"], row["identity"]) for row in rows})
            == len(rows), "dependency-lock identity is duplicated")
    observed_categories = {
        category: sum(row["category"] == category for row in rows)
        for category in EXPECTED_DEPENDENCY_CATEGORIES
    }
    require(observed_categories == EXPECTED_DEPENDENCY_CATEGORIES,
            "dependency-lock category population changed")
    if verify_files:
        for row in rows:
            dependency = Path(row["path"])
            require(dependency.is_absolute(),
                    f"dependency path is not absolute: {row['identity']}")
            require(sha_file(dependency) == row["sha256"],
                    f"locked dependency changed: {row['identity']}")


def _validate_packet_manifest(manifest: dict[str, Any], job: dict[str, Any],
                              compact: bool) -> None:
    matrix = manifest.get("matrix")
    require(isinstance(matrix, dict),
            f"baseline matrix missing: {job['curve_id']}")
    require(
        matrix.get("capture") == job["capture"]
        and matrix.get("hydrophone") == job["hydrophone"]
        and matrix.get("receivers") == ["standard", "partial_fft"],
        f"baseline selector changed: {job['curve_id']}",
    )
    if compact:
        require(
            manifest.get("scope") == "standard_partial_fft_only"
            and isinstance(manifest.get("source_reference"), str)
            and matrix.get("configuration") == job["configuration"],
            f"compact baseline provenance changed: {job['curve_id']}",
        )
    else:
        environment = manifest.get("environment")
        command = manifest.get("command")
        require(
            isinstance(environment, dict)
            and environment.get("kernel") == "Linux"
            and environment.get("machine") == "x86_64-linux-gnu",
            f"Linux baseline environment changed: {job['curve_id']}",
        )
        require(
            isinstance(command, list)
            and len(command) >= 5
            and Path(str(command[0]).replace("\\", "/")).name
            == f"{job['configuration']}.toml"
            and matrix.get("frame_indices") == list(FRAMES)
            and matrix.get("snr_db") == list(SNR_DB)
            and matrix.get("frame_rows") == 1504,
            f"full baseline selector changed: {job['curve_id']}",
        )


def _validate_packet_rows(path: Path, job: dict[str, Any]) -> None:
    ordinary_file(path)
    with path.open("r", encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream)
        require(reader.fieldnames is not None,
                f"baseline CSV has no header: {job['curve_id']}")
        require(REQUIRED_BASELINE_COLUMNS <= set(reader.fieldnames),
                f"baseline CSV schema changed: {job['curve_id']}")
        has_configuration = "configuration" in reader.fieldnames
        rows = list(reader)
    require(len(rows) == 1504,
            f"baseline row count changed: {job['curve_id']}")
    expected_grid = {(frame, snr) for frame in FRAMES for snr in SNR_DB}
    for receiver in ("standard", "partial_fft"):
        selected = [row for row in rows if row["receiver"] == receiver]
        observed_grid = {
            (int(row["frame"]), float(row["snr_db"])) for row in selected
        }
        require(len(selected) == CASES_PER_CURVE and observed_grid == expected_grid,
                f"baseline receiver grid changed: {job['curve_id']}/{receiver}")
        require(all(
            int(row["capture"]) == job["capture"]
            and int(row["hydrophone"]) == job["hydrophone"]
            for row in selected
        ), f"baseline row selector changed: {job['curve_id']}/{receiver}")
        if has_configuration:
            require(all(
                row["configuration"] == job["configuration"]
                for row in selected
            ), f"baseline row configuration changed: {job['curve_id']}/{receiver}")
    for row in rows:
        require(all(len(row[field]) == 64 for field in IDENTITY_HASH_FIELDS),
                f"required identity hash missing: {job['curve_id']}")
        require(all(len(row[field]) in (0, 64)
                    for field in OPTIONAL_SIGNAL_HASH_FIELDS),
                f"optional signal hash malformed: {job['curve_id']}")


def verify_packet(packet: Path, job: dict[str, Any]) -> dict[str, str]:
    ordinary_directory(packet)
    compact = job["baseline_signal_policy"] == "historical_audit"
    expected_files = {"frames.csv", "manifest.json", "completion.json"}
    if not compact:
        expected_files.add("config.toml")
    observed_files = set()
    for child in packet.iterdir():
        ordinary_file(child)
        observed_files.add(child.name)
    require(observed_files == expected_files,
            f"baseline packet file set changed: {job['curve_id']}")
    hashes = job.get("baseline_hashes")
    require(isinstance(hashes, dict),
            f"baseline hashes missing: {job['curve_id']}")
    expected_hash_keys = {f"{name}_sha256" for name in expected_files}
    require(set(hashes) == expected_hash_keys,
            f"baseline hash set changed: {job['curve_id']}")
    normalized: dict[str, str] = {}
    for key in sorted(hashes):
        expected = hashes[key]
        require(isinstance(expected, str) and len(expected) == 64,
                f"invalid baseline digest: {job['curve_id']}/{key}")
        name = _packet_file_for_hash_key(key)
        observed = sha_file(packet / name)
        require(observed == expected,
                f"baseline digest mismatch: {job['curve_id']}/{name}")
        normalized[key] = expected
    completion = read_json(packet / "completion.json")
    require(completion.get("status") == "complete",
            f"baseline packet is not complete: {job['curve_id']}")
    _validate_packet_manifest(
        read_json(packet / "manifest.json"), job, compact
    )
    _validate_packet_rows(packet / "frames.csv", job)
    if not compact:
        expected_config = EXPECTED_CONFIGS[job["configuration"]]["sha256"]
        require(normalized["config.toml_sha256"] == expected_config,
                f"packet configuration changed: {job['curve_id']}")
    return normalized


def authenticate_parent_plan(parent_plan_path: Path) -> tuple[
        dict[str, Any], list[dict[str, Any]], str]:
    require(sha_file(parent_plan_path) == EXPECTED_PARENT_PLAN_SHA256,
            "parent plan digest changed")
    parent = read_toml(parent_plan_path)
    require(
        parent.get("schema_version") == 1
        and parent.get("status") == "planned"
        and parent.get("campaign") == EXPECTED_PARENT_CAMPAIGN
        and parent.get("implementation") == EXPECTED_PARENT_IMPLEMENTATION
        and parent.get("implementation_attempt_id")
        == EXPECTED_PARENT_IMPLEMENTATION_ATTEMPT,
        "parent plan identity changed",
    )
    require(
        parent.get("baseline_source_commit")
        == EXPECTED_BASELINE_SOURCE_COMMIT
        and parent.get("standard_signal_policy") == STANDARD_SIGNAL_POLICY,
        "parent baseline provenance policy changed",
    )
    parent_source = parent.get("source")
    require(isinstance(parent_source, dict), "parent source record is missing")
    require(
        parent_source.get("commit") == EXPECTED_HARNESS_COMMIT
        and parent_source.get("cajode_commit")
        == "486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af"
        and parent_source.get("speed_s3_sha256")
        == "228455661aabb7db5c954d3b1436d2d08efe9d57c122ec98e7d1d8cc70ebaa52",
        "parent source fingerprint changed",
    )
    jobs = parent.get("jobs")
    require(isinstance(jobs, list) and len(jobs) == EXPECTED_PARENT_JOB_COUNT,
            "parent plan job population changed")
    by_id: dict[str, dict[str, Any]] = {}
    for job in jobs:
        require(isinstance(job, dict) and isinstance(job.get("curve_id"), str),
                "parent plan contains a malformed job")
        curve_id = job["curve_id"]
        require(curve_id not in by_id, f"duplicate parent curve: {curve_id}")
        by_id[curve_id] = job
    selected_ids = expected_curve_ids()
    selected: list[dict[str, Any]] = []
    catalog_lines: list[str] = []
    parent_packet_root = parent_plan_path.parent / "baseline_packets"
    ordinary_directory(parent_packet_root)
    for curve_id in selected_ids:
        require(curve_id in by_id, f"parent curve is missing: {curve_id}")
        job = by_id[curve_id]
        configuration = curve_id.split("-red", 1)[0]
        capture = int(curve_id.split("-red", 1)[1].split("-h", 1)[0])
        hydrophone = int(curve_id.rsplit("-h", 1)[1])
        expected_policy = (
            "historical_audit" if hydrophone == 2 else "exact_linux_received"
        )
        require(
            job.get("attempt_id") == "R3-CAJODE-PAPER-R14-FILL-005"
            and job.get("rate") == "1/4"
            and job.get("configuration") == configuration
            and job.get("capture") == capture
            and job.get("hydrophone") == hydrophone
            and job.get("cases") == CASES_PER_CURVE
            and job.get("baseline_signal_policy") == expected_policy,
            f"parent job identity changed: {curve_id}",
        )
        expected_packet = (parent_packet_root / curve_id).resolve()
        raw_packet = job.get("baseline_packet")
        require(isinstance(raw_packet, str) and Path(raw_packet).is_absolute(),
                f"parent packet path is invalid: {curve_id}")
        require(Path(raw_packet).resolve() == expected_packet,
                f"parent packet escaped its plan: {curve_id}")
        hashes = verify_packet(expected_packet, job)
        for name in sorted(hashes):
            catalog_lines.append(f"{curve_id}\t{name}\t{hashes[name]}")
        selected.append(job)
    require(len(selected) == CURVE_COUNT and len(set(selected_ids)) == CURVE_COUNT,
            "selected matrix is not the exact 36-ID Cartesian product")
    catalog_sha256 = hashlib.sha256(
        "\n".join(catalog_lines).encode("utf-8")
    ).hexdigest()
    require(catalog_sha256 == EXPECTED_SUBSET_CATALOG_SHA256,
            "selected packet catalog changed")
    require(sum(job["baseline_signal_policy"] == "exact_linux_received"
                for job in selected) == 24,
            "exact-received packet count changed")
    require(sum(job["baseline_signal_policy"] == "historical_audit"
                for job in selected) == 12,
            "historical-audit packet count changed")
    return parent, selected, catalog_sha256


def copy_packet(source: Path, target: Path, job: dict[str, Any]) -> None:
    target.mkdir(mode=0o700)
    for child in sorted(source.iterdir(), key=lambda item: item.name):
        ordinary_file(child)
        destination = target / child.name
        with child.open("rb") as reader, destination.open("xb") as writer:
            shutil.copyfileobj(reader, writer, 1024 * 1024)
            writer.flush()
            os.fsync(writer.fileno())
        os.chmod(destination, 0o600)
    require(verify_packet(target, job) == dict(job["baseline_hashes"]),
            f"copied packet authentication failed: {job['curve_id']}")


def toml_value(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        require(value == value and abs(value) != float("inf"),
                "nonfinite TOML value")
        return repr(value)
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(toml_value(item) for item in value) + "]"
    raise TypeError(f"unsupported TOML value: {type(value).__name__}")


def append_table(lines: list[str], heading: str,
                 record: dict[str, Any]) -> None:
    lines.append(heading)
    for key, value in record.items():
        lines.append(f"{key} = {toml_value(value)}")
    lines.append("")


def render_manifest(manifest: dict[str, Any]) -> str:
    lines: list[str] = []
    top_order = (
        "schema_version", "status", "campaign", "attempt_id", "attempt_ids",
        "implementation", "implementation_attempt_id", "output_identity",
        "schedule_attempt_id", "rate", "fft_length",
        "ldpc_k", "ldpc_n", "parent_campaign", "parent_plan",
        "parent_plan_sha256", "parent_results_reused", "imported_curves",
        "imported_cases", "planned_curves", "planned_cases",
        "dispatchable_curves", "dispatchable_cases",
        "dispatchable_speed02_curves", "dispatchable_speed02_cases",
        "new_curves", "new_cases", "rate_1_4_curves", "rate_1_4_cases",
        "curve_count", "case_count",
        "cases_per_curve", "captures", "hydrophones", "pilot_labels",
        "frames", "snr_db", "low_snr_threshold_db",
        "low_snr_maximum_updates", "normal_maximum_updates",
        "maximum_updates_ceiling", "strict_acceptance_early_stopping",
        "stopping_policy_input", "low_snr_cases", "normal_snr_cases",
        "exact_received_input_curves", "historical_signal_audit_curves",
        "baseline_packets_snapshotted", "baseline_catalog_sha256",
        "baseline_source_commit", "standard_signal_policy",
        "dependency_lock", "dependency_lock_sha256",
        "dependency_lock_entries",
        "standard_payload_identity_oracle", "partial_fft_identity_oracle",
        "created_utc",
    )
    for key in top_order:
        lines.append(f"{key} = {toml_value(manifest[key])}")
    lines.append("")
    append_table(lines, "[source]", manifest["source"])
    append_table(lines, "[parent_source]", manifest["parent_source"])
    for record in manifest["configurations"]:
        append_table(lines, "[[configurations]]", record)
    for record in manifest["capture_files"]:
        append_table(lines, "[[capture_files]]", record)
    for job in manifest["jobs"]:
        scalar = {key: value for key, value in job.items()
                  if key != "baseline_hashes"}
        append_table(lines, "[[jobs]]", scalar)
        lines.append("[jobs.baseline_hashes]")
        for key in sorted(job["baseline_hashes"]):
            lines.append(
                f"{json.dumps(key)} = {toml_value(job['baseline_hashes'][key])}"
            )
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def validate_rendered_manifest(path: Path, final_run_root: Path,
                               source_sha256: str) -> None:
    record = read_toml(path)
    jobs = record.get("jobs")
    require(
        record.get("campaign") == CAMPAIGN
        and record.get("attempt_id") == ATTEMPT_ID
        and record.get("attempt_ids") == [ATTEMPT_ID]
        and record.get("implementation") == IMPLEMENTATION
        and record.get("implementation_attempt_id")
        == IMPLEMENTATION_ATTEMPT_ID
        and record.get("output_identity") == OUTPUT_IDENTITY
        and record.get("schedule_attempt_id") == SCHEDULE_ATTEMPT_ID
        and record.get("parent_plan_sha256") == EXPECTED_PARENT_PLAN_SHA256
        and record.get("baseline_catalog_sha256")
        == EXPECTED_SUBSET_CATALOG_SHA256
        and record.get("imported_curves") == 0
        and record.get("imported_cases") == 0
        and record.get("planned_curves") == CURVE_COUNT
        and record.get("planned_cases") == CASE_COUNT
        and record.get("dispatchable_curves") == CURVE_COUNT
        and record.get("dispatchable_cases") == CASE_COUNT
        and record.get("dispatchable_speed02_curves") == CURVE_COUNT
        and record.get("dispatchable_speed02_cases") == CASE_COUNT
        and record.get("new_curves") == CURVE_COUNT
        and record.get("new_cases") == CASE_COUNT
        and record.get("rate_1_4_curves") == CURVE_COUNT
        and record.get("rate_1_4_cases") == CASE_COUNT
        and record.get("curve_count") == CURVE_COUNT
        and record.get("case_count") == CASE_COUNT
        and record.get("exact_received_input_curves") == 24
        and record.get("historical_signal_audit_curves") == 12
        and record.get("baseline_source_commit")
        == EXPECTED_BASELINE_SOURCE_COMMIT
        and record.get("standard_signal_policy") == STANDARD_SIGNAL_POLICY
        and record.get("dependency_lock_entries")
        == DEPENDENCY_LOCK_ENTRIES,
        "rendered plan summary changed",
    )
    require(isinstance(jobs, list) and len(jobs) == CURVE_COUNT,
            "rendered plan job count changed")
    require([job["curve_id"] for job in jobs] == expected_curve_ids(),
            "rendered plan job order changed")
    require(all(
        Path(job["baseline_packet"]).parent
        == final_run_root / "plan" / "baseline_packets"
        for job in jobs
    ), "rendered packet destination changed")
    require(record["source"]["record_sha256"] == source_sha256,
            "rendered source binding changed")
    dependency_lock = Path(record["dependency_lock"])
    require(dependency_lock == final_run_root / "plan" / "dependency-lock.tsv",
            "rendered dependency-lock path changed")
    lock_path = path.parent / "dependency-lock.tsv"
    validate_dependency_lock(
        lock_path, record["dependency_lock_sha256"],
        record["dependency_lock_entries"],
        verify_files=path == dependency_lock.parent / "manifest.toml",
    )


def build_plan(args: argparse.Namespace) -> Path:
    builder_path = Path(__file__)
    harness_root = builder_path.resolve().parents[1]
    parent_plan_path = args.parent_plan.expanduser().resolve()
    config_root = args.config_root.expanduser().resolve()
    data_root = args.data_root.expanduser().resolve()
    run_root = args.run_root.expanduser().absolute()
    require(run_root.is_absolute(), "run root must be absolute")
    require(run_root.name not in ("", ".", ".."), "unsafe run root")
    require(not run_root.exists() and not run_root.is_symlink(),
            f"refusing to overwrite run root: {run_root}")
    ordinary_directory(run_root.parent)

    builder_sha256 = sha_file(builder_path)
    parent, selected, catalog_sha256 = authenticate_parent_plan(
        parent_plan_path
    )
    configurations = verify_configuration_files(config_root)
    captures = verify_capture_files(data_root)
    source = verify_source_files(harness_root)
    require(source["plan_builder_sha256"] == builder_sha256,
            "plan builder changed during authentication")

    temporary = Path(tempfile.mkdtemp(
        prefix=f".{run_root.name}.building-", dir=run_root.parent
    ))
    try:
        plan_directory = temporary / "plan"
        packet_root = plan_directory / "baseline_packets"
        plan_directory.mkdir(mode=0o700)
        packet_root.mkdir(mode=0o700)
        jobs: list[dict[str, Any]] = []
        for parent_job in selected:
            curve_id = parent_job["curve_id"]
            source_packet = Path(parent_job["baseline_packet"]).resolve()
            temporary_packet = packet_root / curve_id
            copy_packet(source_packet, temporary_packet, parent_job)
            jobs.append({
                "attempt_id": ATTEMPT_ID,
                "rate": "1/4",
                "configuration": parent_job["configuration"],
                "capture": parent_job["capture"],
                "hydrophone": parent_job["hydrophone"],
                "curve_id": curve_id,
                "cases": CASES_PER_CURVE,
                "baseline_packet": str(
                    run_root / "plan" / "baseline_packets" / curve_id
                ),
                "baseline_parent_packet": str(source_packet),
                "baseline_live_source": parent_job["baseline_live_source"],
                "baseline_signal_policy": parent_job["baseline_signal_policy"],
                "parent_attempt_id": parent_job["attempt_id"],
                "baseline_hashes": dict(parent_job["baseline_hashes"]),
            })

        dependency_lock_content, dependency_lock_entries = (
            build_dependency_lock(
                source, configurations, captures, jobs, packet_root, run_root
            )
        )
        dependency_lock_path = plan_directory / "dependency-lock.tsv"
        with dependency_lock_path.open(
                "x", encoding="utf-8", newline="\n") as stream:
            stream.write(dependency_lock_content)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(dependency_lock_path, 0o600)
        dependency_lock_sha256 = sha_file(dependency_lock_path)
        validate_dependency_lock(
            dependency_lock_path, dependency_lock_sha256,
            dependency_lock_entries, verify_files=False,
        )

        manifest: dict[str, Any] = {
            "schema_version": 1,
            "status": "planned",
            "campaign": CAMPAIGN,
            "attempt_id": ATTEMPT_ID,
            "attempt_ids": [ATTEMPT_ID],
            "implementation": IMPLEMENTATION,
            "implementation_attempt_id": IMPLEMENTATION_ATTEMPT_ID,
            "output_identity": OUTPUT_IDENTITY,
            "schedule_attempt_id": SCHEDULE_ATTEMPT_ID,
            "rate": "1/4",
            "fft_length": 2048,
            "ldpc_k": 3060,
            "ldpc_n": 12240,
            "parent_campaign": EXPECTED_PARENT_CAMPAIGN,
            "parent_plan": str(parent_plan_path),
            "parent_plan_sha256": EXPECTED_PARENT_PLAN_SHA256,
            "parent_results_reused": False,
            "imported_curves": 0,
            "imported_cases": 0,
            "planned_curves": CURVE_COUNT,
            "planned_cases": CASE_COUNT,
            "dispatchable_curves": CURVE_COUNT,
            "dispatchable_cases": CASE_COUNT,
            "dispatchable_speed02_curves": CURVE_COUNT,
            "dispatchable_speed02_cases": CASE_COUNT,
            "new_curves": CURVE_COUNT,
            "new_cases": CASE_COUNT,
            "rate_1_4_curves": CURVE_COUNT,
            "rate_1_4_cases": CASE_COUNT,
            "curve_count": CURVE_COUNT,
            "case_count": CASE_COUNT,
            "cases_per_curve": CASES_PER_CURVE,
            "captures": list(CAPTURES),
            "hydrophones": list(HYDROPHONES),
            "pilot_labels": list(PILOT_LABELS),
            "frames": list(FRAMES),
            "snr_db": list(SNR_DB),
            "low_snr_threshold_db": 2.0,
            "low_snr_maximum_updates": 10,
            "normal_maximum_updates": 50,
            "maximum_updates_ceiling": 50,
            "strict_acceptance_early_stopping": True,
            "stopping_policy_input": "specified_snr_db",
            "low_snr_cases": LOW_SNR_CASES,
            "normal_snr_cases": NORMAL_SNR_CASES,
            "exact_received_input_curves": 24,
            "historical_signal_audit_curves": 12,
            "baseline_packets_snapshotted": True,
            "baseline_catalog_sha256": catalog_sha256,
            "baseline_source_commit": EXPECTED_BASELINE_SOURCE_COMMIT,
            "standard_signal_policy": STANDARD_SIGNAL_POLICY,
            "dependency_lock": str(
                run_root / "plan" / "dependency-lock.tsv"
            ),
            "dependency_lock_sha256": dependency_lock_sha256,
            "dependency_lock_entries": dependency_lock_entries,
            "standard_payload_identity_oracle": True,
            "partial_fft_identity_oracle": False,
            "created_utc": datetime.now(timezone.utc).isoformat(),
            "source": source,
            "parent_source": dict(parent["source"]),
            "configurations": configurations,
            "capture_files": captures,
            "jobs": jobs,
        }
        manifest_path = plan_directory / "manifest.toml"
        rendered = render_manifest(manifest)
        with manifest_path.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(rendered)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(manifest_path, 0o600)
        validate_rendered_manifest(
            manifest_path, run_root, source["record_sha256"]
        )
        require(sha_file(builder_path) == builder_sha256,
                "plan builder changed during construction")
        require(verify_source_files(harness_root) == source,
                "execution source changed during plan construction")
        fsync_directory(packet_root)
        fsync_directory(plan_directory)
        fsync_directory(temporary)
        os.replace(temporary, run_root)
        fsync_directory(run_root.parent)
        final_manifest = run_root / "plan" / "manifest.toml"
        validate_rendered_manifest(
            final_manifest, run_root, source["record_sha256"]
        )
        final = read_toml(final_manifest)
        for job in final["jobs"]:
            verify_packet(Path(job["baseline_packet"]), job)
        print(
            "DARIA-SPEED02-MATRIX-PLAN-COMPLETE "
            f"{final_manifest} sha256={sha_file(final_manifest)} "
            f"curves={CURVE_COUNT} cases={CASE_COUNT} imports=0"
        )
        return final_manifest
    except BaseException:
        if temporary.exists() and temporary.parent == run_root.parent:
            shutil.rmtree(temporary)
        raise


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-root", type=Path, default=DEFAULT_RUN_ROOT)
    parser.add_argument("--parent-plan", type=Path, default=DEFAULT_PARENT_PLAN)
    parser.add_argument("--config-root", type=Path, default=DEFAULT_CONFIG_ROOT)
    parser.add_argument("--data-root", type=Path, default=DEFAULT_DATA_ROOT)
    return parser.parse_args()


def main() -> int:
    build_plan(parse_args())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
