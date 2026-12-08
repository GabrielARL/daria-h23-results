#!/usr/bin/env python3
"""Analyze the registered smooth-product GBPE AWGN population.

This is a post-commit scorer consumer.  It reads only the new
``scored_frames.csv`` and the retained strict aggregate from the earlier
``G=0`` study.  The retained file is accepted only when its SHA-256 agrees
with the value written in the prospective experiment card.

The old and new curves are deliberately labelled as different objective
families.  Their overlay is descriptive: it is not a G main-effect estimate
and it is not a completed 2^4 factorial.

Usage
-----
    python analyze_smooth_product.py RUN_ROOT

``RUN_ROOT`` may instead be the scored CSV itself.  Outputs are written under
``RUN_ROOT/analysis`` (or beside a directly supplied CSV).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable, Sequence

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


ATTEMPT_ID = "RQ3-GBPE-G1-PRODUCT-AWGN-001"
ARMS = ("1000", "1010", "1100", "1110")
ARM_FACTORS = {
    "1000": (1, 0, 0, 0),
    "1010": (1, 0, 1, 0),
    "1100": (1, 1, 0, 0),
    "1110": (1, 1, 1, 0),
}
SNRS = (1.0, 1.25, 1.5, 1.75, 2.0)
FRAMES = tuple(range(1, 201))
PRIMARY_SNR = 1.5
INFORMATION_BITS = 5_100
CODED_BITS = 10_200
UPDATES = 100
S95_RECOVERIES = 190
BOOTSTRAP_REPLICATES = 10_000
BOOTSTRAP_SEED = 2_026_111_102
GRAPH_SHA256 = "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"

SCRIPT_PATH = Path(__file__).resolve()
EXPERIMENT_ROOT = SCRIPT_PATH.parent
REPO_ROOT = SCRIPT_PATH.parents[2]
DEFAULT_CARD = REPO_ROOT / "research" / "rq3_gbpe_g1_product_awgn_001_card.md"
DEFAULT_OLD_AGGREGATE = Path(
    "/home/gabiel/Documents/GitHub/bp-gd-runs/"
    "rq3-check-local-factorial-awgn-001-20261110/strict/aggregate.csv"
)

IDENTITY_COLUMNS = (
    "attempt_id", "arm", "G", "B", "P", "E", "snr_db", "frame"
)
TRUTH_COLUMNS = (
    "coded_bit_errors", "information_bit_errors", "exact_word",
    "wrong_valid_word", "outcome_class",
)
CANDIDATE_COLUMNS = (
    "update_count", "stop_reason", "syndrome_weight", "parity_valid",
    "tie_count", "fractionality", "saturation_count", "objective_total",
    "augmented_objective", "channel_component", "parity_component",
    "binary_component", "gradient_u_inf", "gradient_v_inf",
    "scaled_gradient_u_inf", "scaled_gradient_v_inf", "consensus_rms",
    "multiplier_rms", "product_parity_sum", "replica_product_parity_sum",
    "operator_sweeps", "diagnostic_evaluations", "edge_visits",
    "scalar_state_updates",
    "primary_seconds", "replay_seconds", "primary_allocated_bytes",
    "replay_allocated_bytes", "primary_gc_seconds", "replay_gc_seconds",
    "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
    "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
    "replay_equal",
)
PAIR_HASH_COLUMNS = ("noise_sha256", "received_sha256", "llr_sha256")
REQUIRED_HASH_COLUMNS = ("graph_sha256", *PAIR_HASH_COLUMNS)
REQUIRED_COLUMNS = {
    *IDENTITY_COLUMNS,
    *TRUTH_COLUMNS,
    *CANDIDATE_COLUMNS,
    *REQUIRED_HASH_COLUMNS,
}
BOOL_COLUMNS = ("exact_word", "wrong_valid_word", "parity_valid", "replay_equal")
INT_COLUMNS = (
    "G", "B", "P", "E", "frame", "coded_bit_errors",
    "information_bit_errors", "update_count", "syndrome_weight", "tie_count",
    "saturation_count", "operator_sweeps", "edge_visits",
    "diagnostic_evaluations", "scalar_state_updates",
    "primary_allocated_bytes", "replay_allocated_bytes",
    "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
    "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
)
FLOAT_COLUMNS = (
    "snr_db", "fractionality", "objective_total", "augmented_objective",
    "channel_component", "parity_component", "binary_component",
    "gradient_u_inf", "gradient_v_inf", "scaled_gradient_u_inf",
    "scaled_gradient_v_inf", "consensus_rms", "multiplier_rms",
    "product_parity_sum", "replica_product_parity_sum", "primary_seconds",
    "replay_seconds",
    "primary_gc_seconds", "replay_gc_seconds",
)
DIAGNOSTIC_COLUMNS = (
    "syndrome_weight", "fractionality", "saturation_count", "objective_total",
    "augmented_objective", "channel_component", "parity_component",
    "binary_component", "gradient_u_inf", "gradient_v_inf",
    "scaled_gradient_u_inf", "scaled_gradient_v_inf", "consensus_rms",
    "multiplier_rms", "product_parity_sum", "replica_product_parity_sum",
    "operator_sweeps", "diagnostic_evaluations", "edge_visits",
    "scalar_state_updates",
)

# The 2x2 effect convention matches an ordinary two-level factorial effect.
# The B:P value is one half of the raw difference-in-differences.
CONTRAST_COEFFICIENTS = {
    "B": np.asarray((-0.5, -0.5, +0.5, +0.5), dtype=float),
    "P": np.asarray((-0.5, +0.5, -0.5, +0.5), dtype=float),
    "B:P": np.asarray((+0.5, -0.5, -0.5, +0.5), dtype=float),
}
CONTRAST_CONVENTIONS = {
    "B": "average of B=1 minus B=0 over P",
    "P": "average of P=1 minus P=0 over B",
    "B:P": "one-half of [(B1P1-B1P0)-(B0P1-B0P0)]",
}

OLD_FAMILY = "retained G=0 squared parity-polytope distance"
NEW_FAMILY = "new G=1 smooth product penalty"
OVERLAY_WARNING = (
    "Descriptive overlay only: the old and new rows use different objectives, "
    "coordinates, state spaces, and solvers; differences are not a G effect."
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


def expected_old_aggregate_sha(card_path: Path) -> str:
    require(card_path.is_file(), f"missing prospective card: {card_path}")
    text = card_path.read_text(encoding="utf-8")
    match = re.search(
        r"old strict aggregate:\s*\n\s*`([0-9a-f]{64})`",
        text,
        flags=re.IGNORECASE,
    )
    require(match is not None,
            "prospective card does not contain the old strict aggregate SHA-256")
    return match.group(1).lower()


def load_new_scored(path: Path) -> pd.DataFrame:
    require(path.is_file(), f"missing new scored table: {path}")
    table = pd.read_csv(path, dtype=str, keep_default_na=False)
    missing = sorted(REQUIRED_COLUMNS - set(table.columns))
    require(not missing, f"{path} lacks required columns: {missing}")
    require(len(table) > 0, f"{path} is empty")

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
    require(len(table) == len(ARMS) * len(SNRS) * len(FRAMES),
            f"new scored table has {len(table)} rows; expected 4000")
    require(not table.duplicated(["arm", "snr_db", "frame"]).any(),
            "new scored table has duplicate arm/SNR/frame rows")

    for arm, factors in ARM_FACTORS.items():
        rows = table[table["arm"] == arm]
        actual = set(zip(rows["G"], rows["B"], rows["P"], rows["E"]))
        require(actual == {factors},
                f"arm {arm} does not encode G,B,P,E={factors}: {sorted(actual)}")

    require((table["update_count"] == UPDATES).all(),
            "not every new case attempted exactly 100 updates")
    require(set(table["stop_reason"]) == {"update_cap"},
            "new scored table contains a stop reason other than update_cap")
    require(table["replay_equal"].all(),
            "new scored table contains a scientific replay mismatch")
    require((table["primary_seconds"] >= 0).all() and
            (table["replay_seconds"] >= 0).all(),
            "new scored table contains negative timing")
    require((table["primary_allocated_bytes"] >= 0).all() and
            (table["replay_allocated_bytes"] >= 0).all(),
            "new scored table contains negative allocation telemetry")
    require((table["primary_gc_seconds"] >= 0).all() and
            (table["replay_gc_seconds"] >= 0).all(),
            "new scored table contains negative GC telemetry")
    for column in (
        "primary_peak_rss_before_bytes", "primary_peak_rss_after_bytes",
        "replay_peak_rss_before_bytes", "replay_peak_rss_after_bytes",
    ):
        # The runner uses -1 only when the Julia runtime cannot expose maxrss.
        require((table[column] >= -1).all(),
                f"{column} contains a value below the unavailable sentinel")
    for prefix in ("primary", "replay"):
        before = table[f"{prefix}_peak_rss_before_bytes"]
        after = table[f"{prefix}_peak_rss_after_bytes"]
        available = (before >= 0) & (after >= 0)
        require((after[available] >= before[available]).all(),
                f"{prefix} process-lifetime RSS high-water mark decreased")

    finite_columns = list(FLOAT_COLUMNS)
    require(np.isfinite(table[finite_columns].to_numpy(dtype=float)).all(),
            "new scored table contains a nonfinite required metric")
    p1 = table[table["P"] == 1]
    require(np.isfinite(
        p1[["gradient_v_inf", "consensus_rms", "multiplier_rms"]].to_numpy(
            dtype=float)).all(),
        "P=1 rows contain a nonfinite local-state diagnostic",
    )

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

    hash_columns = sorted(column for column in table.columns
                          if column.endswith("_sha256"))
    require(set(REQUIRED_HASH_COLUMNS).issubset(hash_columns),
            "new scored table lacks a required input hash")
    for column in hash_columns:
        valid = table[column].astype(str).str.fullmatch(
            r"[0-9a-f]{64}", case=False, na=False)
        require(valid.all(), f"new scored table contains an invalid {column}")
    require(set(table["graph_sha256"].str.lower()) == {GRAPH_SHA256},
            "new scored table graph hash differs from the card")
    for column in ("schedule_sha256", "source_sha256"):
        if column in table.columns:
            require(table[column].nunique(dropna=False) == 1,
                    f"new scored table contains more than one {column}")

    for key, rows in table.groupby(["snr_db", "frame"], sort=True,
                                    observed=True):
        require(len(rows) == len(ARMS) and set(rows["arm"]) == set(ARMS),
                f"physical input {key} lacks the complete four-arm pair")
        for column in PAIR_HASH_COLUMNS:
            require(rows[column].nunique(dropna=False) == 1,
                    f"physical input {key} differs across arms in {column}")

    return table.sort_values(["snr_db", "frame", "arm"],
                             kind="stable").reset_index(drop=True)


def load_old_aggregate(path: Path, card_path: Path) -> tuple[pd.DataFrame, str]:
    expected_sha = expected_old_aggregate_sha(card_path)
    actual_sha = sha256_file(path)
    require(actual_sha == expected_sha,
            "retained strict aggregate SHA-256 differs from the prospective card: "
            f"expected {expected_sha}, observed {actual_sha}")
    table = pd.read_csv(path, dtype={"arm": str, "tier": str})
    table["arm"] = table["arm"].astype(str).str.zfill(3)
    required = {
        "tier", "arm", "B", "P", "E", "snr_db", "frames",
        "information_bits", "information_bit_errors", "information_ber",
        "coded_bits", "coded_bit_errors", "coded_ber", "exact_recoveries",
        "parity_valid", "wrong_valid_words", "parity_invalid_words",
        "tie_cases", "total_readout_ties",
    }
    missing = sorted(required - set(table.columns))
    require(not missing, f"retained aggregate lacks columns: {missing}")
    require(set(table["tier"].astype(str)) == {"strict"},
            "retained aggregate contains a non-strict tier")
    require(set(table["arm"]) == {f"{value:03b}" for value in range(8)},
            "retained aggregate does not contain all eight BPE cells")
    require(set(table["snr_db"].astype(float)) == set(SNRS),
            "retained aggregate has the wrong SNR grid")
    require((pd.to_numeric(table["frames"], errors="raise") == 200).all(),
            "retained aggregate contains an incomplete cell")
    require(len(table) == 8 * len(SNRS),
            "retained aggregate has the wrong number of rows")
    return table.sort_values(["arm", "snr_db"]).reset_index(drop=True), actual_sha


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
            "comparison_scope": "new G=1,E=0 within-family measurement",
            "arm": arm,
            "G": 1,
            "B": int(cell["B"].iloc[0]),
            "P": int(cell["P"].iloc[0]),
            "E": 0,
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
        }
        for column in DIAGNOSTIC_COLUMNS:
            values = pd.to_numeric(cell[column], errors="coerce")
            record[f"median_{column}"] = (
                float(values.median()) if values.notna().any() else math.nan
            )
        records.append(record)
    aggregate = pd.DataFrame.from_records(records).sort_values(
        ["arm", "snr_db"]).reset_index(drop=True)
    require(len(aggregate) == len(ARMS) * len(SNRS),
            "new aggregate does not contain all 20 cells")
    require((aggregate["frames"] == 200).all(),
            "new aggregate contains an incomplete cell")
    return aggregate


def s95_table(aggregate: pd.DataFrame) -> pd.DataFrame:
    records: list[dict[str, object]] = []
    for arm in ARMS:
        rows = aggregate[aggregate["arm"] == arm].sort_values("snr_db")
        passing = rows[rows["exact_recoveries"] >= S95_RECOVERIES]
        if passing.empty:
            value = math.nan
            status = "right_censored"
            display = f">{max(SNRS):.2f} dB"
        else:
            value = float(passing.iloc[0]["snr_db"])
            status = "left_boundary" if math.isclose(value, min(SNRS)) else "observed"
            display = f"{value:.2f} dB"
        records.append({
            "arm": arm,
            "G": 1,
            "B": ARM_FACTORS[arm][1],
            "P": ARM_FACTORS[arm][2],
            "E": 0,
            "s95_snr_db": value,
            "s95_status": status,
            "s95_display": display,
            "criterion": "first tested SNR with at least 190/200 exact recoveries",
            "interpolation": "none",
        })
    return pd.DataFrame.from_records(records)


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
        primary_increment = primary_after - primary_before
        replay_increment = replay_after - replay_before
        records.append({
            "arm": arm,
            "G": 1,
            "B": ARM_FACTORS[arm][1],
            "P": ARM_FACTORS[arm][2],
            "E": 0,
            "scope": scope,
            "snr_db": snr if snr is not None else math.nan,
            "cases": len(cell),
            "median_primary_seconds": float(cell["primary_seconds"].median()),
            "p95_primary_seconds": quantile(cell["primary_seconds"], 0.95),
            "total_primary_seconds": float(cell["primary_seconds"].sum()),
            "median_replay_seconds": float(cell["replay_seconds"].median()),
            "p95_replay_seconds": quantile(cell["replay_seconds"], 0.95),
            "total_replay_seconds": float(cell["replay_seconds"].sum()),
            "median_primary_seconds_per_1000_information_bits": (
                float(cell["primary_seconds"].median()) * 1000 / INFORMATION_BITS
            ),
            "median_primary_allocated_mib": (
                float(cell["primary_allocated_bytes"].median()) / (1 << 20)
            ),
            "p95_primary_allocated_mib": (
                quantile(cell["primary_allocated_bytes"], 0.95) / (1 << 20)
            ),
            "median_replay_allocated_mib": (
                float(cell["replay_allocated_bytes"].median()) / (1 << 20)
            ),
            "median_primary_gc_seconds": float(cell["primary_gc_seconds"].median()),
            "median_replay_gc_seconds": float(cell["replay_gc_seconds"].median()),
            "primary_peak_rss_available_cases": int(len(primary_after)),
            "median_primary_peak_rss_before_mib": (
                float(primary_before.median()) if len(primary_before) else math.nan
            ),
            "median_primary_peak_rss_after_mib": (
                float(primary_after.median()) if len(primary_after) else math.nan
            ),
            "p95_primary_peak_rss_after_mib": (
                quantile(primary_after, 0.95) if len(primary_after) else math.nan
            ),
            "maximum_primary_peak_rss_after_mib": (
                float(primary_after.max()) if len(primary_after) else math.nan
            ),
            "median_primary_peak_rss_hwm_increment_mib": (
                float(primary_increment.median())
                if len(primary_increment) else math.nan
            ),
            "replay_peak_rss_available_cases": int(len(replay_after)),
            "median_replay_peak_rss_before_mib": (
                float(replay_before.median()) if len(replay_before) else math.nan
            ),
            "median_replay_peak_rss_after_mib": (
                float(replay_after.median()) if len(replay_after) else math.nan
            ),
            "p95_replay_peak_rss_after_mib": (
                quantile(replay_after, 0.95) if len(replay_after) else math.nan
            ),
            "maximum_replay_peak_rss_after_mib": (
                float(replay_after.max()) if len(replay_after) else math.nan
            ),
            "median_replay_peak_rss_hwm_increment_mib": (
                float(replay_increment.median())
                if len(replay_increment) else math.nan
            ),
            "peak_rss_scope": (
                "process-lifetime RSS high-water mark sampled before and after "
                "the separately timed pass; increment is not isolated per-pass peak"
            ),
            "operator_sweeps_per_case": int(cell["operator_sweeps"].iloc[0]),
            "edge_visits_per_case": int(cell["edge_visits"].iloc[0]),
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


def recovery_contrasts(rows: pd.DataFrame) -> pd.DataFrame:
    primary = rows[np.isclose(rows["snr_db"], PRIMARY_SNR)]
    matrix = primary.pivot(index="frame", columns="arm", values="exact_word").reindex(
        index=FRAMES, columns=ARMS)
    require(not matrix.isna().any().any(), "incomplete 1.5 dB recovery matrix")
    outcomes = matrix.to_numpy(dtype=float)
    per_frame = np.column_stack([
        outcomes @ CONTRAST_COEFFICIENTS[name]
        for name in CONTRAST_COEFFICIENTS
    ])
    estimates = per_frame.mean(axis=0)

    rng = np.random.default_rng(BOOTSTRAP_SEED)
    indices = rng.integers(0, len(FRAMES),
                          size=(BOOTSTRAP_REPLICATES, len(FRAMES)), endpoint=False)
    bootstrap = per_frame[indices].mean(axis=1)
    radius = quantile(np.max(np.abs(bootstrap - estimates), axis=1), 0.95)

    records: list[dict[str, object]] = []
    for index, name in enumerate(CONTRAST_COEFFICIENTS):
        values = bootstrap[:, index]
        estimate = float(estimates[index])
        low = quantile(values, 0.025)
        high = quantile(values, 0.975)
        records.append({
            "snr_db": PRIMARY_SNR,
            "contrast": name,
            "convention": CONTRAST_CONVENTIONS[name],
            "estimate": estimate,
            "estimate_percentage_points": 100 * estimate,
            "estimate_recoveries_per_200": 200 * estimate,
            "pointwise_ci_low": low,
            "pointwise_ci_high": high,
            "pointwise_ci_low_percentage_points": 100 * low,
            "pointwise_ci_high_percentage_points": 100 * high,
            "simultaneous_ci_low": estimate - radius,
            "simultaneous_ci_high": estimate + radius,
            "simultaneous_ci_low_percentage_points": 100 * (estimate - radius),
            "simultaneous_ci_high_percentage_points": 100 * (estimate + radius),
            "bootstrap_replicates": BOOTSTRAP_REPLICATES,
            "bootstrap_seed": BOOTSTRAP_SEED,
            "bootstrap_unit": "joint paired resampling of the 200 frame indices",
        })
    return pd.DataFrame.from_records(records)


def overlay_table(old: pd.DataFrame, new: pd.DataFrame) -> pd.DataFrame:
    old_e0 = old[pd.to_numeric(old["E"], errors="raise") == 0].copy()
    old_e0["source_arm"] = old_e0["arm"]
    old_e0["arm"] = (
        "0" + old_e0["B"].astype(int).astype(str) +
        old_e0["P"].astype(int).astype(str) + "0"
    )
    old_e0["G"] = 0
    old_e0["objective_family"] = OLD_FAMILY
    old_e0["comparison_scope"] = "descriptive_only_not_G_effect"
    if "information_ber_plot" not in old_e0.columns:
        marker = 0.5 / (old_e0["frames"].astype(float) * INFORMATION_BITS)
        old_e0["information_ber_plot"] = np.where(
            old_e0["information_bit_errors"].astype(int) > 0,
            old_e0["information_ber"].astype(float), marker)

    new_copy = new.copy()
    new_copy["source_arm"] = new_copy["arm"]
    new_copy["comparison_scope"] = "descriptive_only_not_G_effect"
    columns = (
        "objective_family", "comparison_scope", "source_arm", "arm", "G", "B",
        "P", "E", "snr_db", "frames", "information_bits",
        "information_bit_errors", "information_ber", "information_ber_plot",
        "coded_bits", "coded_bit_errors", "coded_ber", "exact_recoveries",
        "parity_valid", "wrong_valid_words", "parity_invalid_words",
        "tie_cases", "total_readout_ties",
    )
    combined = pd.concat([old_e0[list(columns)], new_copy[list(columns)]],
                         ignore_index=True)
    require(len(combined) == 2 * 4 * len(SNRS),
            "descriptive family overlay has the wrong number of rows")
    return combined.sort_values(
        ["B", "P", "G", "snr_db"]).reset_index(drop=True)


def prediction_summary(aggregate: pd.DataFrame) -> dict[str, object]:
    rows = aggregate[np.isclose(aggregate["snr_db"], PRIMARY_SNR)].set_index("arm")
    p_improvements = {
        "B0_1010_vs_1000": float(rows.loc["1000", "information_ber"] -
                                  rows.loc["1010", "information_ber"]),
        "B1_1110_vs_1100": float(rows.loc["1100", "information_ber"] -
                                  rows.loc["1110", "information_ber"]),
    }
    return {
        "prediction_1_1100_zero_exact_at_1p5db": {
            "held": bool(int(rows.loc["1100", "exact_recoveries"]) == 0),
            "observed_exact_recoveries": int(rows.loc["1100", "exact_recoveries"]),
        },
        "prediction_2_persistence_improves_information_ber_for_at_least_one_B_pair": {
            "held": bool(any(value > 0 for value in p_improvements.values())),
            "ber_reductions": p_improvements,
        },
        "prediction_3_no_arm_reaches_190_exact_at_1p5db": {
            "held": bool((rows["exact_recoveries"] < 190).all()),
            "observed_exact_recoveries": {
                arm: int(rows.loc[arm, "exact_recoveries"]) for arm in ARMS
            },
        },
        "prediction_4_no_wrong_valid_word_or_tie": {
            "held": bool((aggregate["wrong_valid_words"] == 0).all() and
                         (aggregate["tie_cases"] == 0).all()),
            "wrong_valid_words": int(aggregate["wrong_valid_words"].sum()),
            "tie_cases": int(aggregate["tie_cases"].sum()),
            "total_readout_ties": int(aggregate["total_readout_ties"].sum()),
        },
    }


def style_axis(axis: plt.Axes) -> None:
    axis.grid(True, which="major", color="#d7e0e8", linewidth=0.65)
    axis.set_axisbelow(True)
    axis.spines["top"].set_visible(False)
    axis.spines["right"].set_visible(False)


def save_figure(figure: plt.Figure, stem: Path) -> list[Path]:
    outputs = [stem.with_suffix(".pdf"), stem.with_suffix(".png")]
    figure.savefig(outputs[0], bbox_inches="tight")
    figure.savefig(outputs[1], dpi=220, bbox_inches="tight")
    plt.close(figure)
    return outputs


def plot_family_ber_overlay(overlay: pd.DataFrame, stem: Path) -> list[Path]:
    figure, axes = plt.subplots(2, 2, figsize=(10.6, 7.1), sharex=True, sharey=True)
    family_style = {
        OLD_FAMILY: {"color": "#64748b", "linestyle": "--", "marker": "o",
                     "label": "retained squared-distance family (G=0)"},
        NEW_FAMILY: {"color": "#0f766e", "linestyle": "-", "marker": "^",
                     "label": "new smooth-product family (G=1)"},
    }
    for b in (0, 1):
        for p in (0, 1):
            axis = axes[b, p]
            panel = overlay[(overlay["B"].astype(int) == b) &
                            (overlay["P"].astype(int) == p)]
            for family, style in family_style.items():
                rows = panel[panel["objective_family"] == family].sort_values("snr_db")
                axis.plot(rows["snr_db"], rows["information_ber_plot"],
                          linewidth=2.0, markersize=5, **style)
            axis.set_yscale("log")
            axis.set_title(f"B={b}, P={p}", fontsize=10, fontweight="bold")
            axis.set_xticks(SNRS)
            style_axis(axis)
    for axis in axes[:, 0]:
        axis.set_ylabel("Information-bit BER")
    for axis in axes[-1, :]:
        axis.set_xlabel(r"$E_s/N_0$ (dB)")
    handles, labels = axes[0, 0].get_legend_handles_labels()
    figure.legend(handles, labels, frameon=False, loc="upper center", ncol=2,
                  bbox_to_anchor=(0.5, 0.94), fontsize=9)
    figure.suptitle("Descriptive BER overlay of two different objective families",
                    fontsize=13, fontweight="bold", y=0.995)
    figure.text(0.5, 0.012, OVERLAY_WARNING, ha="center", fontsize=8,
                color="#9b1c31")
    figure.tight_layout(rect=(0, 0.045, 1, 0.90))
    return save_figure(figure, stem)


def plot_family_recovery_overlay(overlay: pd.DataFrame,
                                 stem: Path) -> list[Path]:
    figure, axes = plt.subplots(2, 2, figsize=(10.6, 7.1), sharex=True, sharey=True)
    family_style = {
        OLD_FAMILY: {"color": "#64748b", "linestyle": "--", "marker": "o",
                     "label": "retained squared-distance family (G=0)"},
        NEW_FAMILY: {"color": "#0f766e", "linestyle": "-", "marker": "^",
                     "label": "new smooth-product family (G=1)"},
    }
    for b in (0, 1):
        for p in (0, 1):
            axis = axes[b, p]
            panel = overlay[(overlay["B"].astype(int) == b) &
                            (overlay["P"].astype(int) == p)]
            for family, style in family_style.items():
                rows = panel[panel["objective_family"] == family].sort_values("snr_db")
                axis.plot(rows["snr_db"], rows["exact_recoveries"],
                          linewidth=2.0, markersize=5, **style)
            axis.axhline(S95_RECOVERIES, color="#9b1c31", linestyle=":",
                         linewidth=1.0)
            axis.set_title(f"B={b}, P={p}", fontsize=10, fontweight="bold")
            axis.set_xticks(SNRS)
            axis.set_ylim(-4, 204)
            style_axis(axis)
    for axis in axes[:, 0]:
        axis.set_ylabel("Exact recoveries / 200")
    for axis in axes[-1, :]:
        axis.set_xlabel(r"$E_s/N_0$ (dB)")
    handles, labels = axes[0, 0].get_legend_handles_labels()
    figure.legend(handles, labels, frameon=False, loc="upper center", ncol=2,
                  bbox_to_anchor=(0.5, 0.94), fontsize=9)
    figure.suptitle("Descriptive recovery overlay of two different objective families",
                    fontsize=13, fontweight="bold", y=0.995)
    figure.text(0.5, 0.012, OVERLAY_WARNING, ha="center", fontsize=8,
                color="#9b1c31")
    figure.tight_layout(rect=(0, 0.045, 1, 0.90))
    return save_figure(figure, stem)


def plot_new_recovery_waterfall(aggregate: pd.DataFrame,
                                stem: Path) -> list[Path]:
    colors = {"1000": "#475569", "1010": "#2563eb",
              "1100": "#b45309", "1110": "#0f766e"}
    figure, axis = plt.subplots(figsize=(8.4, 5.1))
    for arm in ARMS:
        rows = aggregate[aggregate["arm"] == arm].sort_values("snr_db")
        b, p = ARM_FACTORS[arm][1:3]
        axis.plot(rows["snr_db"], rows["exact_recoveries"], marker="o",
                  linewidth=2.0, color=colors[arm], label=f"{arm}: B={b}, P={p}")
    axis.axhline(S95_RECOVERIES, color="#9b1c31", linestyle="--", linewidth=1.2,
                 label="190/200 S95 criterion")
    axis.set_xlim(min(SNRS) - 0.03, max(SNRS) + 0.03)
    axis.set_ylim(-4, 204)
    axis.set_xticks(SNRS)
    axis.set_xlabel(r"$E_s/N_0$ (dB)")
    axis.set_ylabel("Exact transmitted-word recoveries / 200")
    axis.set_title("New G=1,E=0 smooth-product executions", fontweight="bold")
    axis.legend(frameon=False, fontsize=8, ncol=2)
    style_axis(axis)
    figure.tight_layout()
    return save_figure(figure, stem)


def plot_contrasts(contrasts: pd.DataFrame, stem: Path) -> list[Path]:
    rows = contrasts.set_index("contrast").loc[["B", "P", "B:P"]]
    y = np.arange(len(rows))
    points = rows["estimate_percentage_points"].to_numpy(dtype=float)
    low = rows["pointwise_ci_low_percentage_points"].to_numpy(dtype=float)
    high = rows["pointwise_ci_high_percentage_points"].to_numpy(dtype=float)
    sim_low = rows["simultaneous_ci_low_percentage_points"].to_numpy(dtype=float)
    sim_high = rows["simultaneous_ci_high_percentage_points"].to_numpy(dtype=float)
    figure, axis = plt.subplots(figsize=(8.1, 4.5))
    axis.hlines(y, sim_low, sim_high, color="#94a3b8", linewidth=6,
                label="joint simultaneous 95% interval")
    axis.errorbar(points, y, xerr=np.vstack((points - low, high - points)),
                  fmt="o", color="#0f766e", ecolor="#0f766e", capsize=3,
                  linewidth=1.5, label="paired pointwise 95% interval")
    axis.axvline(0, color="#1e293b", linewidth=1)
    axis.set_yticks(y, ["B", "P", "B:P"])
    axis.invert_yaxis()
    axis.set_xlabel("Effect on exact-word recovery (percentage points)")
    axis.set_title("New-family paired recovery contrasts at 1.5 dB",
                   fontweight="bold")
    axis.legend(frameon=False, fontsize=8)
    axis.text(0.01, 0.02,
              "B:P is one-half of the paired difference-in-differences.",
              transform=axis.transAxes, fontsize=8, color="#475569")
    style_axis(axis)
    figure.tight_layout()
    return save_figure(figure, stem)


def frame_records(table: pd.DataFrame) -> list[dict[str, object]]:
    clean = table.where(pd.notna(table), None)
    return clean.to_dict(orient="records")


def write_csv(table: pd.DataFrame, path: Path) -> None:
    table.to_csv(path, index=False, float_format="%.17g", lineterminator="\n")


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_root", type=Path,
                        help="run root containing scored_frames.csv, or the CSV itself")
    parser.add_argument("--old-aggregate", type=Path,
                        default=DEFAULT_OLD_AGGREGATE,
                        help="retained strict aggregate (SHA must match the card)")
    parser.add_argument("--card", type=Path, default=DEFAULT_CARD,
                        help="prospective card containing the retained SHA")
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

    new_rows = load_new_scored(scored_path)
    old_aggregate, old_sha = load_old_aggregate(
        arguments.old_aggregate.expanduser().resolve(),
        arguments.card.expanduser().resolve(),
    )
    aggregate = aggregate_new(new_rows)
    s95 = s95_table(aggregate)
    runtime = runtime_resource_table(new_rows)
    contrasts = recovery_contrasts(new_rows)
    overlay = overlay_table(old_aggregate, aggregate)
    predictions = prediction_summary(aggregate)

    tables = {
        "aggregate.csv": aggregate,
        "s95.csv": s95,
        "runtime_resources.csv": runtime,
        "recovery_contrasts_1p5db.csv": contrasts,
        "objective_family_overlay.csv": overlay,
    }
    artifacts: list[Path] = []
    for name, table in tables.items():
        path = analysis_root / name
        write_csv(table, path)
        artifacts.append(path)

    artifacts.extend(plot_family_ber_overlay(
        overlay, figure_root / "objective_family_ber_overlay"))
    artifacts.extend(plot_family_recovery_overlay(
        overlay, figure_root / "objective_family_recovery_overlay"))
    artifacts.extend(plot_new_recovery_waterfall(
        aggregate, figure_root / "new_slice_recovery_waterfall"))
    artifacts.extend(plot_contrasts(
        contrasts, figure_root / "new_slice_1p5db_recovery_contrasts"))

    primary = aggregate[np.isclose(aggregate["snr_db"], PRIMARY_SNR)]
    summary = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "analysis_status": "measured_complete_new_G1E0_slice",
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "new_scored_input": {
            "path": str(scored_path),
            "sha256": sha256_file(scored_path),
            "rows": len(new_rows),
        },
        "retained_old_aggregate": {
            "path": str(arguments.old_aggregate.expanduser().resolve()),
            "sha256_from_card": expected_old_aggregate_sha(
                arguments.card.expanduser().resolve()),
            "verified_sha256": old_sha,
        },
        "population": {
            "arms": list(ARMS),
            "snr_db": list(SNRS),
            "frames": "1:200",
            "updates": UPDATES,
            "new_cases": len(new_rows),
        },
        "primary_1p5db": frame_records(primary),
        "s95": frame_records(s95),
        "paired_recovery_contrasts_1p5db": frame_records(contrasts),
        "frozen_prediction_outcomes": predictions,
        "interpretation_boundary": OVERLAY_WARNING,
        "bootstrap": {
            "replicates": BOOTSTRAP_REPLICATES,
            "seed": BOOTSTRAP_SEED,
            "unit": "joint paired resampling of frame indices",
            "pointwise_interval": "2.5 and 97.5 percentiles",
            "simultaneous_interval": "95th percentile max absolute deviation",
        },
    }
    summary_path = analysis_root / "summary.json"
    summary_path.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n",
                            encoding="utf-8")
    artifacts.append(summary_path)

    manifest = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "analysis_source": str(SCRIPT_PATH),
        "analysis_source_sha256": sha256_file(SCRIPT_PATH),
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "validation": {
            "complete_four_arm_pairs": True,
            "common_physical_input_hashes_within_pairs": True,
            "all_scientific_replays_equal": True,
            "exactly_100_updates": True,
            "retained_old_aggregate_hash_matches_card": True,
            "old_new_overlay_is_descriptive_not_G_effect": True,
        },
        "artifact_sha256": {
            str(path.relative_to(run_root) if path.is_relative_to(run_root) else path):
            sha256_file(path)
            for path in artifacts
        },
    }
    manifest_path = analysis_root / "analysis_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n",
                             encoding="utf-8")

    print(f"analysis complete: {analysis_root}")
    print(f"old strict aggregate verified: {old_sha}")
    print(OVERLAY_WARNING)
    print(f"manifest sha256: {sha256_file(manifest_path)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, pd.errors.ParserError) as error:
        print(f"analysis failed: {error}", file=sys.stderr)
        raise SystemExit(1) from error
