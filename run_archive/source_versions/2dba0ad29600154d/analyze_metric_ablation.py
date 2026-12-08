#!/usr/bin/env python3
"""Validate and reduce the Stage-A smooth-metric consistency screen.

This program never invokes a decoder. It opens scored outcomes only after a
hash-bound candidate commit exists, validates the retained EE comparator,
applies the prospective continuation rule, and writes the deterministic
winner record required before any separate Stage-B activation.
"""

from __future__ import annotations

import csv
import hashlib
import json
import math
import statistics
import sys
from datetime import datetime, timezone
from pathlib import Path

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 compatibility
    import tomli as tomllib


EXPERIMENT_ID = "RQ3-GBPE-SMOOTH-METRIC-ABLATION-001"
ARMS = ("NE", "EN", "NN")
SNR_DB = 1.5
FRAMES = tuple(range(1, 25))
CODED_BITS = 10_200
INFORMATION_BITS = 5_100
SUPPORT_TOLERANCE = 1.0e-10
GRAPH_SHA256 = "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
RETAINED_ROOT = Path(
    "/home/gabiel/Documents/GitHub/bp-gd-runs/"
    "rq3-gbpe-g1-smooth-exact-support-awgn-001-20261111"
)
RETAINED_SCORED = RETAINED_ROOT / "scored_frames.csv"
RETAINED_EE = RETAINED_ROOT / "candidate" / "arm_1111.csv"
RETAINED_SCORED_SHA256 = (
    "8a488ce33239781edf8cd9ca156fcf7d0e10c8891657604bef57fb975743b0a1"
)
RETAINED_EE_SHA256 = (
    "21abd4b796c28c98f69f3aa843cb5c183aed894a7006318eb5c8459bf99c63fe"
)
RETAINED_RESIDUAL_INF = 0.6667997012758258
RETAINED_RESIDUAL_RMS = 0.03281990546195105
RESIDUAL_INF_GATE = RETAINED_RESIDUAL_INF / 10.0
RESIDUAL_RMS_GATE = RETAINED_RESIDUAL_RMS / 10.0
SCRIPT_PATH = Path(__file__).resolve()

REQUIRED_COLUMNS = {
    "attempt_id", "stage", "arm", "shared_metric", "local_metric",
    "G", "B", "P", "E", "snr_db", "frame", "graph_sha256",
    "noise_sha256", "received_sha256", "llr_sha256", "soft_sha256",
    "u_sha256", "local_state_sha256", "multipliers_sha256",
    "hard_sha256", "scientific_state_sha256", "trajectory_sha256",
    "execution_sha256", "diagnostic_sha256", "update_count",
    "stop_reason", "syndrome_weight", "parity_valid", "tie_count",
    "fractionality", "consensus_residual_inf", "consensus_residual_rms",
    "exact_support_max_violation", "minimum_shared_s",
    "minimum_covariance_trace", "covariance_attenuation_norm_ratio",
    "replay_equal", "coded_bit_errors", "information_bit_errors",
    "exact_word", "wrong_valid_word", "outcome_class",
}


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
    require(path.is_file(), f"missing receipt: {path}")
    with path.open("rb") as handle:
        return tomllib.load(handle)


def read_rows(path: Path) -> list[dict[str, str]]:
    require(path.is_file(), f"missing CSV: {path}")
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle)
        require(reader.fieldnames is not None, f"missing CSV header: {path}")
        require(len(reader.fieldnames) == len(set(reader.fieldnames)),
                f"duplicate CSV column: {path}")
        return list(reader)


def parse_bool(value: object, label: str) -> bool:
    text = str(value).strip().lower()
    require(text in {"true", "false"}, f"{label} is not a strict boolean")
    return text == "true"


def finite_float(value: object, label: str) -> float:
    converted = float(value)
    require(math.isfinite(converted), f"{label} is nonfinite")
    return converted


def close(actual: float, expected: float, label: str) -> None:
    tolerance = max(1.0e-15, 1.0e-12 * abs(expected))
    require(abs(actual - expected) <= tolerance,
            f"retained {label} differs: {actual} != {expected}")


def validate_receipt_chain(run_root: Path, scored_path: Path) -> dict[str, object]:
    frozen_path = run_root / "frozen_manifest.toml"
    commit_path = run_root / "stage_a_candidate_commit.toml"
    scorer_path = run_root / "stage_a_scorer_receipt.toml"
    wall_path = run_root / "stage_a_wall_complete.toml"
    failure_path = run_root / "stage_a_wall_failure.toml"
    frozen = load_toml(frozen_path)
    commit = load_toml(commit_path)
    scorer = load_toml(scorer_path)
    require(not failure_path.exists(), "Stage A has a failure receipt")
    wall = load_toml(wall_path)

    for value, label in ((frozen, "freeze"), (commit, "commit"),
                         (scorer, "scorer"), (wall, "wall")):
        require(value.get("experiment_id") == EXPERIMENT_ID,
                f"{label} experiment ID differs")
        require(value.get("stage") == "A", f"{label} stage differs")
    require(frozen.get("graph_sha256") == GRAPH_SHA256,
            "frozen graph hash differs")
    require(frozen.get("retained_scored_sha256") == RETAINED_SCORED_SHA256,
            "freeze has a different retained scored comparator")
    require(frozen.get("retained_ee_candidate_sha256") == RETAINED_EE_SHA256,
            "freeze has a different retained EE comparator")
    require(tuple(commit.get("arms", ())) == ARMS,
            "candidate commit arms differ")
    require(commit.get("truth_opened") is False,
            "candidate commit says truth opened")
    require(commit.get("scientific_state_only_replay_equality") is True,
            "candidate commit lacks scientific replay equality")
    require(
        commit.get(
            "timing_allocation_gc_and_peak_rss_excluded_from_replay_equality"
        ) is True,
        "candidate commit mixes telemetry into scientific equality",
    )
    require(commit.get("frozen_manifest_sha256") == sha256_file(frozen_path),
            "candidate commit has a different freeze")
    artifacts = commit.get("artifact_sha256")
    require(isinstance(artifacts, dict) and artifacts,
            "candidate commit lacks artifact hashes")
    for relative, expected in artifacts.items():
        require(sha256_file(run_root / str(relative)) == str(expected),
                f"committed artifact changed: {relative}")
    for arm in ARMS:
        arm_receipt_path = run_root / "candidate" / f"arm_{arm}.receipt.toml"
        arm_receipt = load_toml(arm_receipt_path)
        require(arm_receipt.get("experiment_id") == EXPERIMENT_ID,
                f"{arm} receipt experiment differs")
        require(arm_receipt.get("stage") == "A",
                f"{arm} receipt stage differs")
        require(arm_receipt.get("arm") == arm,
                f"{arm} receipt arm differs")
        require(int(arm_receipt.get("rows", -1)) == len(FRAMES),
                f"{arm} receipt row count differs")
        require(arm_receipt.get("truth_opened") is False,
                f"{arm} receipt says truth opened")
        require(arm_receipt.get("all_scientific_replays_equal") is True,
                f"{arm} receipt lacks scientific replay equality")
        require(arm_receipt.get("telemetry_excluded_from_replay_equality")
                is True,
                f"{arm} receipt mixes telemetry into replay equality")
        require(
            arm_receipt.get("frozen_manifest_sha256") == sha256_file(frozen_path),
            f"{arm} receipt has a different freeze",
        )
        require(
            arm_receipt.get("candidate_csv_sha256") ==
            sha256_file(run_root / "candidate" / f"arm_{arm}.csv"),
            f"{arm} candidate CSV differs from receipt",
        )
        require(
            arm_receipt.get("candidate_bits_sha256") ==
            sha256_file(run_root / "candidate" / f"arm_{arm}.bits"),
            f"{arm} candidate bits differ from receipt",
        )

    require(int(scorer.get("scored_rows", -1)) == len(ARMS) * len(FRAMES),
            "scored row count differs")
    require(scorer.get("truth_opened_after_candidate_commit") is True,
            "scorer did not preserve commit-before-score order")
    require(scorer.get("candidate_commit_sha256") == sha256_file(commit_path),
            "scorer has a different candidate commit")
    require(scorer.get("scored_frames_sha256") == sha256_file(scored_path),
            "scored table differs from scorer receipt")
    require(wall.get("within_wall") is True, "Stage A exceeded its wall")
    require(wall.get("truth_opened") is False,
            "wall receipt says truth opened during inference")
    require(wall.get("candidate_commit_sha256") == sha256_file(commit_path),
            "wall receipt has a different candidate commit")
    return {
        "frozen_manifest_sha256": sha256_file(frozen_path),
        "candidate_commit_sha256": sha256_file(commit_path),
        "scorer_receipt_sha256": sha256_file(scorer_path),
        "scored_frames_sha256": sha256_file(scored_path),
        "wall_complete_sha256": sha256_file(wall_path),
    }


def retained_comparator() -> dict[str, object]:
    require(sha256_file(RETAINED_SCORED) == RETAINED_SCORED_SHA256,
            "retained scored comparator hash differs")
    require(sha256_file(RETAINED_EE) == RETAINED_EE_SHA256,
            "retained EE candidate hash differs")
    rows = [row for row in read_rows(RETAINED_SCORED)
            if row["arm"] == "1111"
            and float(row["snr_db"]) == SNR_DB
            and int(row["frame"]) in FRAMES]
    require(len(rows) == len(FRAMES), "retained EE subset differs")
    residual_inf = statistics.median(
        finite_float(row["consensus_residual_inf"], "EE residual inf")
        for row in rows
    )
    residual_rms = statistics.median(
        finite_float(row["consensus_residual_rms"], "EE residual RMS")
        for row in rows
    )
    close(residual_inf, RETAINED_RESIDUAL_INF, "residual infinity median")
    close(residual_rms, RETAINED_RESIDUAL_RMS, "residual RMS median")
    comparator = {
        "arm": "EE",
        "source_experiment": "RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001",
        "frames": len(rows),
        "snr_db": SNR_DB,
        "median_consensus_residual_inf": residual_inf,
        "median_consensus_residual_rms": residual_rms,
        "median_syndrome_weight": statistics.median(
            int(row["syndrome_weight"]) for row in rows
        ),
        "median_fractionality": statistics.median(
            finite_float(row["fractionality"], "EE fractionality")
            for row in rows
        ),
        "median_minimum_covariance_trace": statistics.median(
            finite_float(row["minimum_covariance_trace"], "EE covariance")
            for row in rows
        ),
        "median_maximum_even_weight": statistics.median(
            finite_float(row["maximum_even_weight"], "EE max weight")
            for row in rows
        ),
        "median_information_bit_errors": statistics.median(
            int(row["information_bit_errors"]) for row in rows
        ),
        "information_bit_errors": sum(
            int(row["information_bit_errors"]) for row in rows
        ),
        "information_ber": sum(
            int(row["information_bit_errors"]) for row in rows
        ) / (len(rows) * INFORMATION_BITS),
        "parity_valid": sum(parse_bool(row["parity_valid"], "EE parity")
                            for row in rows),
        "exact_recoveries": sum(parse_bool(row["exact_word"], "EE exact")
                                for row in rows),
        "wrong_valid_words": sum(
            parse_bool(row["wrong_valid_word"], "EE wrong valid")
            for row in rows
        ),
        "total_ties": sum(int(row["tie_count"]) for row in rows),
        "scored_frames_sha256": RETAINED_SCORED_SHA256,
        "candidate_csv_sha256": RETAINED_EE_SHA256,
    }
    require(comparator["median_syndrome_weight"] == 641,
            "retained median syndrome differs")
    require(comparator["median_information_bit_errors"] == 289,
            "retained median information errors differ")
    require(comparator["parity_valid"] == 0
            and comparator["exact_recoveries"] == 0
            and comparator["wrong_valid_words"] == 0
            and comparator["total_ties"] == 0,
            "retained EE outcome counts differ")
    return comparator


def validate_and_summarize(rows: list[dict[str, str]]) -> list[dict[str, object]]:
    require(len(rows) == len(ARMS) * len(FRAMES),
            "Stage-A scored table row count differs")
    require(REQUIRED_COLUMNS.issubset(rows[0]),
            f"missing scored columns: {sorted(REQUIRED_COLUMNS - set(rows[0]))}")
    paired_inputs: dict[int, tuple[str, str, str]] = {}
    summaries: list[dict[str, object]] = []
    for arm in ARMS:
        selected = [row for row in rows if row["arm"] == arm]
        require(len(selected) == len(FRAMES), f"{arm} row count differs")
        observed: set[int] = set()
        for row in selected:
            require(row["attempt_id"] == EXPERIMENT_ID,
                    f"{arm} attempt ID differs")
            require(row["stage"] == "A", f"{arm} stage differs")
            require(float(row["snr_db"]) == SNR_DB, f"{arm} SNR differs")
            require((row["G"], row["B"], row["P"], row["E"])
                    == ("1", "1", "1", "1"),
                    f"{arm} GBPE properties differ")
            require(row["shared_metric"] == arm[0]
                    and row["local_metric"] == arm[1],
                    f"{arm} metric labels differ")
            frame = int(row["frame"])
            require(frame in FRAMES and frame not in observed,
                    f"{arm} frame set differs")
            observed.add(frame)
            require(parse_bool(row["replay_equal"], f"{arm} replay"),
                    f"{arm} replay mismatch")
            require(row["stop_reason"] == "fixed_depth",
                    f"{arm} stop reason differs")
            require(int(row["update_count"]) == 100,
                    f"{arm} update count differs")
            require(row["graph_sha256"] == GRAPH_SHA256,
                    f"{arm} graph hash differs")
            support = finite_float(row["exact_support_max_violation"],
                                   f"{arm} support")
            require(support <= SUPPORT_TOLERANCE,
                    f"{arm} exact support violation exceeds tolerance")
            for field in (
                "consensus_residual_inf", "consensus_residual_rms",
                "minimum_shared_s", "minimum_covariance_trace",
                "covariance_attenuation_norm_ratio", "fractionality",
            ):
                finite_float(row[field], f"{arm} {field}")
            hashes = (row["noise_sha256"], row["received_sha256"],
                      row["llr_sha256"])
            if frame in paired_inputs:
                require(paired_inputs[frame] == hashes,
                        f"paired input differs at frame {frame}")
            else:
                paired_inputs[frame] = hashes
        require(observed == set(FRAMES), f"{arm} frame set is incomplete")

        valid = sum(parse_bool(row["parity_valid"], f"{arm} validity")
                    for row in selected)
        exact = sum(parse_bool(row["exact_word"], f"{arm} exact")
                    for row in selected)
        wrong_valid = sum(
            parse_bool(row["wrong_valid_word"], f"{arm} wrong valid")
            for row in selected
        )
        ties = sum(int(row["tie_count"]) for row in selected)
        residual_inf = statistics.median(
            float(row["consensus_residual_inf"]) for row in selected
        )
        residual_rms = statistics.median(
            float(row["consensus_residual_rms"]) for row in selected
        )
        information_errors = sum(
            int(row["information_bit_errors"]) for row in selected
        )
        coded_errors = sum(int(row["coded_bit_errors"]) for row in selected)
        pass_by_validity = valid >= 1
        pass_by_residual = (
            residual_inf <= RESIDUAL_INF_GATE
            and residual_rms <= RESIDUAL_RMS_GATE
        )
        gate_pass = ties == 0 and (pass_by_validity or pass_by_residual)
        summaries.append({
            "arm": arm,
            "shared_metric": arm[0],
            "local_metric": arm[1],
            "frames": len(selected),
            "snr_db": SNR_DB,
            "parity_valid": valid,
            "exact_recoveries": exact,
            "wrong_valid_words": wrong_valid,
            "total_ties": ties,
            "information_bit_errors": information_errors,
            "information_ber": information_errors /
                (len(selected) * INFORMATION_BITS),
            "coded_bit_errors": coded_errors,
            "coded_ber": coded_errors / (len(selected) * CODED_BITS),
            "median_consensus_residual_inf": residual_inf,
            "median_consensus_residual_rms": residual_rms,
            "median_syndrome_weight": statistics.median(
                int(row["syndrome_weight"]) for row in selected
            ),
            "median_fractionality": statistics.median(
                float(row["fractionality"]) for row in selected
            ),
            "median_minimum_shared_s": statistics.median(
                float(row["minimum_shared_s"]) for row in selected
            ),
            "median_minimum_covariance_trace": statistics.median(
                float(row["minimum_covariance_trace"]) for row in selected
            ),
            "median_covariance_attenuation_norm_ratio": statistics.median(
                float(row["covariance_attenuation_norm_ratio"])
                for row in selected
            ),
            "maximum_exact_support_violation": max(
                float(row["exact_support_max_violation"]) for row in selected
            ),
            "pass_by_validity": pass_by_validity,
            "pass_by_tenfold_residual": pass_by_residual,
            "continuation_gate_pass": gate_pass,
        })
    require(set(paired_inputs) == set(FRAMES), "paired input set differs")
    return summaries


def select_winner(summaries: list[dict[str, object]]) -> str | None:
    passing = [row for row in summaries if row["continuation_gate_pass"]]
    if not passing:
        return None
    passing.sort(key=lambda row: (
        -int(row["parity_valid"]),
        -int(row["exact_recoveries"]),
        float(row["median_consensus_residual_inf"]),
        float(row["information_ber"]),
        str(row["arm"]),
    ))
    return str(passing[0]["arm"])


def write_json(path: Path, payload: object) -> None:
    require(not path.exists(), f"refusing to overwrite {path}")
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n",
                    encoding="utf-8")


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        raise SystemExit("usage: analyze_metric_ablation.py RUN_ROOT")
    run_root = Path(argv[1]).resolve()
    scored_path = run_root / "stage_a_scored_frames.csv"
    receipt_hashes = validate_receipt_chain(run_root, scored_path)
    comparator = retained_comparator()
    rows = read_rows(scored_path)
    summaries = validate_and_summarize(rows)
    winner = select_winner(summaries)
    analysis_root = run_root / "analysis"
    require(not analysis_root.exists(),
            f"refusing to overwrite existing analysis: {analysis_root}")
    analysis_root.mkdir()

    summary_payload = {
        "schema_version": 1,
        "experiment_id": EXPERIMENT_ID,
        "stage": "A",
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "scope": "exposed_1.5_dB_metric_screen_not_untouched_confirmation",
        "retained_control": comparator,
        "continuation_thresholds": {
            "minimum_parity_valid_estimates": 1,
            "median_consensus_residual_inf": RESIDUAL_INF_GATE,
            "median_consensus_residual_rms": RESIDUAL_RMS_GATE,
            "logic": "validity_or_both_residual_thresholds",
        },
        "arms": summaries,
        "receipt_sha256": receipt_hashes,
        "analyzer_sha256": sha256_file(SCRIPT_PATH),
    }
    summary_path = analysis_root / "stage_a_summary.json"
    write_json(summary_path, summary_payload)

    aggregate_path = analysis_root / "stage_a_aggregate.csv"
    require(not aggregate_path.exists(), f"refusing to overwrite {aggregate_path}")
    with aggregate_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(summaries[0]))
        writer.writeheader()
        writer.writerows(summaries)

    decision_payload = {
        "schema_version": 1,
        "experiment_id": EXPERIMENT_ID,
        "stage": "A",
        "decision": "continue_one_arm" if winner else "prune_all_three_arms",
        "selected_arm": winner,
        "stage_b_followup_activation_required": winner is not None,
        "stage_b_is_not_authorized_by_this_record": True,
        "stage_b_new_frames_if_activated": [25, 200],
        "untouched_ranges_authorized": False,
        "winner_order": [
            "more_parity_valid_estimates",
            "more_exact_recoveries_after_scoring",
            "lower_median_consensus_residual_inf",
            "lower_information_ber_after_scoring",
            "lexicographically_smaller_arm_label",
        ],
        "ordered_arm_values": sorted(
            ({
                "arm": row["arm"],
                "continuation_gate_pass": row["continuation_gate_pass"],
                "parity_valid": row["parity_valid"],
                "exact_recoveries": row["exact_recoveries"],
                "median_consensus_residual_inf":
                    row["median_consensus_residual_inf"],
                "information_ber": row["information_ber"],
            } for row in summaries),
            key=lambda row: str(row["arm"]),
        ),
        "stage_a_summary_sha256": sha256_file(summary_path),
        "stage_a_aggregate_sha256": sha256_file(aggregate_path),
        "candidate_commit_sha256": receipt_hashes["candidate_commit_sha256"],
        "scorer_receipt_sha256": receipt_hashes["scorer_receipt_sha256"],
        "scored_frames_sha256": receipt_hashes["scored_frames_sha256"],
        "analyzer_sha256": sha256_file(SCRIPT_PATH),
    }
    decision_path = analysis_root / "stage_a_decision.json"
    write_json(decision_path, decision_payload)
    print(f"stage_a_summary_sha256={sha256_file(summary_path)}")
    print(f"stage_a_decision_sha256={sha256_file(decision_path)}")
    print(f"decision={decision_payload['decision']} selected_arm={winner}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
