#!/usr/bin/env python3
"""Validate and analyze the registered check-local persistence split.

This program is a post-score consumer.  It refuses to analyze a run unless
the candidate commit, scorer receipt, frozen-input receipt, artifact hashes,
complete paired population, and deterministic scientific replay all pass.

Usage
-----
    python analyze_persistence_split.py RUN_ROOT

``RUN_ROOT`` must contain ``scored_frames.csv``, ``scorer_receipt.toml``,
``candidate_commit.toml``, ``frozen_manifest.toml``, ``input_freeze.csv``,
``candidate_inputs.bin``, and the committed ``candidate/`` artifacts.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import shutil
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable, Sequence

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 environment used by this repository.
    import tomli as tomllib

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd


ATTEMPT_ID = "RQ3-CHECK-LOCAL-PERSISTENCE-SPLIT-AWGN-001"
MEASURED_ARMS = ("Z0L0", "Z0L1", "Z1L1")
STRUCTURAL_ALIAS = {"Z1L0": "Z0L0"}
SNRS = (1.25, 1.5)
FRAMES = tuple(range(225, 425))
ROWS_PER_ARM = len(SNRS) * len(FRAMES)
EXPECTED_ROWS = len(MEASURED_ARMS) * ROWS_PER_ARM
INFORMATION_BITS = 5_100
CODED_BITS = 10_200
UPDATES = 100
GRAPH_SHA256 = "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
SCHEDULE_SHA256 = "8b18d95d1161cf3da6892801b9e5f1da7747cfd40034dba7cf24b6fb2ecc8e8f"
BOOTSTRAP_REPLICATES = 10_000
BOOTSTRAP_SEED = 2_026_111_101

SCRIPT_PATH = Path(__file__).resolve()
EXPERIMENT_ROOT = SCRIPT_PATH.parent
REPO_ROOT = SCRIPT_PATH.parents[2]
SCHEDULE_PATH = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-trained-parity-admm-awgn-001/train/frozen_schedule.toml"
)

EXPECTED_SOURCE_PATHS = {
    "run_persistence_split.jl": EXPERIMENT_ROOT / "run_persistence_split.jl",
    "persistence_split_solver.jl": EXPERIMENT_ROOT / "persistence_split_solver.jl",
    "test_persistence_split.jl": EXPERIMENT_ROOT / "test_persistence_split.jl",
    "rq3_check_local_persistence_split_awgn_001_card.md": (
        REPO_ROOT / "research" / "rq3_check_local_persistence_split_awgn_001_card.md"
    ),
    "factorial_solver.jl": (
        REPO_ROOT
        / "experiments"
        / "rq3_check_local_factorial_awgn_001"
        / "factorial_solver.jl"
    ),
    "CheckLocalParityAWGN.jl": (
        REPO_ROOT
        / "implementation"
        / "check_local_parity_awgn"
        / "src"
        / "CheckLocalParityAWGN.jl"
    ),
    "frozen_schedule.toml": SCHEDULE_PATH,
}

PAIR_HASH_COLUMNS = ("noise_sha256", "received_sha256", "llr_sha256")
HASH_COLUMNS = (
    "graph_sha256",
    "schedule_sha256",
    *PAIR_HASH_COLUMNS,
    "soft_sha256",
    "replicas_sha256",
    "multipliers_sha256",
    "hard_sha256",
    "trace_sha256",
)
BOOL_COLUMNS = (
    "carry_replica",
    "carry_multiplier",
    "exact_word",
    "parity_valid",
    "wrong_valid_word",
    "replay_equal",
)
INT_COLUMNS = (
    "frame",
    "coded_bit_errors",
    "information_bit_errors",
    "update_count",
    "syndrome_weight",
    "tie_count",
)
FLOAT_COLUMNS = (
    "snr_db",
    "fractionality",
    "primal_rms",
    "soft_parity_distance",
    "replica_parity_distance",
    "multiplier_rms",
    "channel_component",
    "binary_component",
    "primary_seconds",
    "replay_seconds",
)
DIAGNOSTICS = (
    "syndrome_weight",
    "tie_count",
    "fractionality",
    "primal_rms",
    "soft_parity_distance",
    "replica_parity_distance",
    "multiplier_rms",
    "channel_component",
    "binary_component",
)
REQUIRED_COLUMNS = {
    "attempt_id",
    "arm",
    "outcome_class",
    "stop_reason",
    *HASH_COLUMNS,
    *BOOL_COLUMNS,
    *INT_COLUMNS,
    *FLOAT_COLUMNS,
}
ARM_FLAGS = {
    "Z0L0": (False, False),
    "Z0L1": (False, True),
    "Z1L1": (True, True),
}
CONTRASTS = (
    ("multiplier_memory", "Z0L0", "Z0L1"),
    ("additional_replica_memory", "Z0L1", "Z1L1"),
)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def sha256_file(path: Path) -> str:
    require(path.is_file(), f"missing required file: {path}")
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict[str, object]:
    require(path.is_file(), f"missing TOML receipt: {path}")
    with path.open("rb") as handle:
        return tomllib.load(handle)


def parse_bool(value: object, *, label: str) -> bool:
    text = str(value).strip().lower()
    if text == "true":
        return True
    if text == "false":
        return False
    raise ValueError(f"{label} is not a strict boolean: {value!r}")


def quantile(values: Iterable[float], probability: float) -> float:
    array = np.asarray(list(values), dtype=float)
    require(len(array) > 0, "cannot take a quantile of an empty collection")
    return float(np.quantile(array, probability))


def verify_frozen_sources(frozen: dict[str, object]) -> None:
    source_hashes = frozen.get("source_sha256")
    require(isinstance(source_hashes, dict),
            "frozen manifest lacks the source_sha256 table")
    require(set(source_hashes) == set(EXPECTED_SOURCE_PATHS),
            "frozen source set differs from the registered source set")
    for name, path in EXPECTED_SOURCE_PATHS.items():
        require(sha256_file(path) == source_hashes[name],
                f"registered source changed after input freeze: {path}")


def verify_receipts(run_root: Path) -> dict[str, str]:
    """Verify the full commit/score chain before opening the scored table."""

    frozen_path = run_root / "frozen_manifest.toml"
    commit_path = run_root / "candidate_commit.toml"
    scorer_path = run_root / "scorer_receipt.toml"
    input_path = run_root / "input_freeze.csv"
    packet_path = run_root / "candidate_inputs.bin"
    scored_path = run_root / "scored_frames.csv"

    frozen = load_toml(frozen_path)
    commit = load_toml(commit_path)
    scorer = load_toml(scorer_path)
    require(frozen.get("attempt_id") == ATTEMPT_ID,
            "frozen manifest attempt ID differs")
    require(commit.get("attempt_id") == ATTEMPT_ID,
            "candidate commit attempt ID differs")
    require(scorer.get("attempt_id") == ATTEMPT_ID,
            "scorer receipt attempt ID differs")

    require(frozen.get("graph_sha256") == GRAPH_SHA256,
            "frozen graph hash differs")
    require(frozen.get("schedule_sha256") == SCHEDULE_SHA256,
            "frozen schedule hash differs")
    require(set(frozen.get("population_labels", [])) == set(MEASURED_ARMS),
            "frozen population labels differ")
    require(frozen.get("structural_alias") == STRUCTURAL_ALIAS,
            "frozen structural alias differs")
    require([float(value) for value in frozen.get("snr_db", [])] == list(SNRS),
            "frozen SNR grid differs")
    require([int(value) for value in frozen.get("frames", [])] == list(FRAMES),
            "frozen frame range differs")
    verify_frozen_sources(frozen)
    require(sha256_file(input_path) == frozen.get("input_freeze_sha256"),
            "input_freeze.csv changed after freeze")
    require(sha256_file(packet_path) == frozen.get("candidate_inputs_sha256"),
            "candidate_inputs.bin changed after freeze")

    require(commit.get("population_labels") == list(MEASURED_ARMS),
            "candidate commit population order differs")
    require(commit.get("structural_alias") == STRUCTURAL_ALIAS,
            "candidate commit structural alias differs")
    require(int(commit.get("rows_per_arm", -1)) == ROWS_PER_ARM,
            "candidate commit rows_per_arm differs")
    require(commit.get("scientific_trace_only_replay_equality") is True,
            "candidate commit does not certify scientific replay equality")
    require(commit.get("timing_allocation_and_memory_excluded_from_replay_equality")
            is True, "candidate commit replay scope differs")
    require(commit.get("frozen_manifest_sha256") == sha256_file(frozen_path),
            "candidate commit does not bind the frozen manifest")

    artifact_hashes = commit.get("artifact_sha256")
    require(isinstance(artifact_hashes, dict),
            "candidate commit lacks artifact hashes")
    expected_artifacts = {
        *(f"arm_{arm}.csv" for arm in MEASURED_ARMS),
        *(f"arm_{arm}.bits" for arm in MEASURED_ARMS),
        *(f"arm_{arm}.receipt.toml" for arm in MEASURED_ARMS),
    }
    require(set(artifact_hashes) == expected_artifacts,
            "candidate commit artifact set differs")
    candidate_root = run_root / "candidate"
    for name, expected_hash in artifact_hashes.items():
        require(sha256_file(candidate_root / name) == expected_hash,
                f"committed candidate artifact changed: {name}")

    for arm in MEASURED_ARMS:
        receipt = load_toml(candidate_root / f"arm_{arm}.receipt.toml")
        require(receipt.get("attempt_id") == ATTEMPT_ID,
                f"candidate receipt attempt ID differs for {arm}")
        require(receipt.get("arm") == arm,
                f"candidate receipt arm differs for {arm}")
        require(int(receipt.get("rows", -1)) == ROWS_PER_ARM,
                f"candidate receipt row count differs for {arm}")
        require(receipt.get("all_replay_equal") is True,
                f"candidate receipt reports replay failure for {arm}")
        require(receipt.get("csv_sha256") ==
                sha256_file(candidate_root / f"arm_{arm}.csv"),
                f"candidate CSV receipt differs for {arm}")
        require(receipt.get("bits_sha256") ==
                sha256_file(candidate_root / f"arm_{arm}.bits"),
                f"candidate bit-packet receipt differs for {arm}")

    require(scorer.get("candidate_commit_sha256") == sha256_file(commit_path),
            "scorer receipt does not bind the candidate commit")
    require(scorer.get("truth_opened_after_candidate_commit") is True,
            "scorer receipt does not certify post-commit truth opening")
    require(int(scorer.get("scored_rows", -1)) == EXPECTED_ROWS,
            "scorer receipt row count differs")
    require(scorer.get("scored_frames_sha256") == sha256_file(scored_path),
            "scored_frames.csv differs from the scorer receipt")

    return {
        "frozen_manifest_sha256": sha256_file(frozen_path),
        "candidate_commit_sha256": sha256_file(commit_path),
        "scorer_receipt_sha256": sha256_file(scorer_path),
        "input_freeze_sha256": sha256_file(input_path),
        "candidate_inputs_sha256": sha256_file(packet_path),
        "scored_frames_sha256": sha256_file(scored_path),
    }


def load_scored(path: Path) -> pd.DataFrame:
    table = pd.read_csv(path, dtype=str, keep_default_na=False)
    missing = sorted(REQUIRED_COLUMNS - set(table.columns))
    require(not missing, f"scored table lacks required columns: {missing}")
    require(len(table) == EXPECTED_ROWS,
            f"scored table has {len(table)} rows, expected {EXPECTED_ROWS}")

    for column in BOOL_COLUMNS:
        table[column] = [parse_bool(value, label=column) for value in table[column]]
    for column in INT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(np.int64)
    for column in FLOAT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(float)

    require(set(table["attempt_id"]) == {ATTEMPT_ID},
            "scored table attempt ID differs")
    require(set(table["arm"]) == set(MEASURED_ARMS),
            "scored table arm set differs")
    require(set(float(value) for value in table["snr_db"].unique()) == set(SNRS),
            "scored table SNR grid differs")
    require(set(int(value) for value in table["frame"].unique()) == set(FRAMES),
            "scored table frame population differs")
    require(not table.duplicated(["snr_db", "frame", "arm"]).any(),
            "scored table has duplicate (SNR,frame,arm) rows")
    require(np.isfinite(table[list(FLOAT_COLUMNS)].to_numpy(dtype=float)).all(),
            "scored table contains a nonfinite value")
    require((table["primary_seconds"] >= 0).all() and
            (table["replay_seconds"] >= 0).all(),
            "scored table contains a negative runtime")
    require(table["replay_equal"].all(),
            "scored table contains a scientific replay mismatch")
    require((table["update_count"] == UPDATES).all(),
            "scored table does not use the frozen 100-update budget")
    require(set(table["stop_reason"]) == {"update_cap"},
            "scored table contains a data-dependent stop")

    for column in HASH_COLUMNS:
        valid = table[column].str.fullmatch(r"[0-9a-f]{64}", case=False,
                                            na=False)
        require(valid.all(), f"scored table contains an invalid {column}")
    require(set(table["graph_sha256"]) == {GRAPH_SHA256},
            "scored table graph hash differs")
    require(set(table["schedule_sha256"]) == {SCHEDULE_SHA256},
            "scored table schedule hash differs")

    for arm, flags in ARM_FLAGS.items():
        rows = table[table["arm"] == arm]
        actual = set(zip(rows["carry_replica"], rows["carry_multiplier"]))
        require(actual == {flags}, f"{arm} carries the wrong state: {actual}")
        require(len(rows) == ROWS_PER_ARM,
                f"{arm} has {len(rows)} rows, expected {ROWS_PER_ARM}")

    for key, rows in table.groupby(["snr_db", "frame"], sort=True,
                                   observed=True):
        require(len(rows) == len(MEASURED_ARMS) and
                set(rows["arm"]) == set(MEASURED_ARMS),
                f"paired input {key} lacks a complete three-arm set")
        for column in PAIR_HASH_COLUMNS:
            require(rows[column].nunique(dropna=False) == 1,
                    f"paired input {key} differs across arms in {column}")

    require(((table["coded_bit_errors"] >= 0) &
             (table["coded_bit_errors"] <= CODED_BITS)).all(),
            "scored table contains an invalid coded-bit error count")
    require(((table["information_bit_errors"] >= 0) &
             (table["information_bit_errors"] <= INFORMATION_BITS)).all(),
            "scored table contains an invalid information-bit error count")
    require((table["information_bit_errors"] <= table["coded_bit_errors"]).all(),
            "information-bit errors exceed coded-bit errors")
    require((table["exact_word"] == (table["coded_bit_errors"] == 0)).all(),
            "exact-word labels disagree with coded-bit errors")
    require((table["parity_valid"] == (table["syndrome_weight"] == 0)).all(),
            "parity-valid labels disagree with syndrome weight")
    expected_wrong = table["parity_valid"] & ~table["exact_word"]
    require((table["wrong_valid_word"] == expected_wrong).all(),
            "wrong-valid labels are inconsistent")
    require((table["tie_count"] >= 0).all(), "negative tie count")
    allowed_classes = {"exact_word", "wrong_valid_word", "parity_invalid", "tie"}
    require(set(table["outcome_class"]).issubset(allowed_classes),
            "scored table contains an unknown outcome class")
    expected_class = np.where(
        table["tie_count"] > 0,
        "tie",
        np.where(table["exact_word"], "exact_word",
                 np.where(table["wrong_valid_word"], "wrong_valid_word",
                          "parity_invalid")),
    )
    require(np.array_equal(table["outcome_class"].to_numpy(), expected_class),
            "outcome-class labels are inconsistent")

    table["base_outcome_class"] = np.where(
        table["exact_word"], "exact_word",
        np.where(table["wrong_valid_word"], "wrong_valid_word", "parity_invalid"),
    )
    return table.sort_values(["snr_db", "frame", "arm"],
                             kind="stable").reset_index(drop=True)


def validate_input_freeze(path: Path, scored: pd.DataFrame) -> None:
    frozen = pd.read_csv(path, dtype=str, keep_default_na=False)
    required = {"snr_db", "frame", *PAIR_HASH_COLUMNS}
    missing = sorted(required - set(frozen.columns))
    require(not missing, f"input freeze lacks required columns: {missing}")
    frozen["snr_db"] = pd.to_numeric(frozen["snr_db"], errors="raise").astype(float)
    frozen["frame"] = pd.to_numeric(frozen["frame"], errors="raise").astype(np.int64)
    require(len(frozen) == len(SNRS) * len(FRAMES),
            "input freeze row count differs")
    require(not frozen.duplicated(["snr_db", "frame"]).any(),
            "input freeze has duplicate cases")
    measured = scored[["snr_db", "frame", *PAIR_HASH_COLUMNS]].drop_duplicates()
    merged = frozen.merge(measured, on=["snr_db", "frame"], how="outer",
                          suffixes=("_frozen", "_scored"), indicator=True)
    require((merged["_merge"] == "both").all(),
            "input freeze and scored populations differ")
    for column in PAIR_HASH_COLUMNS:
        require((merged[f"{column}_frozen"] == merged[f"{column}_scored"]).all(),
                f"scored inputs differ from the freeze in {column}")


def aggregate_table(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (arm, snr), group in rows.groupby(["arm", "snr_db"], sort=True,
                                           observed=True):
        frames = len(group)
        info_errors = int(group["information_bit_errors"].sum())
        coded_errors = int(group["coded_bit_errors"].sum())
        info_denominator = frames * INFORMATION_BITS
        coded_denominator = frames * CODED_BITS
        records.append({
            "arm": arm,
            "carry_replica": bool(group["carry_replica"].iloc[0]),
            "carry_multiplier": bool(group["carry_multiplier"].iloc[0]),
            "evidence_mode": "measured_population",
            "snr_db": float(snr),
            "frames": frames,
            "exact_recoveries": int(group["exact_word"].sum()),
            "exact_recovery_rate": float(group["exact_word"].mean()),
            "coded_bits": coded_denominator,
            "coded_bit_errors": coded_errors,
            "coded_ber": coded_errors / coded_denominator,
            "information_bits": info_denominator,
            "information_bit_errors": info_errors,
            "information_ber": info_errors / info_denominator,
            "information_ber_plot": (info_errors / info_denominator
                                     if info_errors else 0.5 / info_denominator),
            "zero_error_half_count_marker": 0.5 / info_denominator,
            "parity_valid": int(group["parity_valid"].sum()),
            "wrong_valid_words": int(group["wrong_valid_word"].sum()),
            "parity_invalid_words": int((~group["parity_valid"]).sum()),
            "tie_cases": int((group["tie_count"] > 0).sum()),
            "total_readout_ties": int(group["tie_count"].sum()),
            "median_syndrome_weight": float(group["syndrome_weight"].median()),
            "median_fractionality": float(group["fractionality"].median()),
            "median_primal_rms": float(group["primal_rms"].median()),
            "median_soft_parity_distance": float(
                group["soft_parity_distance"].median()),
            "median_replica_parity_distance": float(
                group["replica_parity_distance"].median()),
            "median_multiplier_rms": float(group["multiplier_rms"].median()),
            "median_primary_seconds": float(group["primary_seconds"].median()),
            "median_replay_seconds": float(group["replay_seconds"].median()),
        })
    output = pd.DataFrame.from_records(records).sort_values(
        ["snr_db", "arm"]).reset_index(drop=True)
    require(len(output) == len(MEASURED_ARMS) * len(SNRS),
            "aggregate table has the wrong number of cells")
    require((output["frames"] == len(FRAMES)).all(),
            "aggregate table contains an incomplete cell")
    return output


def alias_expanded_aggregate(aggregate: pd.DataFrame) -> pd.DataFrame:
    measured = aggregate.copy()
    measured["measured"] = True
    measured["alias_of"] = ""
    measured["identity_scope"] = ""
    source = measured[measured["arm"] == "Z0L0"].copy()
    source["arm"] = "Z1L0"
    source["carry_replica"] = True
    source["measured"] = False
    source["alias_of"] = "Z0L0"
    source["evidence_mode"] = "prospective_analytical_identity"
    source["identity_scope"] = "complete frozen scientific trajectory"
    return pd.concat([measured, source], ignore_index=True).sort_values(
        ["snr_db", "arm"]).reset_index(drop=True)


def failure_table(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (arm, snr), group in rows.groupby(["arm", "snr_db"], sort=True,
                                           observed=True):
        base = group["base_outcome_class"].value_counts()
        scorer = group["outcome_class"].value_counts()
        record = {
            "arm": arm,
            "snr_db": float(snr),
            "frames": len(group),
            "exact_word": int(base.get("exact_word", 0)),
            "wrong_valid_word": int(base.get("wrong_valid_word", 0)),
            "parity_invalid": int(base.get("parity_invalid", 0)),
            "tie_overlay_cases": int((group["tie_count"] > 0).sum()),
            "scorer_exact_word": int(scorer.get("exact_word", 0)),
            "scorer_wrong_valid_word": int(scorer.get("wrong_valid_word", 0)),
            "scorer_parity_invalid": int(scorer.get("parity_invalid", 0)),
            "scorer_tie": int(scorer.get("tie", 0)),
        }
        require(record["exact_word"] + record["wrong_valid_word"] +
                record["parity_invalid"] == record["frames"],
                f"base outcome classes do not partition {arm} at {snr} dB")
        require(record["scorer_exact_word"] + record["scorer_wrong_valid_word"] +
                record["scorer_parity_invalid"] + record["scorer_tie"] ==
                record["frames"],
                f"scorer outcome classes do not partition {arm} at {snr} dB")
        records.append(record)
    return pd.DataFrame.from_records(records).sort_values(
        ["snr_db", "arm"]).reset_index(drop=True)


def diagnostic_table(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (arm, snr), arm_rows in rows.groupby(["arm", "snr_db"], sort=True,
                                              observed=True):
        groups = [("all", arm_rows)]
        groups.extend((name, group) for name, group in arm_rows.groupby(
            "base_outcome_class", sort=True, observed=True))
        for outcome, group in groups:
            for diagnostic in DIAGNOSTICS:
                values = group[diagnostic].to_numpy(dtype=float)
                records.append({
                    "arm": arm,
                    "snr_db": float(snr),
                    "outcome_class": outcome,
                    "diagnostic": diagnostic,
                    "cases": len(values),
                    "mean": float(values.mean()),
                    "q10": quantile(values, 0.10),
                    "q25": quantile(values, 0.25),
                    "median": float(np.median(values)),
                    "q75": quantile(values, 0.75),
                    "q90": quantile(values, 0.90),
                })
    return pd.DataFrame.from_records(records).sort_values(
        ["snr_db", "arm", "outcome_class", "diagnostic"]).reset_index(drop=True)


def runtime_table(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (arm, snr), group in rows.groupby(["arm", "snr_db"], sort=True,
                                           observed=True):
        primary = group["primary_seconds"].to_numpy(dtype=float)
        replay = group["replay_seconds"].to_numpy(dtype=float)
        records.append({
            "arm": arm,
            "snr_db": float(snr),
            "cases": len(group),
            "median_primary_seconds": float(np.median(primary)),
            "q25_primary_seconds": quantile(primary, 0.25),
            "q75_primary_seconds": quantile(primary, 0.75),
            "mean_primary_seconds": float(primary.mean()),
            "median_replay_seconds": float(np.median(replay)),
            "median_seconds_per_1000_information_bits": (
                float(np.median(primary)) * 1000.0 / INFORMATION_BITS),
            "timing_in_scientific_replay_identity": False,
        })
    return pd.DataFrame.from_records(records).sort_values(
        ["snr_db", "arm"]).reset_index(drop=True)


def bootstrap_indices() -> np.ndarray:
    rng = np.random.default_rng(BOOTSTRAP_SEED)
    return rng.integers(0, len(FRAMES),
                        size=(BOOTSTRAP_REPLICATES, len(FRAMES)), endpoint=False)


def paired_contrast_table(rows: pd.DataFrame) -> pd.DataFrame:
    indices = bootstrap_indices()
    records: list[dict[str, object]] = []
    for snr in SNRS:
        snr_rows = rows[np.isclose(rows["snr_db"], snr)]
        pivot = snr_rows.pivot(index="frame", columns="arm",
                              values="exact_word").reindex(
                                  index=FRAMES, columns=MEASURED_ARMS)
        require(not pivot.isna().any().any(),
                f"incomplete exact-word pair matrix at {snr} dB")
        for name, left, right in CONTRASTS:
            left_values = pivot[left].to_numpy(dtype=np.int8)
            right_values = pivot[right].to_numpy(dtype=np.int8)
            differences = right_values - left_values
            boot = differences[indices].mean(axis=1)
            left_only = int(np.sum((left_values == 1) & (right_values == 0)))
            right_only = int(np.sum((left_values == 0) & (right_values == 1)))
            both_success = int(np.sum((left_values == 1) & (right_values == 1)))
            both_failure = int(np.sum((left_values == 0) & (right_values == 0)))
            records.append({
                "contrast": name,
                "left_arm": left,
                "right_arm": right,
                "snr_db": snr,
                "frames": len(FRAMES),
                "left_exact_recoveries": int(left_values.sum()),
                "right_exact_recoveries": int(right_values.sum()),
                "estimate": float(differences.mean()),
                "estimate_percentage_points": float(100.0 * differences.mean()),
                "ci_low": quantile(boot, 0.025),
                "ci_high": quantile(boot, 0.975),
                "ci_low_percentage_points": 100.0 * quantile(boot, 0.025),
                "ci_high_percentage_points": 100.0 * quantile(boot, 0.975),
                "right_only_successes": right_only,
                "left_only_successes": left_only,
                "both_successes": both_success,
                "both_failures": both_failure,
                "net_additional_recoveries": right_only - left_only,
                "discordant_pairs": right_only + left_only,
                "bootstrap_replicates": BOOTSTRAP_REPLICATES,
                "bootstrap_seed": BOOTSTRAP_SEED,
                "bootstrap_unit": "paired physical frame",
                "contrast_direction": f"{right}-{left}",
            })
    output = pd.DataFrame.from_records(records).sort_values(
        ["snr_db", "contrast"]).reset_index(drop=True)
    require(len(output) == len(SNRS) * len(CONTRASTS),
            "paired-contrast table has the wrong number of rows")
    require((output["right_only_successes"] - output["left_only_successes"] ==
             output["net_additional_recoveries"]).all(),
            "discordant-pair arithmetic differs")
    return output


def structural_alias_table() -> pd.DataFrame:
    return pd.DataFrame.from_records([{
        "alias_arm": "Z1L0",
        "source_arm": "Z0L0",
        "evidence_mode": "prospective_analytical_identity",
        "population_run_for_alias": False,
        "equality_scope": "complete frozen scientific trajectory",
        "proof_summary": (
            "with multiplier reset, retained z equals the same exact projection "
            "reconstructed by Z0L0 at the next bit update"
        ),
    }])


def write_csv(table: pd.DataFrame, path: Path) -> None:
    table.to_csv(path, index=False, float_format="%.17g", lineterminator="\n")


def tex_number(value: float, digits: int = 4) -> str:
    if not math.isfinite(value):
        return "--"
    return f"{value:.{digits}g}"


def write_values_tex(path: Path, aggregate: pd.DataFrame,
                     contrasts: pd.DataFrame) -> None:
    arm_names = {
        "Z0L0": "ZZeroLZero",
        "Z0L1": "ZZeroLOne",
        "Z1L1": "ZOneLOne",
        "Z1L0": "ZOneLZero",
    }
    snr_names = {1.25: "OneTwoFive", 1.5: "OneFive"}
    contrast_names = {
        "multiplier_memory": "MultiplierMemory",
        "additional_replica_memory": "AdditionalReplicaMemory",
    }
    lines = [
        "% Auto-generated measured values. Do not edit by hand.",
        r"\newcommand{\PersistenceSplitEvidenceStatus}{Measured}",
        rf"\newcommand{{\PersistenceSplitFramesPerPoint}}{{{len(FRAMES)}}}",
        rf"\newcommand{{\PersistenceSplitBootstrapReplicates}}"
        rf"{{{BOOTSTRAP_REPLICATES:,}}}",
        rf"\newcommand{{\PersistenceSplitBootstrapSeed}}{{{BOOTSTRAP_SEED}}}",
        r"\newcommand{\PersistenceSplitStructuralAlias}"
        r"{$Z1L0\equiv Z0L0$ (prospective analytical identity)}",
    ]
    for row in aggregate.itertuples(index=False):
        arm = arm_names[str(row.arm)]
        snr = snr_names[float(row.snr_db)]
        prefix = rf"\Persistence{arm}S{snr}"
        lines.extend([
            rf"\newcommand{{{prefix}Exact}}{{{int(row.exact_recoveries)}/200}}",
            rf"\newcommand{{{prefix}CodedErrors}}{{{int(row.coded_bit_errors)}}}",
            rf"\newcommand{{{prefix}CodedBER}}{{{tex_number(float(row.coded_ber))}}}",
            rf"\newcommand{{{prefix}InformationErrors}}"
            rf"{{{int(row.information_bit_errors)}}}",
            rf"\newcommand{{{prefix}InformationBER}}"
            rf"{{{tex_number(float(row.information_ber))}}}",
            rf"\newcommand{{{prefix}ParityValid}}{{{int(row.parity_valid)}/200}}",
            rf"\newcommand{{{prefix}TieCases}}{{{int(row.tie_cases)}/200}}",
            rf"\newcommand{{{prefix}MedianSeconds}}"
            rf"{{{tex_number(float(row.median_primary_seconds), 3)}}}",
        ])
    for row in contrasts.itertuples(index=False):
        name = contrast_names[str(row.contrast)]
        snr = snr_names[float(row.snr_db)]
        prefix = rf"\Persistence{name}S{snr}"
        lines.extend([
            rf"\newcommand{{{prefix}Effect}}"
            rf"{{{float(row.estimate_percentage_points):.2f} pp}}",
            rf"\newcommand{{{prefix}CI}}"
            rf"{{[{float(row.ci_low_percentage_points):.2f}, "
            rf"{float(row.ci_high_percentage_points):.2f}] pp}}",
            rf"\newcommand{{{prefix}RightOnly}}"
            rf"{{{int(row.right_only_successes)}}}",
            rf"\newcommand{{{prefix}LeftOnly}}"
            rf"{{{int(row.left_only_successes)}}}",
        ])
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def style_axis(axis: plt.Axes) -> None:
    axis.grid(True, color="#dce3eb", linewidth=0.7, alpha=0.9)
    axis.set_axisbelow(True)
    for spine in axis.spines.values():
        spine.set_color("#64748b")


def plot_summary(aggregate: pd.DataFrame, contrasts: pd.DataFrame,
                 pdf_path: Path, png_path: Path) -> None:
    colors = {"Z0L0": "#64748b", "Z0L1": "#0f766e", "Z1L1": "#9b1c31"}
    labels = {
        "Z0L0": r"$Z0\Lambda0$ (reset both)",
        "Z0L1": r"$Z0\Lambda1$ (carry multiplier)",
        "Z1L1": r"$Z1\Lambda1$ (carry both)",
    }
    figure, axes = plt.subplots(1, 3, figsize=(13.0, 4.25))

    axis = axes[0]
    for arm in MEASURED_ARMS:
        rows = aggregate[aggregate["arm"] == arm].sort_values("snr_db")
        axis.plot(rows["snr_db"], rows["exact_recoveries"], marker="o",
                  linewidth=2.0, markersize=6, color=colors[arm], label=labels[arm])
    axis.set_xticks(SNRS)
    axis.set_ylim(-5, 205)
    axis.set_xlabel(r"$E_s/N_0$ (dB)")
    axis.set_ylabel("Exact transmitted-word recoveries / 200")
    axis.set_title("Recovery under frozen updates")
    axis.legend(frameon=False, fontsize=7, loc="best")
    style_axis(axis)

    axis = axes[1]
    for arm in MEASURED_ARMS:
        rows = aggregate[aggregate["arm"] == arm].sort_values("snr_db")
        axis.plot(rows["snr_db"], rows["information_ber_plot"], marker="o",
                  linewidth=2.0, markersize=6, color=colors[arm], label=labels[arm])
        zero = rows["information_bit_errors"].to_numpy() == 0
        if zero.any():
            axis.scatter(rows.loc[zero, "snr_db"],
                         rows.loc[zero, "information_ber_plot"],
                         facecolors="white", edgecolors=colors[arm], s=44,
                         linewidths=1.3, zorder=5)
    axis.set_yscale("log")
    axis.set_xticks(SNRS)
    axis.set_xlabel(r"$E_s/N_0$ (dB)")
    axis.set_ylabel("Information-bit BER")
    axis.set_title("Summed bit errors")
    style_axis(axis)

    axis = axes[2]
    order = [
        (1.25, "multiplier_memory"),
        (1.25, "additional_replica_memory"),
        (1.5, "multiplier_memory"),
        (1.5, "additional_replica_memory"),
    ]
    lookup = contrasts.set_index(["snr_db", "contrast"])
    selected = [lookup.loc[key] for key in order]
    points = np.asarray([row["estimate_percentage_points"] for row in selected])
    lows = np.asarray([row["ci_low_percentage_points"] for row in selected])
    highs = np.asarray([row["ci_high_percentage_points"] for row in selected])
    y = np.arange(len(order))
    axis.errorbar(points, y, xerr=np.vstack((points - lows, highs - points)),
                  fmt="o", color="#1261a0", ecolor="#1261a0", capsize=3,
                  linewidth=1.5)
    axis.axvline(0, color="#1e293b", linewidth=1)
    axis.set_yticks(y, [
        r"1.25 dB: $Z0\Lambda1-Z0\Lambda0$",
        r"1.25 dB: $Z1\Lambda1-Z0\Lambda1$",
        r"1.50 dB: $Z0\Lambda1-Z0\Lambda0$",
        r"1.50 dB: $Z1\Lambda1-Z0\Lambda1$",
    ])
    axis.invert_yaxis()
    axis.set_xlabel("Paired recovery increment (percentage points)")
    axis.set_title("Which retained state adds recovery?")
    style_axis(axis)

    figure.suptitle(
        "Check-local persistence split: multiplier memory, then replica memory",
        fontsize=13, fontweight="bold")
    figure.text(
        0.5, 0.012,
        r"$Z1\Lambda0\equiv Z0\Lambda0$ is a prospective analytical identity, "
        "not a fourth population estimate. Error bars are paired bootstrap 95% intervals.",
        ha="center", fontsize=8, color="#475569")
    figure.tight_layout(rect=(0, 0.055, 1, 0.93), w_pad=2.2)
    metadata = {
        "Title": "Check-local persistence split on AWGN",
        "Subject": "Registered paired persistence-state ablation",
    }
    figure.savefig(pdf_path, bbox_inches="tight", metadata=metadata)
    figure.savefig(png_path, bbox_inches="tight", dpi=220,
                   metadata={"Title": metadata["Title"]})
    plt.close(figure)


def build_analysis(run_root: Path, receipt_hashes: dict[str, str],
                   rows: pd.DataFrame) -> None:
    final_root = run_root / "analysis"
    require(not final_root.exists(),
            f"refusing to overwrite an existing analysis directory: {final_root}")
    temporary = Path(tempfile.mkdtemp(prefix=".persistence_split_analysis_",
                                     dir=run_root))
    try:
        figures = temporary / "figures"
        figures.mkdir()
        aggregate = aggregate_table(rows)
        aggregate_alias = alias_expanded_aggregate(aggregate)
        failures = failure_table(rows)
        diagnostics = diagnostic_table(rows)
        runtime = runtime_table(rows)
        contrasts = paired_contrast_table(rows)
        alias = structural_alias_table()

        tables = {
            "aggregate.csv": aggregate,
            "aggregate_with_alias.csv": aggregate_alias,
            "failure_modes.csv": failures,
            "diagnostics.csv": diagnostics,
            "runtime.csv": runtime,
            "paired_contrasts.csv": contrasts,
            "structural_alias.csv": alias,
        }
        for name, table in tables.items():
            write_csv(table, temporary / name)

        values_path = temporary / "persistence_split_values.tex"
        write_values_tex(values_path, aggregate, contrasts)
        pdf_path = figures / "persistence_split_summary.pdf"
        png_path = figures / "persistence_split_summary.png"
        plot_summary(aggregate, contrasts, pdf_path, png_path)

        artifacts = [temporary / name for name in tables]
        artifacts.extend((values_path, pdf_path, png_path))
        manifest = {
            "schema_version": 1,
            "analysis_status": "measured_complete_paired_persistence_split",
            "attempt_id": ATTEMPT_ID,
            "created_utc": datetime.now(timezone.utc).isoformat(),
            "analysis_source": str(SCRIPT_PATH),
            "analysis_source_sha256": sha256_file(SCRIPT_PATH),
            "validated_input_receipts": receipt_hashes,
            "validation": {
                "measured_arms": list(MEASURED_ARMS),
                "structural_alias": STRUCTURAL_ALIAS,
                "snr_db": list(SNRS),
                "frames": "225:424",
                "rows": len(rows),
                "complete_three_arm_pairs": True,
                "common_physical_input_hashes_within_pairs": True,
                "scored_inputs_match_frozen_inputs": True,
                "all_scientific_replays_equal": True,
                "candidate_committed_before_truth_scoring": True,
                "frozen_source_hashes_verified": True,
            },
            "analysis_contract": {
                "information_bits_per_frame": INFORMATION_BITS,
                "coded_bits_per_frame": CODED_BITS,
                "ber_numerator": "summed actual bit errors",
                "zero_error_log_marker": "0.5/(frames*information_bits)",
                "paired_contrasts": [
                    "Z0L1-Z0L0 multiplier-memory increment",
                    "Z1L1-Z0L1 additional-replica increment",
                ],
                "bootstrap": "paired physical-frame percentile",
                "bootstrap_replicates": BOOTSTRAP_REPLICATES,
                "bootstrap_seed": BOOTSTRAP_SEED,
                "timing_in_scientific_replay_identity": False,
                "alias_is_population_estimate": False,
            },
            "artifact_sha256": {
                str(path.relative_to(temporary)): sha256_file(path)
                for path in artifacts
            },
        }
        manifest_path = temporary / "analysis_manifest.json"
        manifest_path.write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n",
            encoding="utf-8")
        temporary.rename(final_root)
    except Exception:
        shutil.rmtree(temporary, ignore_errors=True)
        raise


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_root", type=Path,
                        help="root of the committed and scored split run")
    arguments = parser.parse_args(argv)
    run_root = arguments.run_root.expanduser().resolve()
    require(run_root.is_dir(), f"run root does not exist: {run_root}")

    receipt_hashes = verify_receipts(run_root)
    rows = load_scored(run_root / "scored_frames.csv")
    validate_input_freeze(run_root / "input_freeze.csv", rows)
    build_analysis(run_root, receipt_hashes, rows)
    manifest_path = run_root / "analysis" / "analysis_manifest.json"
    print(f"analysis complete: {manifest_path.parent}")
    print(f"manifest sha256: {sha256_file(manifest_path)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (KeyError, TypeError, ValueError, OSError, pd.errors.ParserError,
            tomllib.TOMLDecodeError) as error:
        print(f"analysis failed closed: {error}", file=sys.stderr)
        raise SystemExit(2)
