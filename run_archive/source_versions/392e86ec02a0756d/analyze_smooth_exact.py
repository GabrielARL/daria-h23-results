#!/usr/bin/env python3
"""Validate and analyze the registered smooth even-pattern AWGN packet.

This program is post-commit analysis only.  It never invokes a decoder.  It
validates the four newly measured ``G=1,E=1`` cells, verifies the candidate
commit/scorer chain, and imports two retained aggregate tables only when their
SHA-256 digests match the prospective freeze.

The resulting 16-label table is descriptive.  Its rows come from three
different registered formulations, so it is not a causal 2^4 factorial and
must not be used to estimate a G or E main effect.

Usage
-----
    python analyze_smooth_exact.py RUN_ROOT

``RUN_ROOT`` contains ``scored_frames.csv``.  A direct path to that CSV is
also accepted.  Outputs are written under ``RUN_ROOT/analysis`` unless
``--analysis-root`` is supplied.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable, Sequence

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 on the registered workstation
    import tomli as tomllib

try:
    import matplotlib
    import numpy as np
    import pandas as pd
except ModuleNotFoundError as error:  # pragma: no cover - environment guard
    raise SystemExit(
        "analysis requires installed numpy, pandas, and matplotlib: "
        f"{error.name} is unavailable"
    ) from error

matplotlib.use("Agg")
import matplotlib.pyplot as plt


ATTEMPT_ID = "RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001"
ARMS = ("1001", "1011", "1101", "1111")
ARM_FACTORS = {
    "1001": (1, 0, 0, 1),
    "1011": (1, 0, 1, 1),
    "1101": (1, 1, 0, 1),
    "1111": (1, 1, 1, 1),
}
SNRS = (1.0, 1.25, 1.5, 1.75, 2.0)
FRAMES = tuple(range(1, 201))
PRIMARY_SNR = 1.5
INFORMATION_BITS = 5_100
CODED_BITS = 10_200
CHECKS = 5_100
EDGES = 30_600
UPDATES = 100
EVEN_PATTERNS = 32
SUPPORT_TOLERANCE = 1.0e-10
S95_RECOVERIES = 190
RETAINED_1110_INFORMATION_BER = 85_268 / 1_020_000
GRAPH_SHA256 = "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"

SCRIPT_PATH = Path(__file__).resolve()
DEFAULT_G0_AGGREGATE = Path(
    "/home/gabiel/Documents/GitHub/bp-gd-runs/"
    "rq3-check-local-factorial-awgn-001-20261110/strict/aggregate.csv"
)
DEFAULT_G1E0_AGGREGATE = Path(
    "/home/gabiel/Documents/GitHub/bp-gd-runs/"
    "rq3-gbpe-g1-product-awgn-001-20261111/analysis/aggregate.csv"
)
G0_AGGREGATE_SHA256 = (
    "bb228fcff033f2522ec77241427f6af0baec4004f31e56b50df2115c55d01b85"
)
G1E0_AGGREGATE_SHA256 = (
    "15e8ff2b4a14836f259e795af4d851952bf88b16357299181ce38b724e041558"
)

NEW_FAMILY = "new_G1E1_even_pattern_softmax"
G1E0_FAMILY = "retained_G1E0_smooth_product"
G0_FAMILY = "retained_G0_strict_check_local"
DESCRIPTIVE_SCOPE = "descriptive_completion_not_causal_2x2x2x2_factorial"
INTERPRETATION_BOUNDARY = (
    "Descriptive completion only: the 16 labels were produced by three "
    "different formulations and experiment cards. They are not a causal "
    "2^4 factorial and do not identify G or E main effects."
)

IDENTITY_COLUMNS = (
    "attempt_id", "arm", "G", "B", "P", "E", "snr_db", "frame",
)
TRUTH_COLUMNS = (
    "coded_bit_errors", "information_bit_errors", "exact_word",
    "wrong_valid_word", "outcome_class",
)
HASH_COLUMNS = (
    "graph_sha256", "input_freeze_sha256", "schedule_sha256",
    "source_sha256", "noise_sha256", "received_sha256", "llr_sha256",
    "soft_sha256", "u_sha256", "local_state_sha256",
    "multipliers_sha256", "hard_sha256", "scientific_state_sha256",
    "trajectory_sha256", "execution_sha256", "diagnostic_sha256",
)
PAIR_HASH_COLUMNS = ("noise_sha256", "received_sha256", "llr_sha256")
CANDIDATE_COLUMNS = (
    "noise_variance", "update_count", "stop_reason", "syndrome_weight",
    "parity_valid", "tie_count", "hard_weight", "fractionality",
    "saturation_count", "objective_total", "augmented_objective",
    "channel_component", "binary_component", "consensus_linear_component",
    "consensus_quadratic_component", "gradient_u_inf", "gradient_a_inf",
    "gradient_y_inf", "scaled_gradient_u_inf", "scaled_gradient_a_inf",
    "consensus_residual_inf", "consensus_residual_rms", "multiplier_rms",
    "max_abs_u", "max_abs_local_parameter", "max_abs_scaled_multiplier",
    "exact_support_max_violation", "local_weight_sum_error",
    "minimum_even_weight", "maximum_even_weight", "minimum_local_entropy",
    "maximum_local_entropy", "mean_local_entropy", "minimum_covariance_trace",
    "update_operator_evaluations", "diagnostic_evaluations",
    "total_operator_evaluations", "pattern_count",
    "bit_coordinate_evaluations", "edge_coordinate_evaluations",
    "check_evaluations", "even_pattern_evaluations",
    "softmax_exponential_evaluations", "softmax_normalizations",
    "pattern_score_evaluations", "pattern_coordinate_visits",
    "covariance_action_coordinate_visits", "consensus_edge_visits",
    "scalar_state_updates", "primary_seconds", "replay_seconds",
    "primary_allocated_bytes", "replay_allocated_bytes",
    "primary_gc_seconds", "replay_gc_seconds",
    "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
    "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
    "hard_bit_offset", "hard_bit_bytes", "replay_equal",
)
REQUIRED_COLUMNS = {
    *IDENTITY_COLUMNS, *TRUTH_COLUMNS, *HASH_COLUMNS, *CANDIDATE_COLUMNS,
}
BOOL_COLUMNS = (
    "exact_word", "wrong_valid_word", "parity_valid", "replay_equal",
)
INT_COLUMNS = (
    "G", "B", "P", "E", "frame", "coded_bit_errors",
    "information_bit_errors", "update_count", "syndrome_weight",
    "tie_count", "hard_weight", "saturation_count",
    "update_operator_evaluations", "diagnostic_evaluations",
    "total_operator_evaluations", "pattern_count",
    "bit_coordinate_evaluations", "edge_coordinate_evaluations",
    "check_evaluations", "even_pattern_evaluations",
    "softmax_exponential_evaluations", "softmax_normalizations",
    "pattern_score_evaluations",
    "pattern_coordinate_visits", "covariance_action_coordinate_visits",
    "consensus_edge_visits", "scalar_state_updates",
    "primary_allocated_bytes", "replay_allocated_bytes",
    "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
    "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
    "hard_bit_offset", "hard_bit_bytes",
)
FLOAT_COLUMNS = (
    "snr_db", "noise_variance", "fractionality", "objective_total",
    "augmented_objective", "channel_component", "binary_component",
    "consensus_linear_component", "consensus_quadratic_component",
    "gradient_u_inf", "gradient_a_inf", "gradient_y_inf",
    "scaled_gradient_u_inf", "scaled_gradient_a_inf",
    "consensus_residual_inf", "consensus_residual_rms", "multiplier_rms",
    "max_abs_u", "max_abs_local_parameter", "max_abs_scaled_multiplier",
    "exact_support_max_violation", "local_weight_sum_error",
    "minimum_even_weight", "maximum_even_weight", "minimum_local_entropy",
    "maximum_local_entropy", "mean_local_entropy", "minimum_covariance_trace",
    "primary_seconds", "replay_seconds", "primary_gc_seconds",
    "replay_gc_seconds",
)
DIAGNOSTIC_COLUMNS = (
    "syndrome_weight", "hard_weight", "fractionality", "saturation_count",
    "objective_total", "augmented_objective", "channel_component",
    "binary_component", "consensus_linear_component",
    "consensus_quadratic_component", "gradient_u_inf", "gradient_a_inf",
    "gradient_y_inf", "scaled_gradient_u_inf", "scaled_gradient_a_inf",
    "consensus_residual_inf", "consensus_residual_rms", "multiplier_rms",
    "max_abs_u", "max_abs_local_parameter", "max_abs_scaled_multiplier",
    "exact_support_max_violation", "local_weight_sum_error",
    "minimum_even_weight", "maximum_even_weight", "minimum_local_entropy",
    "maximum_local_entropy", "mean_local_entropy", "minimum_covariance_trace",
    "update_operator_evaluations", "diagnostic_evaluations",
    "total_operator_evaluations", "pattern_count",
    "bit_coordinate_evaluations", "edge_coordinate_evaluations",
    "check_evaluations", "even_pattern_evaluations",
    "softmax_exponential_evaluations", "softmax_normalizations",
    "pattern_score_evaluations", "pattern_coordinate_visits",
    "covariance_action_coordinate_visits", "consensus_edge_visits",
    "scalar_state_updates",
)
COMBINED_COLUMNS = (
    "objective_family", "source_experiment", "source_status",
    "comparison_scope", "arm", "G", "B", "P", "E", "snr_db", "frames",
    "information_bits", "information_bit_errors", "information_ber",
    "information_ber_plot", "coded_bits", "coded_bit_errors", "coded_ber",
    "exact_recoveries", "exact_recovery_rate", "parity_valid",
    "wrong_valid_words", "parity_invalid_words", "tie_cases",
    "total_readout_ties",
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


def parse_bool(value: object, *, label: str) -> bool:
    text = str(value).strip().lower()
    if text == "true":
        return True
    if text == "false":
        return False
    raise ValueError(f"{label} is not a strict boolean: {value!r}")


def quantile(values: Iterable[float], probability: float) -> float:
    array = np.asarray(list(values), dtype=float)
    require(array.size > 0, "cannot take a quantile of an empty collection")
    return float(np.quantile(array, probability))


def load_toml(path: Path) -> dict[str, object]:
    require(path.is_file(), f"missing registered receipt: {path}")
    with path.open("rb") as handle:
        return tomllib.load(handle)


def validate_receipt_chain(run_root: Path, scored_path: Path) -> dict[str, object]:
    """Verify that scoring followed a hash-bound, truth-blind candidate commit."""
    frozen_path = run_root / "frozen_manifest.toml"
    commit_path = run_root / "candidate_commit.toml"
    scorer_path = run_root / "scorer_receipt.toml"
    wall_complete_path = run_root / "campaign_wall_complete.toml"
    wall_failure_path = run_root / "campaign_wall_failure.toml"
    frozen = load_toml(frozen_path)
    commit = load_toml(commit_path)
    scorer = load_toml(scorer_path)
    require(not wall_failure_path.exists(),
            "campaign has a fail-closed wall receipt")
    wall_complete = load_toml(wall_complete_path)

    require(frozen.get("experiment_id") == ATTEMPT_ID,
            "frozen manifest experiment ID differs")
    require(frozen.get("graph_sha256") == GRAPH_SHA256,
            "frozen manifest graph hash differs")
    require(commit.get("experiment_id") == ATTEMPT_ID,
            "candidate commit experiment ID differs")
    require(tuple(commit.get("arms", ())) == ARMS,
            "candidate commit arm set or order differs")
    require(commit.get("truth_opened") is False,
            "candidate commit does not preserve the truth boundary")
    require(commit.get("scientific_state_only_replay_equality") is True,
            "candidate commit does not certify scientific repeated execution")
    require(
        commit.get("timing_allocation_and_peak_rss_excluded_from_replay_equality")
        is True,
        "candidate commit does not separate telemetry from scientific equality",
    )
    require(commit.get("all_terminal_local_states_exact_support") is True,
            "candidate commit does not certify terminal local support")
    require(commit.get("frozen_manifest_sha256") == sha256_file(frozen_path),
            "candidate commit differs from the frozen manifest")

    artifact_hashes = commit.get("artifact_sha256")
    require(isinstance(artifact_hashes, dict) and artifact_hashes,
            "candidate commit lacks artifact hashes")
    for relative, expected in artifact_hashes.items():
        artifact = run_root / str(relative)
        require(sha256_file(artifact) == str(expected),
                f"committed candidate artifact changed: {relative}")

    for arm in ARMS:
        receipt_path = run_root / "candidate" / f"arm_{arm}.receipt.toml"
        receipt = load_toml(receipt_path)
        require(receipt.get("experiment_id") == ATTEMPT_ID,
                f"candidate receipt experiment differs for {arm}")
        require(str(receipt.get("arm")) == arm,
                f"candidate receipt arm differs for {arm}")
        require(int(receipt.get("rows", -1)) == len(SNRS) * len(FRAMES),
                f"candidate receipt row count differs for {arm}")
        require(receipt.get("all_scientific_replays_equal") is True,
                f"candidate receipt contains a repeated-execution mismatch for {arm}")
        require(receipt.get("telemetry_excluded_from_replay_equality") is True,
                f"candidate receipt mixes telemetry into replay equality for {arm}")
        require(receipt.get("truth_opened") is False,
                f"candidate receipt says truth opened for {arm}")
        require(receipt.get("frozen_manifest_sha256") == sha256_file(frozen_path),
                f"candidate receipt has a different frozen manifest for {arm}")
        candidate_csv = run_root / "candidate" / f"arm_{arm}.csv"
        candidate_bits = run_root / "candidate" / f"arm_{arm}.bits"
        require(receipt.get("candidate_csv_sha256") == sha256_file(candidate_csv),
                f"candidate CSV differs from its receipt for {arm}")
        require(receipt.get("candidate_bits_sha256") == sha256_file(candidate_bits),
                f"candidate bit packet differs from its receipt for {arm}")

    require(scorer.get("experiment_id") == ATTEMPT_ID,
            "scorer receipt experiment ID differs")
    require(int(scorer.get("scored_rows", -1)) == 4_000,
            "scorer receipt row count differs")
    require(scorer.get("truth_opened_after_candidate_commit") is True,
            "scorer receipt does not certify the commit-before-truth order")
    require(scorer.get("scored_frames_sha256") == sha256_file(scored_path),
            "scored table differs from scorer receipt")
    require(scorer.get("candidate_commit_sha256") == sha256_file(commit_path),
            "candidate commit differs from scorer receipt")
    require(wall_complete.get("experiment_id") == ATTEMPT_ID,
            "campaign wall receipt experiment ID differs")
    require(wall_complete.get("within_wall") is True,
            "campaign did not complete within its registered wall")
    require(float(wall_complete.get("elapsed_seconds", math.inf)) <=
            float(wall_complete.get("wall_limit_seconds", -math.inf)),
            "campaign wall elapsed time exceeds its limit")
    require(wall_complete.get("truth_opened") is False,
            "campaign wall receipt says truth opened during inference")
    require(wall_complete.get("candidate_commit_sha256") ==
            sha256_file(commit_path),
            "campaign wall receipt has a different candidate commit")

    benchmark_name = frozen.get("benchmark_receipt_path")
    require(isinstance(benchmark_name, str),
            "frozen manifest lacks the benchmark receipt path")
    benchmark_path = run_root / benchmark_name
    require(frozen.get("benchmark_receipt_sha256") == sha256_file(benchmark_path),
            "production-size benchmark receipt differs from the freeze")

    return {
        "frozen_manifest_sha256": sha256_file(frozen_path),
        "candidate_commit_sha256": sha256_file(commit_path),
        "scorer_receipt_sha256": sha256_file(scorer_path),
        "campaign_wall_complete_sha256": sha256_file(wall_complete_path),
        "benchmark_receipt_sha256": sha256_file(benchmark_path),
        "scientific_repeated_execution_exact": True,
        "telemetry_measured_separately": True,
        "truth_opened_only_after_candidate_commit": True,
        "campaign_completed_within_registered_wall": True,
        "input_freeze_sha256": frozen.get("imported_input_sha256"),
        "schedule_sha256": frozen.get("schedule_sha256"),
        "source_sha256": frozen.get("source_bundle_sha256"),
    }


def load_new_scored(path: Path) -> pd.DataFrame:
    require(path.is_file(), f"missing new scored table: {path}")
    table = pd.read_csv(path, dtype=str, keep_default_na=False)
    missing = sorted(REQUIRED_COLUMNS - set(table.columns))
    require(not missing, f"{path} lacks required columns: {missing}")
    require(len(table) == len(ARMS) * len(SNRS) * len(FRAMES),
            f"new scored table has {len(table)} rows; expected 4000")

    table["attempt_id"] = table["attempt_id"].astype(str)
    table["arm"] = table["arm"].astype(str).str.zfill(4)
    table["outcome_class"] = table["outcome_class"].astype(str)
    table["stop_reason"] = table["stop_reason"].astype(str)
    for column in BOOL_COLUMNS:
        table[column] = [parse_bool(value, label=column) for value in table[column]]
    for column in INT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(np.int64)
    for column in FLOAT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(float)

    require(set(table["attempt_id"]) == {ATTEMPT_ID},
            "scored table contains a different attempt ID")
    require(set(table["arm"]) == set(ARMS),
            f"new arm set is {sorted(set(table['arm']))}; expected {list(ARMS)}")
    require(set(table["snr_db"].astype(float)) == set(SNRS),
            "new scored table has the wrong SNR grid")
    require(set(table["frame"].astype(int)) == set(FRAMES),
            "new scored table does not use exactly frames 1:200")
    require(not table.duplicated(["arm", "snr_db", "frame"]).any(),
            "new scored table has duplicate arm/SNR/frame rows")

    for arm, factors in ARM_FACTORS.items():
        rows = table[table["arm"] == arm]
        require(len(rows) == len(SNRS) * len(FRAMES),
                f"arm {arm} does not have exactly 1000 rows")
        actual = set(zip(rows["G"], rows["B"], rows["P"], rows["E"]))
        require(actual == {factors},
                f"arm {arm} does not encode G,B,P,E={factors}: {sorted(actual)}")

    require((table["update_count"] == UPDATES).all(),
            "not every new case attempted exactly 100 updates")
    require(set(table["stop_reason"]) == {"update_cap"},
            "new scored table contains a stop reason other than update_cap")
    require(table["replay_equal"].all(),
            "new scored table contains a scientific repeated-execution mismatch")

    require(np.isfinite(table[list(FLOAT_COLUMNS)].to_numpy(dtype=float)).all(),
            "new scored table contains a nonfinite required metric")
    require((table["noise_variance"] > 0).all(),
            "new scored table contains a nonpositive noise variance")
    for column in ("primary_seconds", "replay_seconds", "primary_gc_seconds",
                   "replay_gc_seconds"):
        require((table[column] >= 0).all(), f"{column} contains a negative value")
    for column in ("primary_allocated_bytes", "replay_allocated_bytes"):
        require((table[column] >= 0).all(), f"{column} contains a negative value")
    for column in (
        "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
        "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
    ):
        require((table[column] >= -1).all(),
                f"{column} contains a value below the unavailable sentinel")
    for prefix in ("primary", "replay"):
        before = table[f"{prefix}_peak_rss_before_bytes"]
        after = table[f"{prefix}_peak_rss_after_bytes"]
        available = (before >= 0) & (after >= 0)
        require((after[available] >= before[available]).all(),
                f"{prefix} process-lifetime RSS high-water mark decreased")

    require(((table["information_bit_errors"] >= 0) &
             (table["information_bit_errors"] <= INFORMATION_BITS)).all(),
            "invalid information-bit error count")
    require(((table["coded_bit_errors"] >= 0) &
             (table["coded_bit_errors"] <= CODED_BITS)).all(),
            "invalid coded-bit error count")
    require((table["exact_word"] == (table["coded_bit_errors"] == 0)).all(),
            "exact-word labels disagree with coded-bit error counts")
    require((table["parity_valid"] == (table["syndrome_weight"] == 0)).all(),
            "parity-valid labels disagree with syndrome weights")
    expected_wrong = table["parity_valid"] & ~table["exact_word"]
    require((table["wrong_valid_word"] == expected_wrong).all(),
            "wrong-valid labels are inconsistent")
    expected_class = np.where(
        table["tie_count"] > 0,
        "tie",
        np.where(table["exact_word"], "exact_word",
                 np.where(table["wrong_valid_word"], "wrong_valid_word",
                          "parity_invalid")),
    )
    require(np.array_equal(table["outcome_class"].to_numpy(), expected_class),
            "outcome-class labels are inconsistent")

    for column in HASH_COLUMNS:
        valid = table[column].astype(str).str.fullmatch(
            r"[0-9a-f]{64}", case=False, na=False)
        require(valid.all(), f"new scored table contains an invalid {column}")
    require(set(table["graph_sha256"].str.lower()) == {GRAPH_SHA256},
            "new scored table graph hash differs")
    for column in ("input_freeze_sha256", "schedule_sha256", "source_sha256"):
        require(table[column].nunique(dropna=False) == 1,
                f"new scored table contains more than one {column}")
    for key, rows in table.groupby(["snr_db", "frame"], sort=True,
                                    observed=True):
        require(len(rows) == len(ARMS) and set(rows["arm"]) == set(ARMS),
                f"physical input {key} lacks the complete four-arm pair")
        require(rows["noise_variance"].nunique(dropna=False) == 1,
                f"physical input {key} has different noise variances")
        for column in PAIR_HASH_COLUMNS:
            require(rows[column].nunique(dropna=False) == 1,
                    f"physical input {key} differs across arms in {column}")

    total_operator_evaluations = 2 * UPDATES + 2
    expected_work = {
        "update_operator_evaluations": 2 * UPDATES,
        "diagnostic_evaluations": 2,
        "total_operator_evaluations": total_operator_evaluations,
        "pattern_count": EVEN_PATTERNS,
        "bit_coordinate_evaluations": total_operator_evaluations * CODED_BITS,
        "edge_coordinate_evaluations": total_operator_evaluations * EDGES,
        "check_evaluations": total_operator_evaluations * CHECKS,
        "even_pattern_evaluations":
            total_operator_evaluations * CHECKS * EVEN_PATTERNS,
        "softmax_exponential_evaluations":
            total_operator_evaluations * CHECKS * EVEN_PATTERNS,
        "softmax_normalizations": total_operator_evaluations * CHECKS,
        "pattern_score_evaluations":
            total_operator_evaluations * CHECKS * EVEN_PATTERNS,
        "pattern_coordinate_visits":
            total_operator_evaluations * CHECKS * EVEN_PATTERNS * 6,
        "covariance_action_coordinate_visits":
            total_operator_evaluations * CHECKS * EVEN_PATTERNS * 6,
        "consensus_edge_visits": total_operator_evaluations * EDGES,
    }
    for column, expected in expected_work.items():
        require((table[column] == expected).all(),
                f"{column} differs from the frozen work count {expected}")
    expected_scalar = np.where(
        table["P"] == 1,
        2 * UPDATES * (CODED_BITS + 2 * EDGES),
        2 * UPDATES * CODED_BITS,
    )
    require(np.array_equal(table["scalar_state_updates"].to_numpy(),
                           expected_scalar),
            "scalar-state update count differs from the frozen P rule")
    require((table["exact_support_max_violation"] <= SUPPORT_TOLERANCE).all(),
            "terminal parity-polytope inequality violation exceeds 1e-10")
    require((table["local_weight_sum_error"] <= SUPPORT_TOLERANCE).all(),
            "terminal local probability sum error exceeds 1e-10")
    require((table["minimum_even_weight"] >= -SUPPORT_TOLERANCE).all(),
            "terminal even-pattern probability is negative beyond tolerance")
    require((table["maximum_even_weight"] <= 1.0 + SUPPORT_TOLERANCE).all(),
            "terminal even-pattern probability exceeds one beyond tolerance")
    require((table["minimum_local_entropy"] >= -SUPPORT_TOLERANCE).all(),
            "terminal local entropy is negative beyond tolerance")
    require((table["maximum_local_entropy"] <= math.log(EVEN_PATTERNS) +
             SUPPORT_TOLERANCE).all(),
            "terminal local entropy exceeds log(32) beyond tolerance")
    require(((table["mean_local_entropy"] >= table["minimum_local_entropy"]) &
             (table["mean_local_entropy"] <= table["maximum_local_entropy"])).all(),
            "mean local entropy lies outside its recorded extrema")

    return table.sort_values(["snr_db", "frame", "arm"],
                             kind="stable").reset_index(drop=True)


def _validate_common_aggregate(table: pd.DataFrame, expected_rows: int,
                               label: str) -> None:
    required = {
        "arm", "B", "P", "E", "snr_db", "frames", "information_bits",
        "information_bit_errors", "information_ber", "coded_bits",
        "coded_bit_errors", "coded_ber", "exact_recoveries", "parity_valid",
        "wrong_valid_words", "parity_invalid_words", "tie_cases",
        "total_readout_ties",
    }
    missing = sorted(required - set(table.columns))
    require(not missing, f"{label} aggregate lacks columns: {missing}")
    require(len(table) == expected_rows, f"{label} aggregate has wrong row count")
    require(set(pd.to_numeric(table["snr_db"], errors="raise")) == set(SNRS),
            f"{label} aggregate has the wrong SNR grid")
    require((pd.to_numeric(table["frames"], errors="raise") == 200).all(),
            f"{label} aggregate contains an incomplete cell")


def load_retained_g0(path: Path) -> tuple[pd.DataFrame, str]:
    actual_sha = sha256_file(path)
    require(actual_sha == G0_AGGREGATE_SHA256,
            "retained G=0 aggregate SHA-256 differs: "
            f"expected {G0_AGGREGATE_SHA256}, observed {actual_sha}")
    table = pd.read_csv(path, dtype={"arm": str, "tier": str})
    table["arm"] = table["arm"].astype(str).str.zfill(3)
    _validate_common_aggregate(table, 8 * len(SNRS), "retained G=0")
    require("tier" in table.columns and set(table["tier"].astype(str)) == {"strict"},
            "retained G=0 aggregate is not the strict tier")
    require(set(table["arm"]) == {f"{value:03b}" for value in range(8)},
            "retained G=0 aggregate does not contain all BPE labels")
    for arm, group in table.groupby("arm", observed=True):
        expected = tuple(int(value) for value in arm)
        actual = set(zip(group["B"].astype(int), group["P"].astype(int),
                         group["E"].astype(int)))
        require(actual == {expected}, f"retained G=0 arm {arm} factors differ")
    return table, actual_sha


def load_retained_g1e0(path: Path) -> tuple[pd.DataFrame, str]:
    actual_sha = sha256_file(path)
    require(actual_sha == G1E0_AGGREGATE_SHA256,
            "retained G=1,E=0 aggregate SHA-256 differs: "
            f"expected {G1E0_AGGREGATE_SHA256}, observed {actual_sha}")
    table = pd.read_csv(path, dtype={"arm": str})
    table["arm"] = table["arm"].astype(str).str.zfill(4)
    _validate_common_aggregate(table, 4 * len(SNRS), "retained G=1,E=0")
    expected_arms = {"1000", "1010", "1100", "1110"}
    require(set(table["arm"]) == expected_arms,
            "retained G=1,E=0 aggregate has the wrong labels")
    for arm, group in table.groupby("arm", observed=True):
        expected = tuple(int(value) for value in arm)
        actual = set(zip(group["G"].astype(int), group["B"].astype(int),
                         group["P"].astype(int), group["E"].astype(int)))
        require(actual == {expected}, f"retained G=1,E=0 arm {arm} factors differ")
    comparator = table[(table["arm"] == "1110") &
                       np.isclose(table["snr_db"].astype(float), PRIMARY_SNR)]
    require(len(comparator) == 1, "retained 1110 comparator is missing")
    observed = float(comparator.iloc[0]["information_ber"])
    require(math.isclose(observed, RETAINED_1110_INFORMATION_BER,
                         rel_tol=0.0, abs_tol=5e-16),
            "retained 1110 information BER differs from its frozen value")
    return table, actual_sha


def aggregate_new(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (arm, snr), cell in rows.groupby(["arm", "snr_db"], sort=True,
                                         observed=True):
        frames = len(cell)
        info_errors = int(cell["information_bit_errors"].sum())
        coded_errors = int(cell["coded_bit_errors"].sum())
        zero_marker = 0.5 / (frames * INFORMATION_BITS)
        record: dict[str, object] = {
            "objective_family": NEW_FAMILY,
            "source_experiment": ATTEMPT_ID,
            "source_status": "new_measured_post_commit",
            "comparison_scope": DESCRIPTIVE_SCOPE,
            "arm": arm,
            "G": 1,
            "B": int(cell["B"].iloc[0]),
            "P": int(cell["P"].iloc[0]),
            "E": 1,
            "snr_db": float(snr),
            "frames": frames,
            "information_bits": frames * INFORMATION_BITS,
            "information_bit_errors": info_errors,
            "information_ber": info_errors / (frames * INFORMATION_BITS),
            "information_ber_plot": (
                info_errors / (frames * INFORMATION_BITS)
                if info_errors else zero_marker
            ),
            "zero_error_half_count_marker": zero_marker,
            "coded_bits": frames * CODED_BITS,
            "coded_bit_errors": coded_errors,
            "coded_ber": coded_errors / (frames * CODED_BITS),
            "exact_recoveries": int(cell["exact_word"].sum()),
            "exact_recovery_rate": float(cell["exact_word"].mean()),
            "parity_valid": int(cell["parity_valid"].sum()),
            "wrong_valid_words": int(cell["wrong_valid_word"].sum()),
            "parity_invalid_words": int((~cell["parity_valid"]).sum()),
            "tie_cases": int((cell["tie_count"] > 0).sum()),
            "total_readout_ties": int(cell["tie_count"].sum()),
            "maximum_exact_support_max_violation":
                float(cell["exact_support_max_violation"].max()),
            "maximum_local_weight_sum_error":
                float(cell["local_weight_sum_error"].max()),
            "minimum_minimum_even_weight":
                float(cell["minimum_even_weight"].min()),
        }
        for column in DIAGNOSTIC_COLUMNS:
            record[f"median_{column}"] = float(cell[column].median())
        records.append(record)
    aggregate = pd.DataFrame.from_records(records).sort_values(
        ["arm", "snr_db"]).reset_index(drop=True)
    require(len(aggregate) == len(ARMS) * len(SNRS),
            "new aggregate does not contain all 20 cells")
    require((aggregate["frames"] == 200).all(),
            "new aggregate contains an incomplete cell")
    return aggregate


def runtime_resource_table(rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []

    def append_record(arm: str, snr: float | None, cell: pd.DataFrame,
                      scope: str) -> None:
        primary_available = ((cell["primary_peak_rss_before_bytes"] >= 0) &
                             (cell["primary_peak_rss_after_bytes"] >= 0))
        replay_available = ((cell["replay_peak_rss_before_bytes"] >= 0) &
                            (cell["replay_peak_rss_after_bytes"] >= 0))
        primary_before = cell.loc[
            primary_available, "primary_peak_rss_before_bytes"] / (1 << 20)
        primary_after = cell.loc[
            primary_available, "primary_peak_rss_after_bytes"] / (1 << 20)
        replay_before = cell.loc[
            replay_available, "replay_peak_rss_before_bytes"] / (1 << 20)
        replay_after = cell.loc[
            replay_available, "replay_peak_rss_after_bytes"] / (1 << 20)
        records.append({
            "arm": arm,
            "G": 1,
            "B": ARM_FACTORS[arm][1],
            "P": ARM_FACTORS[arm][2],
            "E": 1,
            "scope": scope,
            "snr_db": snr if snr is not None else math.nan,
            "cases": len(cell),
            "median_primary_seconds": float(cell["primary_seconds"].median()),
            "p95_primary_seconds": quantile(cell["primary_seconds"], 0.95),
            "total_primary_seconds": float(cell["primary_seconds"].sum()),
            "median_replay_seconds": float(cell["replay_seconds"].median()),
            "p95_replay_seconds": quantile(cell["replay_seconds"], 0.95),
            "total_replay_seconds": float(cell["replay_seconds"].sum()),
            "median_primary_seconds_per_1000_information_bits":
                float(cell["primary_seconds"].median()) * 1000 / INFORMATION_BITS,
            "median_primary_allocated_mib":
                float(cell["primary_allocated_bytes"].median()) / (1 << 20),
            "p95_primary_allocated_mib":
                quantile(cell["primary_allocated_bytes"], 0.95) / (1 << 20),
            "median_replay_allocated_mib":
                float(cell["replay_allocated_bytes"].median()) / (1 << 20),
            "median_primary_gc_seconds":
                float(cell["primary_gc_seconds"].median()),
            "median_replay_gc_seconds":
                float(cell["replay_gc_seconds"].median()),
            "primary_peak_rss_available_cases": int(primary_available.sum()),
            "median_primary_peak_rss_before_mib":
                float(primary_before.median()) if len(primary_before) else math.nan,
            "median_primary_peak_rss_after_mib":
                float(primary_after.median()) if len(primary_after) else math.nan,
            "p95_primary_peak_rss_after_mib":
                quantile(primary_after, 0.95) if len(primary_after) else math.nan,
            "maximum_primary_peak_rss_after_mib":
                float(primary_after.max()) if len(primary_after) else math.nan,
            "median_primary_peak_rss_hwm_increment_mib":
                float((primary_after - primary_before).median())
                if len(primary_after) else math.nan,
            "replay_peak_rss_available_cases": int(replay_available.sum()),
            "median_replay_peak_rss_before_mib":
                float(replay_before.median()) if len(replay_before) else math.nan,
            "median_replay_peak_rss_after_mib":
                float(replay_after.median()) if len(replay_after) else math.nan,
            "p95_replay_peak_rss_after_mib":
                quantile(replay_after, 0.95) if len(replay_after) else math.nan,
            "maximum_replay_peak_rss_after_mib":
                float(replay_after.max()) if len(replay_after) else math.nan,
            "median_replay_peak_rss_hwm_increment_mib":
                float((replay_after - replay_before).median())
                if len(replay_after) else math.nan,
            "peak_rss_scope": (
                "process-lifetime RSS high-water mark sampled before and after "
                "each pass; the increment is not an isolated per-pass peak"
            ),
            "update_operator_evaluations_per_case":
                int(cell["update_operator_evaluations"].iloc[0]),
            "diagnostic_evaluations_per_case":
                int(cell["diagnostic_evaluations"].iloc[0]),
            "total_operator_evaluations_per_case":
                int(cell["total_operator_evaluations"].iloc[0]),
            "pattern_score_evaluations_per_case":
                int(cell["pattern_score_evaluations"].iloc[0]),
            "consensus_edge_visits_per_case":
                int(cell["consensus_edge_visits"].iloc[0]),
            "scalar_state_updates_per_case":
                int(cell["scalar_state_updates"].iloc[0]),
        })

    for arm in ARMS:
        arm_rows = rows[rows["arm"] == arm]
        for snr in SNRS:
            append_record(arm, snr,
                          arm_rows[np.isclose(arm_rows["snr_db"], snr)],
                          "per_snr")
        append_record(arm, None, arm_rows, "all_tested_snrs")
    return pd.DataFrame.from_records(records).sort_values(
        ["arm", "scope", "snr_db"], na_position="last").reset_index(drop=True)


def _ensure_plot_column(table: pd.DataFrame) -> pd.DataFrame:
    result = table.copy()
    if "information_ber_plot" not in result.columns:
        marker = 0.5 / pd.to_numeric(result["information_bits"], errors="raise")
        result["information_ber_plot"] = np.where(
            pd.to_numeric(result["information_bit_errors"], errors="raise") > 0,
            pd.to_numeric(result["information_ber"], errors="raise"), marker)
    if "exact_recovery_rate" not in result.columns:
        result["exact_recovery_rate"] = (
            pd.to_numeric(result["exact_recoveries"], errors="raise") /
            pd.to_numeric(result["frames"], errors="raise")
        )
    return result


def combined_16_table(g0: pd.DataFrame, g1e0: pd.DataFrame,
                      new: pd.DataFrame) -> pd.DataFrame:
    old0 = _ensure_plot_column(g0)
    old0["arm"] = "0" + old0["arm"].astype(str).str.zfill(3)
    old0["G"] = 0
    old0["objective_family"] = G0_FAMILY
    old0["source_experiment"] = "RQ3-CHECK-LOCAL-STRICT-FACTORIAL-AWGN-001"
    old0["source_status"] = "retained_hash_verified_not_rerun"
    old0["comparison_scope"] = DESCRIPTIVE_SCOPE

    old10 = _ensure_plot_column(g1e0)
    old10["arm"] = old10["arm"].astype(str).str.zfill(4)
    old10["objective_family"] = G1E0_FAMILY
    old10["source_experiment"] = "RQ3-GBPE-G1-PRODUCT-AWGN-001"
    old10["source_status"] = "retained_hash_verified_not_rerun"
    old10["comparison_scope"] = DESCRIPTIVE_SCOPE

    current = _ensure_plot_column(new)
    combined = pd.concat(
        [old0[list(COMBINED_COLUMNS)], old10[list(COMBINED_COLUMNS)],
         current[list(COMBINED_COLUMNS)]],
        ignore_index=True,
    )
    for column in ("G", "B", "P", "E"):
        combined[column] = pd.to_numeric(combined[column], errors="raise").astype(int)
    combined["arm"] = combined["arm"].astype(str).str.zfill(4)
    require(len(combined) == 16 * len(SNRS),
            "combined descriptive table does not contain 80 rows")
    require(set(combined["arm"]) == {f"{value:04b}" for value in range(16)},
            "combined descriptive table does not contain all 16 GBPE labels")
    require(not combined.duplicated(["arm", "snr_db"]).any(),
            "combined descriptive table contains duplicate arm/SNR rows")
    for arm, group in combined.groupby("arm", observed=True):
        expected = tuple(int(value) for value in arm)
        actual = set(zip(group["G"], group["B"], group["P"], group["E"]))
        require(actual == {expected}, f"combined arm {arm} factors differ")
    return combined.sort_values(["arm", "snr_db"]).reset_index(drop=True)


def prediction_summary(aggregate: pd.DataFrame,
                       retained_g1e0: pd.DataFrame) -> dict[str, object]:
    primary = aggregate[np.isclose(aggregate["snr_db"], PRIMARY_SNR)].set_index("arm")
    comparator = retained_g1e0[
        (retained_g1e0["arm"].astype(str).str.zfill(4) == "1110") &
        np.isclose(retained_g1e0["snr_db"].astype(float), PRIMARY_SNR)
    ]
    require(len(comparator) == 1, "retained 1110 comparator is missing")
    comparator_ber = float(comparator.iloc[0]["information_ber"])
    persistence = {
        "B0_1011_vs_1001": {
            "nonpersistent_median": float(primary.loc["1001", "median_syndrome_weight"]),
            "persistent_median": float(primary.loc["1011", "median_syndrome_weight"]),
        },
        "B1_1111_vs_1101": {
            "nonpersistent_median": float(primary.loc["1101", "median_syndrome_weight"]),
            "persistent_median": float(primary.loc["1111", "median_syndrome_weight"]),
        },
    }
    persistence_held = all(
        values["persistent_median"] < values["nonpersistent_median"]
        for values in persistence.values()
    )
    exact = {arm: int(primary.loc[arm, "exact_recoveries"]) for arm in ARMS}
    maximum_support = float(aggregate["maximum_exact_support_max_violation"].max())
    wrong_valid = int(aggregate["wrong_valid_words"].sum())
    tie_cases = int(aggregate["tie_cases"].sum())
    return {
        "prediction_1_local_means_obey_parity_polytope_inequalities": {
            "held_for_recorded_terminal_diagnostics":
                bool(maximum_support <= SUPPORT_TOLERANCE),
            "maximum_recorded_violation": maximum_support,
            "absolute_tolerance": SUPPORT_TOLERANCE,
            "scope_note": (
                "terminal population diagnostics; the frozen source gate checks "
                "the operation independently"
            ),
        },
        "prediction_2_persistence_lowers_median_syndrome_for_both_B_pairs": {
            "held": bool(persistence_held),
            "comparisons": persistence,
        },
        "prediction_3_1011_or_1111_recovers_at_least_one_word_at_1p5db": {
            "held": bool(exact["1011"] >= 1 or exact["1111"] >= 1),
            "exact_recoveries": {"1011": exact["1011"], "1111": exact["1111"]},
        },
        "prediction_4_1111_information_ber_below_retained_1110_at_1p5db": {
            "held": bool(float(primary.loc["1111", "information_ber"]) < comparator_ber),
            "new_1111_information_ber": float(primary.loc["1111", "information_ber"]),
            "retained_1110_information_ber": comparator_ber,
        },
        "prediction_5_no_new_cell_reaches_190_of_200_at_1p5db": {
            "held": bool(all(value < S95_RECOVERIES for value in exact.values())),
            "exact_recoveries": exact,
        },
        "prediction_6_no_wrong_valid_word_or_terminal_tie": {
            "held": bool(wrong_valid == 0 and tie_cases == 0),
            "wrong_valid_words": wrong_valid,
            "tie_cases": tie_cases,
            "total_readout_ties": int(aggregate["total_readout_ties"].sum()),
        },
    }


def style_axis(axis: plt.Axes) -> None:
    axis.grid(True, which="major", color="#d7e0e8", linewidth=0.55)
    axis.set_axisbelow(True)
    axis.spines["top"].set_visible(False)
    axis.spines["right"].set_visible(False)


def plot_combined_16(combined: pd.DataFrame, path: Path) -> None:
    colors = {
        G0_FAMILY: "#2563eb",
        G1E0_FAMILY: "#c2410c",
        NEW_FAMILY: "#0f766e",
    }
    figure, axes = plt.subplots(4, 4, figsize=(13.2, 10.0), sharex=True, sharey=True)
    for index, arm in enumerate(f"{value:04b}" for value in range(16)):
        axis = axes.flat[index]
        rows = combined[combined["arm"] == arm].sort_values("snr_db")
        require(len(rows) == len(SNRS), f"plot data missing for arm {arm}")
        family = str(rows.iloc[0]["objective_family"])
        axis.plot(rows["snr_db"], rows["information_ber_plot"], marker="o",
                  markersize=3.7, linewidth=1.6, color=colors[family])
        axis.set_yscale("log")
        axis.set_title(f"GBPE={arm}", fontsize=9, fontweight="bold")
        axis.set_xticks(SNRS)
        axis.tick_params(axis="both", labelsize=7)
        style_axis(axis)
    for axis in axes[:, 0]:
        axis.set_ylabel("Information-bit BER", fontsize=8)
    for axis in axes[-1, :]:
        axis.set_xlabel(r"$E_s/N_0$ (dB)", fontsize=8)
    handles = [
        plt.Line2D([0], [0], color=colors[G0_FAMILY], marker="o", label="retained G=0"),
        plt.Line2D([0], [0], color=colors[G1E0_FAMILY], marker="o", label="retained G=1,E=0"),
        plt.Line2D([0], [0], color=colors[NEW_FAMILY], marker="o", label="new G=1,E=1"),
    ]
    figure.legend(handles=handles, frameon=False, ncol=3, loc="upper center",
                  bbox_to_anchor=(0.5, 0.956), fontsize=9)
    figure.suptitle("Descriptive BER curves for the 16 GBPE labels",
                    fontsize=14, fontweight="bold", y=0.995)
    figure.text(0.5, 0.012, INTERPRETATION_BOUNDARY, ha="center", va="bottom",
                fontsize=8, color="#9b1c31")
    figure.tight_layout(rect=(0.03, 0.045, 1.0, 0.935))
    figure.savefig(path, bbox_inches="tight")
    plt.close(figure)


def frame_records(table: pd.DataFrame) -> list[dict[str, object]]:
    clean = table.astype(object).where(pd.notna(table), None)
    return clean.to_dict(orient="records")


def write_csv(table: pd.DataFrame, path: Path) -> None:
    table.to_csv(path, index=False, float_format="%.17g", lineterminator="\n")


def write_json(value: object, path: Path) -> None:
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n",
                    encoding="utf-8")


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_root", type=Path,
                        help="run root containing scored_frames.csv, or the CSV")
    parser.add_argument("--g0-aggregate", type=Path, default=DEFAULT_G0_AGGREGATE,
                        help="retained G=0 aggregate; frozen SHA-256 required")
    parser.add_argument("--g1e0-aggregate", type=Path,
                        default=DEFAULT_G1E0_AGGREGATE,
                        help="retained G=1,E=0 aggregate; frozen SHA-256 required")
    parser.add_argument("--analysis-root", type=Path, default=None,
                        help="optional output directory")
    arguments = parser.parse_args(argv)

    supplied = arguments.run_root.expanduser().resolve()
    if supplied.is_file():
        scored_path = supplied
        run_root = supplied.parent
    else:
        run_root = supplied
        scored_path = run_root / "scored_frames.csv"
    analysis_root = (arguments.analysis_root.expanduser().resolve()
                     if arguments.analysis_root is not None
                     else run_root / "analysis")
    figure_root = analysis_root / "figures"
    figure_root.mkdir(parents=True, exist_ok=True)

    receipt_validation = validate_receipt_chain(run_root, scored_path)
    new_rows = load_new_scored(scored_path)
    for column in ("input_freeze_sha256", "schedule_sha256", "source_sha256"):
        expected = receipt_validation[column]
        require(isinstance(expected, str) and len(expected) == 64,
                f"frozen manifest lacks a valid {column}")
        require(set(new_rows[column]) == {expected},
                f"scored rows contain a {column} different from the freeze")
    g0, g0_sha = load_retained_g0(arguments.g0_aggregate.expanduser().resolve())
    g1e0, g1e0_sha = load_retained_g1e0(
        arguments.g1e0_aggregate.expanduser().resolve())
    aggregate = aggregate_new(new_rows)
    runtime = runtime_resource_table(new_rows)
    combined = combined_16_table(g0, g1e0, aggregate)
    predictions = prediction_summary(aggregate, g1e0)

    aggregate_path = analysis_root / "aggregate.csv"
    runtime_path = analysis_root / "runtime_resources.csv"
    combined_path = analysis_root / "combined_16.csv"
    figure_path = figure_root / "gbpe_16_descriptive_ber.pdf"
    write_csv(aggregate, aggregate_path)
    write_csv(runtime, runtime_path)
    write_csv(combined, combined_path)
    plot_combined_16(combined, figure_path)

    primary = aggregate[np.isclose(aggregate["snr_db"], PRIMARY_SNR)]
    summary = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "analysis_status": "measured_complete_new_G1E1_slice",
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "new_scored_input": {
            "path": str(scored_path),
            "sha256": sha256_file(scored_path),
            "rows": len(new_rows),
        },
        "receipt_chain": receipt_validation,
        "retained_inputs": {
            "g0": {
                "path": str(arguments.g0_aggregate.expanduser().resolve()),
                "expected_sha256": G0_AGGREGATE_SHA256,
                "verified_sha256": g0_sha,
                "rerun": False,
            },
            "g1e0": {
                "path": str(arguments.g1e0_aggregate.expanduser().resolve()),
                "expected_sha256": G1E0_AGGREGATE_SHA256,
                "verified_sha256": g1e0_sha,
                "rerun": False,
            },
        },
        "population": {
            "new_arms": list(ARMS),
            "snr_db": list(SNRS),
            "frames": "1:200",
            "updates": UPDATES,
            "new_scored_rows": len(new_rows),
            "retained_rows_imported": 60,
            "combined_descriptive_rows": len(combined),
        },
        "primary_1p5db": frame_records(primary),
        "frozen_prediction_outcomes": predictions,
        "interpretation_boundary": INTERPRETATION_BOUNDARY,
    }
    summary_path = analysis_root / "summary.json"
    write_json(summary, summary_path)

    artifacts = [aggregate_path, runtime_path, combined_path, figure_path,
                 summary_path]
    validation_flags = {
        "scored_row_count_4000": len(new_rows) == 4_000,
        "all_arms_snrs_frames_complete": True,
        "all_cases_attempted_100_updates": True,
        "scientific_repeated_execution_exact": True,
        "telemetry_excluded_from_scientific_equality": True,
        "all_hash_fields_well_formed": True,
        "paired_input_hashes_equal_across_new_arms": True,
        "graph_hash_verified": True,
        "candidate_commit_hash_chain_verified": True,
        "truth_opened_only_after_candidate_commit": True,
        "campaign_completed_within_registered_wall": True,
        "retained_g0_aggregate_hash_verified": g0_sha == G0_AGGREGATE_SHA256,
        "retained_g1e0_aggregate_hash_verified":
            g1e0_sha == G1E0_AGGREGATE_SHA256,
        "no_decoder_or_case_rerun_by_analysis": True,
        "combined_table_is_descriptive_not_causal_factorial": True,
    }
    require(all(validation_flags.values()), "one or more validation flags failed")
    manifest = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "analysis_source": {
            "path": str(SCRIPT_PATH),
            "sha256": sha256_file(SCRIPT_PATH),
        },
        "inputs": {
            str(scored_path): sha256_file(scored_path),
            str(arguments.g0_aggregate.expanduser().resolve()): g0_sha,
            str(arguments.g1e0_aggregate.expanduser().resolve()): g1e0_sha,
        },
        # ``validation`` is the downstream-builder key.  Keep the explicit
        # alias for readers of the registered packet schema.
        "validation": validation_flags,
        "validation_flags": validation_flags,
        "interpretation_boundary": INTERPRETATION_BOUNDARY,
        "artifact_sha256": {
            str(path.relative_to(analysis_root)): sha256_file(path)
            for path in artifacts
        },
        "manifest_self_hash_excluded": True,
    }
    manifest_path = analysis_root / "analysis_manifest.json"
    write_json(manifest, manifest_path)

    print(f"validated_scored_rows={len(new_rows)}")
    print(f"aggregate_sha256={sha256_file(aggregate_path)}")
    print(f"combined_16_sha256={sha256_file(combined_path)}")
    print(f"figure_sha256={sha256_file(figure_path)}")
    print(f"summary_sha256={sha256_file(summary_path)}")
    print(f"analysis_manifest_sha256={sha256_file(manifest_path)}")
    print(INTERPRETATION_BOUNDARY)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"analysis failed: {error}", file=sys.stderr)
        raise SystemExit(1) from error
