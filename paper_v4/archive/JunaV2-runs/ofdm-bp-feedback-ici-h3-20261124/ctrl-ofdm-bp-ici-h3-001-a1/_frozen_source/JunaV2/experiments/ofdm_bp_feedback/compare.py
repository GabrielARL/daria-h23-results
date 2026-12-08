#!/usr/bin/env python3
"""Build descriptive paired comparisons from one completed experiment package."""

import csv
import json
import math
import sys
from collections import defaultdict
from pathlib import Path


RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback")


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, value):
    path = Path(path)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(path)


def read_csv(path):
    with Path(path).open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def as_bool(value):
    value = str(value).strip().lower()
    if value not in ("true", "false"):
        raise ValueError(f"expected Boolean CSV value, got {value!r}")
    return value == "true"


def finite_float(value, name):
    result = float(value)
    if not math.isfinite(result):
        raise ValueError(f"{name} must be finite")
    return result


def receiver_summary(rows, receiver):
    selected = [row for row in rows if row["receiver"] == receiver]
    if not selected:
        raise ValueError(f"aggregate.csv has no {receiver} rows")
    per_snr = []
    for row in sorted(selected, key=lambda item: float(item["snr_db"])):
        per_snr.append({
            "snr_db": finite_float(row["snr_db"], "snr_db"),
            "frames": int(row["frames"]),
            "decoded_bits": int(row["decoded_bits"]),
            "bit_errors": int(row["bit_errors"]),
            "payload_ber": finite_float(row["decoded_ber"], "decoded_ber"),
            "exact_frames": int(row["exact_frames"]),
            "payload_success_ratio": finite_float(row["psr"], "psr"),
            "decode_seconds_mean": finite_float(row["decode_seconds_mean"], "decode_seconds_mean"),
        })
    return {
        "total_frames": sum(row["frames"] for row in per_snr),
        "total_decoded_bits": sum(row["decoded_bits"] for row in per_snr),
        "total_bit_errors": sum(row["bit_errors"] for row in per_snr),
        "total_exact_frames": sum(row["exact_frames"] for row in per_snr),
        "per_snr": per_snr,
    }


def paired_delta(rows, candidate_error, candidate_exact, baseline_error, baseline_exact):
    candidate_errors = sum(int(row[candidate_error]) for row in rows)
    baseline_errors = sum(int(row[baseline_error]) for row in rows)
    candidate_exact_count = sum(as_bool(row[candidate_exact]) for row in rows)
    baseline_exact_count = sum(as_bool(row[baseline_exact]) for row in rows)
    wins = sum(int(row[candidate_error]) < int(row[baseline_error]) for row in rows)
    ties = sum(int(row[candidate_error]) == int(row[baseline_error]) for row in rows)
    losses = len(rows) - wins - ties
    exact_gained = sum(as_bool(row[candidate_exact]) and not as_bool(row[baseline_exact]) for row in rows)
    exact_lost = sum(as_bool(row[baseline_exact]) and not as_bool(row[candidate_exact]) for row in rows)
    return {
        "frames": len(rows),
        "candidate_bit_errors": candidate_errors,
        "baseline_bit_errors": baseline_errors,
        "bit_error_delta_candidate_minus_baseline": candidate_errors - baseline_errors,
        "relative_bit_error_reduction": (
            (baseline_errors - candidate_errors) / baseline_errors if baseline_errors else None
        ),
        "frame_error_count_wins": wins,
        "frame_error_count_ties": ties,
        "frame_error_count_losses": losses,
        "candidate_exact_frames": candidate_exact_count,
        "baseline_exact_frames": baseline_exact_count,
        "exact_frame_delta_candidate_minus_baseline": candidate_exact_count - baseline_exact_count,
        "exact_frames_gained": exact_gained,
        "exact_frames_lost": exact_lost,
    }


def grouped_paired(rows):
    groups = defaultdict(list)
    for row in rows:
        groups[float(row["snr_db"])].append(row)
    result = []
    for snr, group in sorted(groups.items()):
        result.append({
            "snr_db": snr,
            "feedback_vs_standard_bp8": paired_delta(
                group, "ofdm_bp_feedback_bit_errors", "ofdm_bp_feedback_exact",
                "standard_bit_errors", "standard_exact"),
            "feedback_vs_standard_bp32": paired_delta(
                group, "ofdm_bp_feedback_bit_errors", "ofdm_bp_feedback_exact",
                "standard_bp32_bit_errors", "standard_bp32_exact"),
            "terminal_raw_vs_standard_bp8": paired_delta(
                group, "feedback_raw_bit_errors", "feedback_raw_exact",
                "standard_bit_errors", "standard_exact"),
        })
    return result


def acceptance_summary(rows, prefix):
    syndromes = [int(row[f"{prefix}_decoder_syndrome"]) for row in rows]
    return {
        "frames": len(rows),
        "syndrome_sum": sum(syndromes),
        "syndrome_zero_frames": sum(value == 0 for value in syndromes),
        "nonzero_syndrome_frames": sum(value != 0 for value in syndromes),
        "decoder_valid_frames": sum(as_bool(row[f"{prefix}_decoder_valid"]) for row in rows),
        "fixed_known_coordinate_valid_frames": sum(
            as_bool(row[f"{prefix}_fixed_known_coordinate_valid"]) for row in rows
        ),
        "crc_valid_frames": sum(as_bool(row[f"{prefix}_crc_valid"]) for row in rows),
        "strict_frames": sum(as_bool(row[f"{prefix}_strict"]) for row in rows),
    }


def build_benefit_gate(rows):
    counts = {
        "guarded_bit_errors": sum(int(row["ofdm_bp_feedback_bit_errors"]) for row in rows),
        "standard_bp8_bit_errors": sum(int(row["standard_bit_errors"]) for row in rows),
        "standard_bp32_bit_errors": sum(int(row["standard_bp32_bit_errors"]) for row in rows),
        "guarded_exact_frames": sum(as_bool(row["ofdm_bp_feedback_exact"]) for row in rows),
        "standard_bp8_exact_frames": sum(as_bool(row["standard_exact"]) for row in rows),
        "standard_bp32_exact_frames": sum(as_bool(row["standard_bp32_exact"]) for row in rows),
        "later_strict_acceptance_frames": sum(
            int(row["feedback_guarded_round"]) > 0
            and as_bool(row["feedback_guarded_strict"])
            for row in rows
        ),
    }
    criteria = {
        "guarded_errors_below_standard_bp8": (
            counts["guarded_bit_errors"] < counts["standard_bp8_bit_errors"]
        ),
        "guarded_errors_below_standard_bp32": (
            counts["guarded_bit_errors"] < counts["standard_bp32_bit_errors"]
        ),
        "guarded_exact_at_least_standard_bp8": (
            counts["guarded_exact_frames"] >= counts["standard_bp8_exact_frames"]
        ),
        "guarded_exact_at_least_standard_bp32": (
            counts["guarded_exact_frames"] >= counts["standard_bp32_exact_frames"]
        ),
        "has_later_strict_acceptance": counts["later_strict_acceptance_frames"] >= 1,
    }
    return {
        "pass": all(criteria.values()),
        "criteria": criteria,
        "counts": counts,
        "failure_is_valid_terminal_result": True,
    }


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 1:
        raise SystemExit("usage: compare.py OUTPUT_DIR")
    output = Path(argv[0]).expanduser().resolve()
    manifest = read_json(output / "manifest.json")
    completion = read_json(output / "completion.json")
    input_gate = read_json(output / "input_gate.json")
    standard_gate = read_json(output / "standard_reference_gate.json")
    if completion.get("status") != "complete":
        raise ValueError("completion.json is not complete")
    aggregates = read_csv(output / "aggregate.csv")
    paired = read_csv(output / "paired.csv")
    if not paired:
        raise ValueError("paired.csv is empty")
    if not all(as_bool(row["all_sample_hashes_match"]) for row in paired):
        raise ValueError("paired.csv contains a sample-hash mismatch")

    arms = {receiver: receiver_summary(aggregates, receiver) for receiver in RECEIVERS}
    comparisons = grouped_paired(paired)
    decoder_budget = {
        "standard_bp8": {
            "calls": sum(int(row["standard_decoder_calls"]) for row in paired),
            "iterations": sum(int(row["standard_decoder_iterations"]) for row in paired),
        },
        "standard_bp32": {
            "calls": sum(int(row["standard_bp32_decoder_calls"]) for row in paired),
            "iterations": sum(int(row["standard_bp32_decoder_iterations"]) for row in paired),
        },
        "ofdm_bp_feedback": {
            "calls": sum(int(row["feedback_decoder_calls"]) for row in paired),
            "iterations": sum(int(row["feedback_decoder_iterations"]) for row in paired),
        },
    }
    acceptance = {
        "standard_bp8": acceptance_summary(paired, "standard"),
        "standard_bp32": acceptance_summary(paired, "standard_bp32"),
        "ofdm_bp_feedback_guarded": acceptance_summary(paired, "feedback_guarded"),
        "ofdm_bp_feedback_terminal_raw": acceptance_summary(paired, "feedback_raw"),
        "ofdm_bp_feedback_round0": acceptance_summary(paired, "feedback_round0"),
    }
    active_updates = sum(int(row["feedback_active_updates"]) for row in paired)
    result = {
        "schema_version": 1,
        "attempt_id": manifest["attempt_id"],
        "scope": manifest["scope"],
        "matrix": manifest["matrix"],
        "description": (
            "Descriptive paired payload-error and exact-frame counts. "
            "No independence or statistical-significance claim is made."
        ),
        "matched_frames": len(paired),
        "matched_hash_columns": manifest["pairing"]["hash_columns"],
        "historical_reference_diagnostics": {
            "input_hash_status": input_gate["historical_status"],
            "input_hash_mismatches": int(input_gate["historical_mismatch_count"]),
            "reference_power_max_ulp": int(input_gate["reference_power_max_ulp_observed"]),
            "reference_power_ulp_failures": int(input_gate["reference_power_mismatch_count"]),
            "standard_result_status": standard_gate["status"],
            "standard_result_mismatches": int(standard_gate["mismatch_count"]),
            "role": "diagnostic only; all primary deltas compare fresh within-run arms",
        },
        "arms": arms,
        "decoder_budget_used": decoder_budget,
        "acceptance_diagnostics": acceptance,
        "mechanism_execution": {
            "feedback_updates": sum(int(row["feedback_updates_executed"]) for row in paired),
            "updates_with_positive_channel_and_llr_change": active_updates,
            "executed": active_updates >= 1,
        },
        "benefit_gate": build_benefit_gate(paired),
        "per_snr_comparisons": comparisons,
    }
    write_json(output / "comparison.json", result)
    print(json.dumps({
        "status": "complete",
        "output": str(output / "comparison.json"),
        "paired_frames": len(paired),
    }, sort_keys=True))


if __name__ == "__main__":
    main()
