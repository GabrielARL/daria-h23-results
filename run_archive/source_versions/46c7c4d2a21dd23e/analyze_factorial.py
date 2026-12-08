#!/usr/bin/env python3
"""Analyze the registered check-local AWGN factorial experiment.

The script deliberately opens only the post-commit scorer tables.  It fails
closed unless every physical input has the complete, paired 2^3 arm set and
the channel-input hashes agree across those arms.

Usage
-----
    python analyze_factorial.py RUN_ROOT
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable, Sequence

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd


ARMS = tuple(f"{value:03b}" for value in range(8))
STRICT_SNRS = (1.0, 1.25, 1.5, 1.75, 2.0)
RETUNED_SNRS = (1.5,)
FRAMES = tuple(range(1, 201))
INFORMATION_BITS = 5_100
CODED_BITS = 10_200
BOOTSTRAP_REPLICATES = 10_000
BOOTSTRAP_SEED = 2_026_111_001
PRIMARY_SNR = 1.5
S95_TARGET = 0.95

HASH_COLUMNS = (
    "graph_sha256",
    "schedule_sha256",
    "noise_sha256",
    "received_sha256",
    "llr_sha256",
)
PAIR_HASH_COLUMNS = ("noise_sha256", "received_sha256", "llr_sha256")
BOOL_COLUMNS = (
    "exact_word",
    "parity_valid",
    "wrong_valid_word",
    "replay_equal",
)
INT_COLUMNS = (
    "B",
    "P",
    "E",
    "frame",
    "coded_bit_errors",
    "information_bit_errors",
    "syndrome_weight",
    "tie_count",
    "primary_allocated_bytes",
    "replay_allocated_bytes",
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
REQUIRED_COLUMNS = {
    "attempt_id",
    "tier",
    "arm",
    "outcome_class",
    *HASH_COLUMNS,
    *BOOL_COLUMNS,
    *INT_COLUMNS,
    *FLOAT_COLUMNS,
}
DIAGNOSTICS = (
    "syndrome_weight",
    "fractionality",
    "primal_rms",
    "soft_parity_distance",
    "replica_parity_distance",
    "multiplier_rms",
    "channel_component",
    "binary_component",
)
EFFECTS = (
    ("B", ("B",)),
    ("P", ("P",)),
    ("E", ("E",)),
    ("B:P", ("B", "P")),
    ("B:E", ("B", "E")),
    ("P:E", ("P", "E")),
    ("B:P:E", ("B", "P", "E")),
)


def sha256_file(path: Path) -> str:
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


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def load_scored(path: Path, tier: str) -> pd.DataFrame:
    require(path.is_file(), f"missing scored table: {path}")
    table = pd.read_csv(path, dtype=str, keep_default_na=False)
    missing = sorted(REQUIRED_COLUMNS - set(table.columns))
    require(not missing, f"{path} lacks required columns: {missing}")
    require(len(table) > 0, f"{path} is empty")

    table["tier"] = table["tier"].astype(str)
    table["arm"] = table["arm"].astype(str).str.zfill(3)
    table["outcome_class"] = table["outcome_class"].astype(str)
    for column in BOOL_COLUMNS:
        table[column] = [parse_bool(value, label=column) for value in table[column]]
    for column in INT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(np.int64)
    for column in FLOAT_COLUMNS:
        table[column] = pd.to_numeric(table[column], errors="raise").astype(float)

    require(set(table["tier"]) == {tier},
            f"{path} contains tiers other than {tier!r}")
    require(set(table["arm"]) == set(ARMS),
            f"{path} arm set is {sorted(set(table['arm']))}, expected {list(ARMS)}")
    require(np.isfinite(table[list(FLOAT_COLUMNS)].to_numpy(dtype=float)).all(),
            f"{path} contains a nonfinite scientific or telemetry value")
    require((table["primary_seconds"] >= 0).all() and
            (table["replay_seconds"] >= 0).all(),
            f"{path} contains negative timing")
    require((table["primary_allocated_bytes"] >= 0).all() and
            (table["replay_allocated_bytes"] >= 0).all(),
            f"{path} contains negative allocation telemetry")
    require(table["replay_equal"].all(), f"{path} contains a replay mismatch")
    for column in HASH_COLUMNS:
        valid_hash = table[column].str.fullmatch(r"[0-9a-f]{64}", case=False,
                                                 na=False)
        require(valid_hash.all(), f"{path} contains an invalid {column}")
    require(((table["information_bit_errors"] >= 0) &
             (table["information_bit_errors"] <= INFORMATION_BITS)).all(),
            f"{path} contains an invalid information-bit error count")
    require(((table["coded_bit_errors"] >= 0) &
             (table["coded_bit_errors"] <= CODED_BITS)).all(),
            f"{path} contains an invalid coded-bit error count")

    # The arm label and explicit factor columns are independently checked.
    for arm in ARMS:
        rows = table[table["arm"] == arm]
        expected = tuple(int(bit) for bit in arm)
        actual = set(zip(rows["B"], rows["P"], rows["E"]))
        require(actual == {expected},
                f"arm {arm} does not encode B,P,E={expected}: {sorted(actual)}")

    allowed_classes = {"exact_word", "wrong_valid_word", "parity_invalid", "tie"}
    require(set(table["outcome_class"]).issubset(allowed_classes),
            f"{path} has unknown outcome classes: "
            f"{sorted(set(table['outcome_class']) - allowed_classes)}")
    expected_wrong = table["parity_valid"] & ~table["exact_word"]
    require((table["wrong_valid_word"] == expected_wrong).all(),
            f"{path} has inconsistent wrong-valid labels")
    expected_class = np.where(
        table["tie_count"] > 0,
        "tie",
        np.where(table["exact_word"], "exact_word",
                 np.where(table["wrong_valid_word"], "wrong_valid_word",
                          "parity_invalid")),
    )
    require(np.array_equal(table["outcome_class"].to_numpy(), expected_class),
            f"{path} has inconsistent outcome-class priority")

    table["base_outcome_class"] = np.where(
        table["exact_word"], "exact_word",
        np.where(table["wrong_valid_word"], "wrong_valid_word", "parity_invalid"),
    )
    return table.sort_values(["snr_db", "frame", "arm"], kind="stable").reset_index(drop=True)


def validate_complete_grid(table: pd.DataFrame, *, tier: str,
                           snrs: Sequence[float]) -> None:
    expected_snrs = set(float(value) for value in snrs)
    actual_snrs = set(float(value) for value in table["snr_db"].unique())
    require(actual_snrs == expected_snrs,
            f"{tier} SNR grid is {sorted(actual_snrs)}, expected {sorted(expected_snrs)}")
    require(set(table["frame"].unique()) == set(FRAMES),
            f"{tier} frame population is not exactly 1:200")
    expected_rows = len(ARMS) * len(snrs) * len(FRAMES)
    require(len(table) == expected_rows,
            f"{tier} has {len(table)} rows, expected {expected_rows}")
    duplicate = table.duplicated(["snr_db", "frame", "arm"], keep=False)
    require(not duplicate.any(), f"{tier} has duplicate (SNR,frame,arm) rows")

    grouped = table.groupby(["snr_db", "frame"], sort=True, observed=True)
    for key, rows in grouped:
        require(len(rows) == 8 and set(rows["arm"]) == set(ARMS),
                f"{tier} input {key} lacks the complete eight-arm set")
        for column in PAIR_HASH_COLUMNS:
            require(rows[column].nunique(dropna=False) == 1,
                    f"{tier} input {key} differs across arms in {column}")
    for column in ("graph_sha256", "schedule_sha256"):
        require(table[column].nunique(dropna=False) == 1,
                f"{tier} has more than one {column}")


def validate_cross_tier(strict: pd.DataFrame, retuned: pd.DataFrame) -> None:
    for column in ("graph_sha256", "schedule_sha256"):
        require(strict[column].iloc[0] == retuned[column].iloc[0],
                f"strict and retuned tiers differ in {column}")
    left = strict[np.isclose(strict["snr_db"], PRIMARY_SNR)][
        ["frame", "arm", *PAIR_HASH_COLUMNS]
    ].sort_values(["frame", "arm"]).reset_index(drop=True)
    right = retuned[["frame", "arm", *PAIR_HASH_COLUMNS]].sort_values(
        ["frame", "arm"]).reset_index(drop=True)
    require(len(left) == len(right), "strict and retuned 1.5 dB grids differ in size")
    require(np.array_equal(left[["frame", "arm"]].to_numpy(),
                           right[["frame", "arm"]].to_numpy()),
            "strict and retuned 1.5 dB keys differ")
    for column in PAIR_HASH_COLUMNS:
        require(np.array_equal(left[column].to_numpy(), right[column].to_numpy()),
                f"strict and retuned 1.5 dB inputs differ in {column}")


def quantile(values: Iterable[float], probability: float) -> float:
    array = np.asarray(list(values), dtype=float)
    return float(np.quantile(array, probability))


def aggregate_table(all_rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (tier, arm, snr), rows in all_rows.groupby(
            ["tier", "arm", "snr_db"], sort=True, observed=True):
        frames = len(rows)
        info_errors = int(rows["information_bit_errors"].sum())
        coded_errors = int(rows["coded_bit_errors"].sum())
        exact = int(rows["exact_word"].sum())
        zero_ber_marker = 0.5 / (frames * INFORMATION_BITS)
        records.append({
            "tier": tier,
            "arm": arm,
            "B": int(rows["B"].iloc[0]),
            "P": int(rows["P"].iloc[0]),
            "E": int(rows["E"].iloc[0]),
            "snr_db": float(snr),
            "frames": frames,
            "information_bits": frames * INFORMATION_BITS,
            "information_bit_errors": info_errors,
            "information_ber": info_errors / (frames * INFORMATION_BITS),
            "information_ber_plot": (info_errors / (frames * INFORMATION_BITS)
                                     if info_errors else zero_ber_marker),
            "zero_error_half_count_marker": zero_ber_marker,
            "coded_bits": frames * CODED_BITS,
            "coded_bit_errors": coded_errors,
            "coded_ber": coded_errors / (frames * CODED_BITS),
            "exact_recoveries": exact,
            "exact_recovery_rate": exact / frames,
            "parity_valid": int(rows["parity_valid"].sum()),
            "wrong_valid_words": int(rows["wrong_valid_word"].sum()),
            "parity_invalid_words": int((~rows["parity_valid"]).sum()),
            "tie_cases": int((rows["tie_count"] > 0).sum()),
            "total_readout_ties": int(rows["tie_count"].sum()),
            "median_syndrome_weight": float(rows["syndrome_weight"].median()),
            "median_fractionality": float(rows["fractionality"].median()),
            "median_primal_rms": float(rows["primal_rms"].median()),
            "median_soft_parity_distance": float(rows["soft_parity_distance"].median()),
            "median_replica_parity_distance": float(
                rows["replica_parity_distance"].median()),
            "median_multiplier_rms": float(rows["multiplier_rms"].median()),
            "median_primary_seconds": float(rows["primary_seconds"].median()),
            "median_replay_seconds": float(rows["replay_seconds"].median()),
        })
    return pd.DataFrame.from_records(records).sort_values(
        ["tier", "arm", "snr_db"]).reset_index(drop=True)


def frame_matrix(rows: pd.DataFrame, column: str) -> np.ndarray:
    pivot = rows.pivot(index="frame", columns="arm", values=column).reindex(
        index=FRAMES, columns=ARMS)
    require(not pivot.isna().any().any(), f"incomplete matrix for {column}")
    return pivot.to_numpy(dtype=float)


def effect_coefficients() -> dict[str, np.ndarray]:
    levels = np.asarray([[2 * int(bit) - 1 for bit in arm] for arm in ARMS],
                        dtype=float)
    by_factor = {"B": levels[:, 0], "P": levels[:, 1], "E": levels[:, 2]}
    return {
        name: np.prod(np.column_stack([by_factor[factor] for factor in factors]),
                      axis=1) / 4.0
        for name, factors in EFFECTS
    }


def bootstrap_indices() -> np.ndarray:
    rng = np.random.default_rng(BOOTSTRAP_SEED)
    return rng.integers(0, len(FRAMES),
                        size=(BOOTSTRAP_REPLICATES, len(FRAMES)), endpoint=False)


def factorial_effects(all_rows: pd.DataFrame,
                      indices: np.ndarray) -> pd.DataFrame:
    coefficients = effect_coefficients()
    work: list[tuple[dict[str, object], np.ndarray]] = []
    for (tier, snr), rows in all_rows.groupby(["tier", "snr_db"],
                                               sort=True, observed=True):
        outcomes = frame_matrix(rows, "exact_word")
        for name, _ in EFFECTS:
            per_frame = outcomes @ coefficients[name]
            bootstrap = per_frame[indices].mean(axis=1)
            record = {
                "tier": tier,
                "snr_db": float(snr),
                "effect": name,
                "estimate": float(per_frame.mean()),
                "estimate_percentage_points": float(100.0 * per_frame.mean()),
                "ci_low": quantile(bootstrap, 0.025),
                "ci_high": quantile(bootstrap, 0.975),
                "ci_low_percentage_points": 100.0 * quantile(bootstrap, 0.025),
                "ci_high_percentage_points": 100.0 * quantile(bootstrap, 0.975),
                "bootstrap_replicates": BOOTSTRAP_REPLICATES,
                "bootstrap_seed": BOOTSTRAP_SEED,
                "effect_convention": "one-quarter paired 2^3 contrast",
                "primary_panel": bool(tier == "strict" and
                                      math.isclose(float(snr), PRIMARY_SNR)),
            }
            work.append((record, bootstrap))

    # A simultaneous interval is useful for the registered seven-effect
    # primary panel.  It is in addition to, not a replacement for, the
    # registered pointwise percentile interval.
    primary = [(record, boot) for record, boot in work if record["primary_panel"]]
    if primary:
        centered = np.column_stack(
            [np.abs(boot - float(record["estimate"])) for record, boot in primary])
        radius = float(np.quantile(centered.max(axis=1), 0.95))
    else:
        radius = math.nan
    records = []
    for record, _ in work:
        if record["primary_panel"]:
            point = float(record["estimate"])
            record["simultaneous_ci_low"] = point - radius
            record["simultaneous_ci_high"] = point + radius
            record["simultaneous_ci_low_percentage_points"] = 100.0 * (point - radius)
            record["simultaneous_ci_high_percentage_points"] = 100.0 * (point + radius)
        else:
            record["simultaneous_ci_low"] = math.nan
            record["simultaneous_ci_high"] = math.nan
            record["simultaneous_ci_low_percentage_points"] = math.nan
            record["simultaneous_ci_high_percentage_points"] = math.nan
        records.append(record)
    return pd.DataFrame.from_records(records).sort_values(
        ["tier", "snr_db", "effect"]).reset_index(drop=True)


def first_tested_s95(rates: np.ndarray, snrs: np.ndarray) -> tuple[float, str]:
    passing = np.flatnonzero(rates >= S95_TARGET)
    if len(passing) == 0:
        return math.nan, "right_censored"
    index = int(passing[0])
    return float(snrs[index]), "left_boundary" if index == 0 else "observed"


def s95_table(all_rows: pd.DataFrame, indices: np.ndarray) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for tier in ("strict", "retuned"):
        tier_rows = all_rows[all_rows["tier"] == tier]
        snrs = np.sort(tier_rows["snr_db"].unique().astype(float))
        for arm in ARMS:
            matrices = []
            observed_rates = []
            for snr in snrs:
                subset = tier_rows[(tier_rows["arm"] == arm) &
                                   np.isclose(tier_rows["snr_db"], snr)]
                ordered = subset.set_index("frame").reindex(FRAMES)
                require(not ordered["exact_word"].isna().any(),
                        f"incomplete S95 input for {tier} arm {arm} at {snr}")
                values = ordered["exact_word"].to_numpy(dtype=float)
                matrices.append(values)
                observed_rates.append(float(values.mean()))
            estimate, status = first_tested_s95(np.asarray(observed_rates), snrs)
            bootstrap_thresholds = np.full(BOOTSTRAP_REPLICATES, np.nan)
            bootstrap_status = []
            for replicate in range(BOOTSTRAP_REPLICATES):
                rates = np.asarray([values[indices[replicate]].mean()
                                    for values in matrices])
                value, replicate_status = first_tested_s95(rates, snrs)
                bootstrap_thresholds[replicate] = value
                bootstrap_status.append(replicate_status)
            finite = bootstrap_thresholds[np.isfinite(bootstrap_thresholds)]
            right_fraction = float(np.mean(np.asarray(bootstrap_status) ==
                                           "right_censored"))
            left_fraction = float(np.mean(np.asarray(bootstrap_status) ==
                                          "left_boundary"))
            display = (f">{snrs[-1]:.2f} dB" if status == "right_censored"
                       else f"{estimate:.2f} dB")
            records.append({
                "tier": tier,
                "arm": arm,
                "s95_snr_db": estimate,
                "s95_status": status,
                "s95_display": display,
                "target_exact_recovery_rate": S95_TARGET,
                "tested_snr_min_db": float(snrs[0]),
                "tested_snr_max_db": float(snrs[-1]),
                "finite_bootstrap_ci_low_db": (quantile(finite, 0.025)
                                                if len(finite) else math.nan),
                "finite_bootstrap_ci_high_db": (quantile(finite, 0.975)
                                                 if len(finite) else math.nan),
                "bootstrap_right_censored_fraction": right_fraction,
                "bootstrap_left_boundary_fraction": left_fraction,
                "bootstrap_replicates": BOOTSTRAP_REPLICATES,
                "bootstrap_seed": BOOTSTRAP_SEED,
                "interpolation_used": False,
            })
    return pd.DataFrame.from_records(records).sort_values(
        ["tier", "arm"]).reset_index(drop=True)


def runtime_table(all_rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (tier, arm), rows in all_rows.groupby(["tier", "arm"], sort=True,
                                              observed=True):
        for scope, subset, snr in [
            ("all_tested_snrs", rows, math.nan),
            *[("single_snr", group, float(value))
              for value, group in rows.groupby("snr_db", sort=True)],
        ]:
            seconds = subset["primary_seconds"].to_numpy(dtype=float)
            replay_seconds = subset["replay_seconds"].to_numpy(dtype=float)
            allocations = subset["primary_allocated_bytes"].to_numpy(dtype=float)
            records.append({
                "tier": tier,
                "arm": arm,
                "scope": scope,
                "snr_db": snr,
                "cases": len(subset),
                "median_primary_seconds": float(np.median(seconds)),
                "q25_primary_seconds": quantile(seconds, 0.25),
                "q75_primary_seconds": quantile(seconds, 0.75),
                "mean_primary_seconds": float(seconds.mean()),
                "median_replay_seconds": float(np.median(replay_seconds)),
                "median_seconds_per_1000_information_bits":
                    float(np.median(seconds) * 1000.0 / INFORMATION_BITS),
                "median_primary_allocated_bytes": float(np.median(allocations)),
                "timing_in_replay_identity": False,
            })
    return pd.DataFrame.from_records(records).sort_values(
        ["tier", "arm", "scope", "snr_db"], na_position="first").reset_index(drop=True)


def failure_table(all_rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (tier, arm, snr), rows in all_rows.groupby(
            ["tier", "arm", "snr_db"], sort=True, observed=True):
        base_counts = rows["base_outcome_class"].value_counts()
        scorer_counts = rows["outcome_class"].value_counts()
        records.append({
            "tier": tier,
            "arm": arm,
            "snr_db": float(snr),
            "frames": len(rows),
            "exact_word": int(base_counts.get("exact_word", 0)),
            "wrong_valid_word": int(base_counts.get("wrong_valid_word", 0)),
            "parity_invalid": int(base_counts.get("parity_invalid", 0)),
            "tie_overlay_cases": int((rows["tie_count"] > 0).sum()),
            "scorer_exact_word": int(scorer_counts.get("exact_word", 0)),
            "scorer_wrong_valid_word": int(scorer_counts.get("wrong_valid_word", 0)),
            "scorer_parity_invalid": int(scorer_counts.get("parity_invalid", 0)),
            "scorer_tie": int(scorer_counts.get("tie", 0)),
        })
    output = pd.DataFrame.from_records(records).sort_values(
        ["tier", "arm", "snr_db"]).reset_index(drop=True)
    require(((output["exact_word"] + output["wrong_valid_word"] +
              output["parity_invalid"]) == output["frames"]).all(),
            "base outcome classes do not partition every arm/SNR")
    require(((output["scorer_exact_word"] + output["scorer_wrong_valid_word"] +
              output["scorer_parity_invalid"] + output["scorer_tie"]) ==
             output["frames"]).all(),
            "scorer outcome classes do not partition every arm/SNR")
    return output


def diagnostic_table(all_rows: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for (tier, arm, snr), arm_rows in all_rows.groupby(
            ["tier", "arm", "snr_db"], sort=True, observed=True):
        groups = [("all", arm_rows)]
        groups.extend((outcome, rows) for outcome, rows in arm_rows.groupby(
            "base_outcome_class", sort=True, observed=True))
        for outcome, rows in groups:
            for diagnostic in DIAGNOSTICS:
                values = rows[diagnostic].to_numpy(dtype=float)
                records.append({
                    "tier": tier,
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
        ["tier", "arm", "snr_db", "outcome_class", "diagnostic"]).reset_index(drop=True)


def write_csv(table: pd.DataFrame, path: Path) -> None:
    table.to_csv(path, index=False, float_format="%.17g", lineterminator="\n")


def toml_string(value: object) -> str:
    return json.dumps(str(value), ensure_ascii=True)


def write_tier_aliases(run_root: Path, tier: str, scored_path: Path,
                       aggregate: pd.DataFrame, effects: pd.DataFrame,
                       s95: pd.DataFrame, runtime: pd.DataFrame,
                       source_path: Path) -> list[Path]:
    """Emit the filenames promised by the prospective experiment cards.

    These are derived aliases of the validated scorer and analysis products;
    they do not replace the candidate commit or scorer receipt.
    """
    tier_root = run_root / tier
    frames_path = tier_root / "frames.csv"
    shutil.copyfile(scored_path, frames_path)
    outputs = [frames_path]
    selections = {
        "aggregate.csv": aggregate[aggregate["tier"] == tier],
        "effects.csv": effects[effects["tier"] == tier],
        "s95.csv": s95[s95["tier"] == tier],
        "timing.csv": runtime[runtime["tier"] == tier],
    }
    for name, table in selections.items():
        destination = tier_root / name
        write_csv(table.reset_index(drop=True), destination)
        outputs.append(destination)

    manifest_path = tier_root / "manifest.toml"
    attempt_ids = pd.read_csv(scored_path, usecols=["attempt_id"], dtype=str)[
        "attempt_id"].unique()
    require(len(attempt_ids) == 1,
            f"{tier} scored table contains more than one attempt_id")
    lines = [
        "schema_version = 1",
        f"tier = {toml_string(tier)}",
        f"attempt_id = {toml_string(attempt_ids[0])}",
        f"created_utc = {toml_string(datetime.now(timezone.utc).isoformat())}",
        f"analysis_source_sha256 = {toml_string(sha256_file(source_path))}",
        f"scored_frames_sha256 = {toml_string(sha256_file(scored_path))}",
        "complete_eight_arm_paired_grid = true",
        "common_input_hashes_verified = true",
        "scientific_trace_replay_equal = true",
        "timing_in_replay_identity = false",
        "",
        "[artifact_sha256]",
    ]
    for output in outputs:
        lines.append(f"{toml_string(output.name)} = {toml_string(sha256_file(output))}")
    manifest_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    outputs.append(manifest_path)
    completion_path = tier_root / "completion.toml"
    tier_aggregate = aggregate[aggregate["tier"] == tier]
    completion_lines = [
        "schema_version = 1",
        f"tier = {toml_string(tier)}",
        f"attempt_id = {toml_string(attempt_ids[0])}",
        'status = "complete"',
        f"completed_utc = {toml_string(datetime.now(timezone.utc).isoformat())}",
        f"scored_rows = {len(pd.read_csv(scored_path))}",
        f"arm_snr_cells = {len(tier_aggregate)}",
        "all_registered_cases_present = true",
        "all_scientific_replays_equal = true",
        "candidate_committed_before_truth_scoring = true",
        f"manifest_sha256 = {toml_string(sha256_file(manifest_path))}",
    ]
    completion_path.write_text("\n".join(completion_lines) + "\n",
                               encoding="utf-8")
    outputs.append(completion_path)
    return outputs


def arm_label(arm: str) -> str:
    return f"B{arm[0]}P{arm[1]}E{arm[2]}"


def style_axis(axis: plt.Axes) -> None:
    axis.grid(True, color="#dce3eb", linewidth=0.7, alpha=0.9)
    axis.set_axisbelow(True)
    for spine in axis.spines.values():
        spine.set_color("#64748b")


def save_figure(figure: plt.Figure, path: Path) -> None:
    figure.savefig(path, bbox_inches="tight", metadata={
        "Title": path.stem,
        "Subject": "Measured RQ3 check-local factorial AWGN analysis",
    })
    plt.close(figure)


def plot_waterfall(aggregate: pd.DataFrame, path: Path) -> None:
    strict = aggregate[aggregate["tier"] == "strict"]
    figure, axes = plt.subplots(2, 4, figsize=(11.2, 5.8), sharex=True, sharey=True)
    for axis, arm in zip(axes.ravel(), ARMS):
        rows = strict[strict["arm"] == arm].sort_values("snr_db")
        zero = rows["information_bit_errors"].to_numpy() == 0
        axis.plot(rows["snr_db"], rows["information_ber_plot"], color="#1261a0",
                  linewidth=1.7, marker="o", markersize=4)
        if zero.any():
            axis.scatter(rows.loc[zero, "snr_db"],
                         rows.loc[zero, "information_ber_plot"], facecolors="white",
                         edgecolors="#1261a0", linewidths=1.3, s=30, zorder=4,
                         label="0 errors; half-count plot marker")
        axis.set_yscale("log")
        axis.set_title(arm_label(arm), fontsize=9)
        axis.set_xticks(STRICT_SNRS)
        axis.tick_params(labelsize=7)
        style_axis(axis)
    for axis in axes[:, 0]:
        axis.set_ylabel("Information-bit BER", fontsize=8)
    for axis in axes[-1, :]:
        axis.set_xlabel(r"$E_s/N_0$ (dB)", fontsize=8)
    figure.suptitle("Measured strict factorial BER waterfalls (200 frames per point)",
                    fontsize=12, fontweight="bold")
    figure.text(0.5, 0.01,
                "Open markers at zero observed errors use 0.5/(200x5100) only for log plotting.",
                ha="center", fontsize=7, color="#475569")
    figure.tight_layout(rect=(0, 0.04, 1, 0.95))
    save_figure(figure, path)


def recovery_grid(aggregate: pd.DataFrame, tier: str, exact: bool = True) -> np.ndarray:
    rows = aggregate[(aggregate["tier"] == tier) &
                     np.isclose(aggregate["snr_db"], PRIMARY_SNR)]
    value = "exact_recoveries" if exact else "information_ber"
    values = {row.arm: getattr(row, value) for row in rows.itertuples()}
    require(set(values) == set(ARMS), f"missing {tier} 1.5 dB cells")
    # One panel per E: rows B=0,1 and columns P=0,1.
    return np.asarray([[[values[f"{b}{p}{e}"] for p in (0, 1)] for b in (0, 1)]
                       for e in (0, 1)], dtype=float)


def plot_interaction_heatmaps(aggregate: pd.DataFrame, path: Path) -> None:
    figure, axes = plt.subplots(2, 2, figsize=(8.2, 6.8))
    for row_index, tier in enumerate(("strict", "retuned")):
        grid = recovery_grid(aggregate, tier)
        for e in (0, 1):
            axis = axes[row_index, e]
            image = axis.imshow(grid[e], vmin=0, vmax=200, cmap="YlGnBu", aspect="auto")
            for b in (0, 1):
                for p in (0, 1):
                    color = "white" if grid[e, b, p] > 115 else "#0f172a"
                    axis.text(p, b, f"{int(grid[e, b, p])}/200", ha="center",
                              va="center", color=color, fontsize=11, fontweight="bold")
            axis.set_xticks((0, 1), ("P=0", "P=1"))
            axis.set_yticks((0, 1), ("B=0", "B=1"))
            axis.set_title(f"{tier.capitalize()}, E={e}", fontsize=10)
    figure.colorbar(image, ax=axes.ravel().tolist(), shrink=0.82,
                    label="Exact transmitted-word recoveries / 200")
    figure.suptitle("Measured 1.5 dB interaction maps", fontsize=13,
                    fontweight="bold")
    figure.text(0.5, 0.015,
                "Strict cells isolate frozen operations; retuned cells are arm-optimized descriptive comparisons.",
                ha="center", fontsize=8, color="#475569")
    figure.subplots_adjust(left=0.08, right=0.87, bottom=0.08, top=0.90,
                           wspace=0.22, hspace=0.30)
    save_figure(figure, path)


def plot_factorial_effects(effects: pd.DataFrame, path: Path) -> None:
    rows = effects[(effects["tier"] == "strict") &
                   np.isclose(effects["snr_db"], PRIMARY_SNR)].copy()
    order = [name for name, _ in EFFECTS]
    rows["effect"] = pd.Categorical(rows["effect"], categories=order, ordered=True)
    rows = rows.sort_values("effect")
    y = np.arange(len(rows))
    points = rows["estimate_percentage_points"].to_numpy()
    low = rows["ci_low_percentage_points"].to_numpy()
    high = rows["ci_high_percentage_points"].to_numpy()
    sim_low = rows["simultaneous_ci_low_percentage_points"].to_numpy()
    sim_high = rows["simultaneous_ci_high_percentage_points"].to_numpy()
    figure, axis = plt.subplots(figsize=(8.0, 4.7))
    axis.hlines(y, sim_low, sim_high, color="#94a3b8", linewidth=5,
                label="Simultaneous 95% interval")
    axis.errorbar(points, y, xerr=np.vstack((points - low, high - points)),
                  fmt="o", color="#9b1c31", ecolor="#9b1c31", capsize=3,
                  linewidth=1.4, label="Paired percentile 95% interval")
    axis.axvline(0, color="#1e293b", linewidth=1)
    axis.set_yticks(y, [str(value) for value in rows["effect"]])
    axis.invert_yaxis()
    axis.set_xlabel("Effect on exact-word recovery (percentage points)")
    axis.set_title("Strict 1.5 dB paired factorial effects", fontweight="bold")
    axis.legend(frameon=False, fontsize=8, loc="best")
    style_axis(axis)
    figure.tight_layout()
    save_figure(figure, path)


def plot_failure_mechanisms(failure: pd.DataFrame, diagnostics: pd.DataFrame,
                            path: Path) -> None:
    rows = failure[(failure["tier"] == "strict") &
                   np.isclose(failure["snr_db"], PRIMARY_SNR)].set_index("arm").loc[list(ARMS)]
    figure, axes = plt.subplots(1, 2, figsize=(11.0, 4.8))
    axis = axes[0]
    bottom = np.zeros(len(ARMS))
    classes = (
        ("exact_word", "Exact word", "#2f855a"),
        ("wrong_valid_word", "Wrong parity-valid", "#d69e2e"),
        ("parity_invalid", "Parity-invalid", "#c53030"),
    )
    for column, label, color in classes:
        values = rows[column].to_numpy(dtype=float)
        axis.bar(np.arange(len(ARMS)), values, bottom=bottom, color=color,
                 width=0.72, label=label)
        bottom += values
    ties = rows["tie_overlay_cases"].to_numpy(dtype=float)
    if np.any(ties):
        axis.scatter(np.arange(len(ARMS)), np.minimum(198, bottom - ties / 2),
                     marker="x", color="#111827", label="Tie-case overlay")
    axis.set_xticks(np.arange(len(ARMS)), [arm_label(arm) for arm in ARMS],
                    rotation=45, ha="right")
    axis.set_ylabel("Frames / 200")
    axis.set_title("Terminal hard-output classes")
    axis.legend(frameon=False, fontsize=7)
    style_axis(axis)

    axis = axes[1]
    selected = diagnostics[(diagnostics["tier"] == "strict") &
                           np.isclose(diagnostics["snr_db"], PRIMARY_SNR) &
                           (diagnostics["outcome_class"] == "all")]
    metrics = ("fractionality", "primal_rms", "soft_parity_distance")
    x = np.arange(len(ARMS))
    width = 0.24
    for offset, metric in enumerate(metrics):
        values = []
        for arm in ARMS:
            group = selected[(selected["arm"] == arm) &
                             (selected["diagnostic"] == metric)]
            values.append(float(group["median"].iloc[0]) if len(group) else math.nan)
        maximum = max(values) if max(values) > 0 else 1.0
        axis.bar(x + (offset - 1) * width, np.asarray(values) / maximum,
                 width=width, label=f"{metric} / {maximum:.2g}")
    axis.set_xticks(x, [arm_label(arm) for arm in ARMS], rotation=45, ha="right")
    axis.set_ylabel("Within-diagnostic normalized median")
    axis.set_ylim(0, 1.08)
    axis.set_title("Soft-state mechanism diagnostics")
    axis.legend(frameon=False, fontsize=7)
    style_axis(axis)
    figure.suptitle("Measured strict failures and terminal mechanism at 1.5 dB",
                    fontsize=12, fontweight="bold")
    figure.tight_layout(rect=(0, 0, 1, 0.94))
    save_figure(figure, path)


def plot_strict_retuned(aggregate: pd.DataFrame, path: Path) -> None:
    rows = aggregate[np.isclose(aggregate["snr_db"], PRIMARY_SNR)].copy()
    strict = rows[rows["tier"] == "strict"].set_index("arm").loc[list(ARMS)]
    retuned = rows[rows["tier"] == "retuned"].set_index("arm").loc[list(ARMS)]
    x = np.arange(len(ARMS))
    width = 0.36
    figure, axes = plt.subplots(1, 2, figsize=(10.8, 4.4))
    axes[0].bar(x - width / 2, strict["exact_recoveries"], width,
                label="Strict", color="#64748b")
    axes[0].bar(x + width / 2, retuned["exact_recoveries"], width,
                label="Retuned", color="#0f766e")
    axes[0].axhline(190, color="#9b1c31", linestyle="--", linewidth=1,
                    label="95% threshold")
    axes[0].set_ylabel("Exact recoveries / 200")
    axes[0].set_title("Exact transmitted-word recovery")
    axes[0].legend(frameon=False, fontsize=8)
    style_axis(axes[0])

    zero_floor = 0.5 / (200 * INFORMATION_BITS)
    strict_ber = np.maximum(strict["information_ber"].to_numpy(dtype=float), zero_floor)
    retuned_ber = np.maximum(retuned["information_ber"].to_numpy(dtype=float), zero_floor)
    axes[1].bar(x - width / 2, strict_ber, width, label="Strict", color="#64748b")
    axes[1].bar(x + width / 2, retuned_ber, width, label="Retuned", color="#0f766e")
    axes[1].set_yscale("log")
    axes[1].set_ylabel("Information-bit BER")
    axes[1].set_title("Actual summed information-bit BER")
    axes[1].legend(frameon=False, fontsize=8)
    style_axis(axes[1])
    for axis in axes:
        axis.set_xticks(x, [arm_label(arm) for arm in ARMS], rotation=45, ha="right")
    figure.suptitle("Strict versus equal-budget retuned performance at 1.5 dB",
                    fontsize=12, fontweight="bold")
    figure.text(0.5, 0.01,
                "Retuned differences are arm-optimized descriptive comparisons, not isolated factor effects.",
                ha="center", fontsize=8, color="#475569")
    figure.tight_layout(rect=(0, 0.04, 1, 0.94))
    save_figure(figure, path)


def plot_engineering_tradeoff(runtime: pd.DataFrame, s95: pd.DataFrame,
                              path: Path) -> None:
    times = runtime[(runtime["tier"] == "strict") &
                    (runtime["scope"] == "all_tested_snrs")].set_index("arm")
    thresholds = s95[s95["tier"] == "strict"].set_index("arm")
    figure, axis = plt.subplots(figsize=(7.6, 5.0))
    maximum_snr = max(STRICT_SNRS)
    for arm in ARMS:
        x = float(times.loc[arm, "median_seconds_per_1000_information_bits"])
        row = thresholds.loc[arm]
        censored = row["s95_status"] == "right_censored"
        y = maximum_snr if censored else float(row["s95_snr_db"])
        axis.scatter([x], [y], s=52, color="#1261a0" if arm != "111" else "#9b1c31",
                     zorder=3)
        axis.annotate(arm_label(arm), (x, y), xytext=(4, 4),
                      textcoords="offset points", fontsize=8)
        if censored:
            axis.annotate("", xy=(x, y + 0.10), xytext=(x, y - 0.02),
                          arrowprops={"arrowstyle": "-|>", "color": "#334155",
                                      "linewidth": 1.0})
    axis.set_xlabel("Median primary seconds per 1000 information bits")
    axis.set_ylabel(r"First tested $S_{95}$ (dB; lower is better)")
    axis.set_title("Strict engineering trade-off", fontweight="bold")
    axis.text(0.02, 0.02, "Upward arrow: right-censored above 2.00 dB",
              transform=axis.transAxes, fontsize=8, color="#475569")
    style_axis(axis)
    figure.tight_layout()
    save_figure(figure, path)


def tex_number(value: float, digits: int = 3) -> str:
    if not math.isfinite(value):
        return "--"
    return f"{value:.{digits}g}"


def tex_arm_name(arm: str) -> str:
    word = {"0": "Zero", "1": "One"}
    return f"B{word[arm[0]]}P{word[arm[1]]}E{word[arm[2]]}"


def write_measured_values(path: Path, aggregate: pd.DataFrame,
                          effects: pd.DataFrame, s95: pd.DataFrame) -> None:
    lines = [
        "% Auto-generated measured values. Do not edit by hand.",
        r"\newcommand{\AblationEvidenceStatus}{Measured}",
        rf"\newcommand{{\AblationBootstrapReplicates}}{{{BOOTSTRAP_REPLICATES:,}}}",
        rf"\newcommand{{\AblationBootstrapSeed}}{{{BOOTSTRAP_SEED}}}",
    ]
    for tier, prefix in (("strict", "Strict"), ("retuned", "Retuned")):
        rows = aggregate[(aggregate["tier"] == tier) &
                         np.isclose(aggregate["snr_db"], PRIMARY_SNR)].set_index("arm")
        for arm in ARMS:
            row = rows.loc[arm]
            suffix = tex_arm_name(arm)
            lines.extend([
                rf"\newcommand{{\{prefix}Exact{suffix}}}{{{int(row['exact_recoveries'])}/200}}",
                rf"\newcommand{{\{prefix}InfoErrors{suffix}}}{{{int(row['information_bit_errors'])}}}",
                rf"\newcommand{{\{prefix}InfoBER{suffix}}}{{{tex_number(float(row['information_ber']), 4)}}}",
            ])
    primary = effects[(effects["tier"] == "strict") &
                      np.isclose(effects["snr_db"], PRIMARY_SNR)].set_index("effect")
    macro_names = {"B": "B", "P": "P", "E": "E", "B:P": "BP",
                   "B:E": "BE", "P:E": "PE", "B:P:E": "BPE"}
    for effect, macro in macro_names.items():
        row = primary.loc[effect]
        lines.append(
            rf"\newcommand{{\StrictEffect{macro}}}"
            rf"{{{float(row['estimate_percentage_points']):.2f} pp "
            rf"[{float(row['ci_low_percentage_points']):.2f}, "
            rf"{float(row['ci_high_percentage_points']):.2f}]}}")
    strict_s95 = s95[s95["tier"] == "strict"].set_index("arm")
    for arm in ARMS:
        display = str(strict_s95.loc[arm, "s95_display"]).replace(">", r"$>$")
        lines.append(rf"\newcommand{{\StrictS{tex_arm_name(arm)}}}{{{display}}}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def validate_outputs(aggregate: pd.DataFrame, effects: pd.DataFrame,
                     s95: pd.DataFrame, failure: pd.DataFrame) -> None:
    require(len(aggregate) == len(ARMS) * (len(STRICT_SNRS) + len(RETUNED_SNRS)),
            "aggregate table has the wrong number of cells")
    require(len(effects) == len(EFFECTS) * (len(STRICT_SNRS) + len(RETUNED_SNRS)),
            "effect table has the wrong number of effects")
    require(len(s95) == 2 * len(ARMS), "S95 table has the wrong number of rows")
    require((aggregate["information_bit_errors"] >= 0).all(),
            "aggregate contains negative error counts")
    require((aggregate["exact_recoveries"].between(0, 200)).all(),
            "aggregate contains invalid recovery counts")
    require((failure["frames"] == 200).all(), "failure table has incomplete cells")


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_root", type=Path,
                        help="root containing strict/ and retuned/ scored tables")
    arguments = parser.parse_args(argv)
    run_root = arguments.run_root.expanduser().resolve()
    strict_path = run_root / "strict" / "scored_frames.csv"
    retuned_path = run_root / "retuned" / "scored_frames.csv"

    strict = load_scored(strict_path, "strict")
    retuned = load_scored(retuned_path, "retuned")
    validate_complete_grid(strict, tier="strict", snrs=STRICT_SNRS)
    validate_complete_grid(retuned, tier="retuned", snrs=RETUNED_SNRS)
    validate_cross_tier(strict, retuned)
    all_rows = pd.concat([strict, retuned], ignore_index=True)

    indices = bootstrap_indices()
    aggregate = aggregate_table(all_rows)
    effects = factorial_effects(all_rows, indices)
    s95 = s95_table(all_rows, indices)
    runtime = runtime_table(all_rows)
    failure = failure_table(all_rows)
    diagnostics = diagnostic_table(all_rows)
    validate_outputs(aggregate, effects, s95, failure)

    analysis_root = run_root / "analysis"
    figure_root = analysis_root / "figures"
    figure_root.mkdir(parents=True, exist_ok=True)
    tables = {
        "aggregate.csv": aggregate,
        "effects.csv": effects,
        "s95.csv": s95,
        "runtime.csv": runtime,
        "failure.csv": failure,
        "diagnostics.csv": diagnostics,
    }
    for name, table in tables.items():
        write_csv(table, analysis_root / name)

    figure_paths = {
        "waterfall_map.pdf": lambda destination: plot_waterfall(aggregate, destination),
        "interaction_heatmaps.pdf": lambda destination: plot_interaction_heatmaps(
            aggregate, destination),
        "factorial_effects.pdf": lambda destination: plot_factorial_effects(
            effects, destination),
        "failure_mechanisms.pdf": lambda destination: plot_failure_mechanisms(
            failure, diagnostics, destination),
        "strict_retuned.pdf": lambda destination: plot_strict_retuned(
            aggregate, destination),
        "engineering_tradeoff.pdf": lambda destination: plot_engineering_tradeoff(
            runtime, s95, destination),
    }
    for name, renderer in figure_paths.items():
        renderer(figure_root / name)

    measured_values_path = analysis_root / "measured_values.tex"
    write_measured_values(measured_values_path, aggregate, effects, s95)

    artifacts = [analysis_root / name for name in tables]
    artifacts.extend(figure_root / name for name in figure_paths)
    artifacts.append(measured_values_path)
    source_path = Path(__file__).resolve()
    artifacts.extend(write_tier_aliases(
        run_root, "strict", strict_path, aggregate, effects, s95, runtime,
        source_path))
    artifacts.extend(write_tier_aliases(
        run_root, "retuned", retuned_path, aggregate, effects, s95, runtime,
        source_path))
    manifest = {
        "schema_version": 1,
        "analysis_status": "measured_complete_paired_factorial",
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "analysis_source": str(source_path),
        "analysis_source_sha256": sha256_file(source_path),
        "scored_inputs": {
            "strict": {"path": str(strict_path), "sha256": sha256_file(strict_path),
                       "rows": len(strict)},
            "retuned": {"path": str(retuned_path), "sha256": sha256_file(retuned_path),
                        "rows": len(retuned)},
        },
        "validation": {
            "expected_arms": list(ARMS),
            "expected_frames": "1:200",
            "strict_snr_db": list(STRICT_SNRS),
            "retuned_snr_db": list(RETUNED_SNRS),
            "complete_eight_arm_pairs": True,
            "common_physical_input_hashes_within_pairs": True,
            "common_1p5_db_input_hashes_across_tiers": True,
            "all_scientific_replays_equal": True,
        },
        "analysis_contract": {
            "information_bits_per_frame": INFORMATION_BITS,
            "coded_bits_per_frame": CODED_BITS,
            "ber_numerator": "summed information_bit_errors",
            "zero_error_log_marker": "0.5/(frames*information_bits)",
            "effect": "one-quarter paired 2^3 contrast",
            "effect_primary_snr_db": PRIMARY_SNR,
            "bootstrap": "paired frame-cluster percentile",
            "bootstrap_replicates": BOOTSTRAP_REPLICATES,
            "bootstrap_seed": BOOTSTRAP_SEED,
            "s95": "first tested SNR with exact recovery >=0.95; no interpolation",
            "right_censoring": "> maximum tested SNR",
            "outcome_classes_preserved": True,
            "ties_are_separate_overlay": True,
        },
        "artifact_sha256": {
            str(path.relative_to(run_root)): sha256_file(path) for path in artifacts
        },
    }
    manifest_path = analysis_root / "analysis_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n",
                             encoding="utf-8")
    print(f"analysis complete: {analysis_root}")
    print(f"manifest sha256: {sha256_file(manifest_path)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, pd.errors.ParserError) as error:
        print(f"analysis failed closed: {error}", file=sys.stderr)
        raise SystemExit(2)
