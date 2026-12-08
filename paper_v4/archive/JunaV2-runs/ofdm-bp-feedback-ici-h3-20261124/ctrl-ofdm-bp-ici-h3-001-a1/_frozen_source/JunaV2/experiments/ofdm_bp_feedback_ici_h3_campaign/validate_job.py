#!/usr/bin/env python3
"""Independently validate one fresh IRIS-BP hydrophone-3 curve package."""

from __future__ import annotations

import csv
import hashlib
import json
import math
import sys
from collections import defaultdict
from pathlib import Path


ATTEMPT_ID = "CTRL-OFDM-BP-ICI-H3-001-A1"
RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback_ici")
FULL_SNRS = tuple(range(0, 31, 2))
CONFIGURATION_SHA256 = {
    "p025": "6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da",
    "p05": "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba",
    "p15": "c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976",
}
EXPECTED_PAYLOAD_BITS = {"p025": 2284, "p05": 2024, "p15": 1004}
HASH_COLUMNS = (
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
IMPLEMENTATION_SHA256 = {
    "core_sha256": "99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b",
    "common_sha256": "e19c242157070d88e1b64e841ac718a57f2b2759c40a97271244919780d19ba3",
    "red1_frontend_sha256": "d0a6ab51affe5c35731eeffc2a32dab46436f36597d94c9c1ab0f60d6d15d522",
    "red234_frontend_sha256": "db295a170df6bd3f20e2d676d879030f2b3d2383514b03df018c62abe237471e",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def read_csv(path: Path):
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def as_bool(value: str) -> bool:
    text = value.strip().lower()
    if text not in ("true", "false"):
        raise ValueError(f"invalid Boolean {value!r}")
    return text == "true"


def optional_bool(value: str):
    return None if value == "" else as_bool(value)


def optional_int(value: str):
    return None if value == "" else int(value)


def add(errors: list[str], condition: bool, message: str) -> None:
    if not condition:
        errors.append(message)


def safe_evidence_path(root: Path, text: str) -> Path | None:
    relative = Path(text)
    if relative.is_absolute() or ".." in relative.parts:
        return None
    return root / relative


def planned_snrs(pilot_id: str, capture: int) -> list[int]:
    del pilot_id, capture
    return list(FULL_SNRS)


def validate(root: Path) -> tuple[list[str], dict]:
    errors: list[str] = []
    required = (
        "manifest.json",
        "input_gate.json",
        "round0_gate.json",
        "frames.csv",
        "paired.csv",
        "aggregate.csv",
        "completion.json",
        "config.toml",
    )
    for name in required:
        add(errors, (root / name).is_file(), f"missing {name}")
    if errors:
        return errors, {"frame_rows": 0, "paired_rows": 0, "aggregate_rows": 0}

    try:
        manifest = read_json(root / "manifest.json")
        input_gate = read_json(root / "input_gate.json")
        round0_gate = read_json(root / "round0_gate.json")
        completion = read_json(root / "completion.json")
        frames = read_csv(root / "frames.csv")
        pairs = read_csv(root / "paired.csv")
        aggregates = read_csv(root / "aggregate.csv")
    except (OSError, csv.Error, json.JSONDecodeError) as error:
        return [f"cannot read job evidence: {error}"], {
            "frame_rows": 0,
            "paired_rows": 0,
            "aggregate_rows": 0,
        }

    add(errors, manifest.get("attempt_id") == ATTEMPT_ID, "manifest attempt ID differs")
    add(errors, manifest.get("study") == "ofdm_bp_feedback_ici_h3_campaign_curve",
        "manifest study differs")
    add(errors, manifest.get("evidence_class") ==
        "descriptive_repeat_after_failed_benefit_anchor", "evidence class differs")
    add(errors, manifest.get("anchor_benefit_gate") == "failed",
        "failed anchor is not disclosed")
    add(errors, manifest.get("user_reopened") is True, "user-reopened status differs")
    add(errors, manifest.get("outcome_gate") is False, "job contains an outcome gate")
    add(errors, manifest.get("parameter_tuning") is False, "job permits tuning")

    matrix = manifest.get("matrix", {})
    pilot_id = matrix.get("pilot_id")
    capture = matrix.get("capture")
    hydrophone = matrix.get("hydrophone")
    snrs = matrix.get("snr_db", [])
    frames_expected = matrix.get("frame_indices", [])
    expected_job_id = f"n1024-{pilot_id}-red{capture}-h3"
    add(errors, manifest.get("job_id") == expected_job_id, "job ID differs")
    add(errors, pilot_id in CONFIGURATION_SHA256, "pilot ID is outside the plan")
    add(errors, isinstance(capture, int) and capture in range(1, 5), "capture differs")
    add(errors, hydrophone == 3, "hydrophone differs")
    add(errors, frames_expected == list(range(1, 48)), "frame selector differs")
    if pilot_id in CONFIGURATION_SHA256 and isinstance(capture, int):
        add(errors, snrs == planned_snrs(pilot_id, capture), "fresh SNR selector differs")
        add(errors, manifest.get("configuration_evidence", {}).get("sha256") ==
            CONFIGURATION_SHA256[pilot_id], "configuration hash differs")
        add(errors, sha256(root / "config.toml") == CONFIGURATION_SHA256[pilot_id],
            "archived configuration differs")
    add(errors, tuple(matrix.get("receivers", ())) == RECEIVERS, "receiver order differs")
    implementation = manifest.get("implementation", {})
    for key, expected in IMPLEMENTATION_SHA256.items():
        add(errors, implementation.get(key) == expected, f"{key} differs")
    source_lock = manifest.get("source_lock", {})
    add(errors, isinstance(source_lock.get("sha256"), str) and
        len(source_lock.get("sha256", "")) == 64, "source lock digest is missing")

    expected_contexts = 47 * len(snrs)
    expected_rows = 3 * expected_contexts
    expected_payload_bits = EXPECTED_PAYLOAD_BITS.get(pilot_id, -1)
    add(errors, matrix.get("contexts") == expected_contexts, "manifest context count differs")
    add(errors, matrix.get("frame_rows") == expected_rows, "manifest frame-row count differs")
    add(errors, len(frames) == expected_rows, "frames.csv row count differs")
    add(errors, len(pairs) == expected_contexts, "paired.csv row count differs")
    add(errors, len(aggregates) == 3 * len(snrs), "aggregate.csv row count differs")

    groups: dict[tuple[int, int], list[dict[str, str]]] = defaultdict(list)
    acquisition_failures: set[tuple[int, int]] = set()
    for row in frames:
        try:
            key = (int(row["frame"]), int(float(row["snr_db"])))
            groups[key].append(row)
            add(errors, row["pilot_id"] == pilot_id, f"pilot ID differs at {key}")
            add(errors, int(row["capture"]) == capture, f"capture differs at {key}")
            add(errors, int(row["hydrophone"]) == 3, f"hydrophone differs at {key}")
            add(errors, row["receiver"] in RECEIVERS, f"unknown receiver at {key}")
            add(errors, int(row["payload_bits"]) == expected_payload_bits,
                f"payload length differs at {key}")
            acquired = as_bool(row["acquired"])
            if not acquired:
                acquisition_failures.add(key)
            expected_status = "decoded" if acquired else "acquisition_failed"
            add(errors, row["status"] == expected_status, f"status differs at {key}")
            add(errors, as_bool(row["frame_success"]) is False or acquired,
                f"failed acquisition claims an exact payload at {key}")
            for column in HASH_COLUMNS[:-1]:
                add(errors, len(row[column]) == 64, f"invalid {column} at {key}")
            add(errors, len(row["corrected_sha256"]) == 64 if acquired else
                row["corrected_sha256"] == "", f"corrected hash differs at {key}")
            acquisition_trace = safe_evidence_path(root, row["acquisition_trace"])
            add(errors, acquisition_trace is not None and acquisition_trace.is_file(),
                f"missing acquisition trace at {key}")
            if acquisition_trace is not None and acquisition_trace.is_file():
                add(errors, sha256(acquisition_trace) == row["acquisition_trace_sha256"],
                    f"acquisition trace hash differs at {key}")
            if acquired:
                add(errors, int(row["decoded_bits"]) == expected_payload_bits,
                    f"decoded payload length differs at {key}")
                add(errors, 0 <= int(row["bit_errors"]) <= expected_payload_bits,
                    f"bit errors differ at {key}")
                receiver_trace = safe_evidence_path(root, row["receiver_trace"])
                add(errors, receiver_trace is not None and receiver_trace.is_file(),
                    f"missing receiver trace at {key}")
                if receiver_trace is not None and receiver_trace.is_file():
                    add(errors, sha256(receiver_trace) == row["receiver_trace_sha256"],
                        f"receiver trace hash differs at {key}")
                calls = int(row["decoder_calls"])
                iterations = int(row["decoder_iterations"])
                if row["receiver"] == "standard":
                    add(errors, calls <= 1 and iterations <= 8,
                        f"Standard BP8 budget differs at {key}")
                elif row["receiver"] == "standard_bp32":
                    add(errors, calls <= 1 and iterations <= 32,
                        f"Standard BP32 budget differs at {key}")
                else:
                    add(errors, calls <= 4 and iterations <= 32,
                        f"IRIS-BP budget differs at {key}")
            else:
                add(errors, row["decoded_bits"] == "0" and row["bit_errors"] == "",
                    f"failed acquisition contains decoded bits at {key}")
                add(errors, row["receiver_trace"] == "" and
                    row["receiver_trace_sha256"] == "", f"failed acquisition has receiver trace at {key}")
                add(errors, row["decoder_calls"] == "0" and
                    row["decoder_iterations"] == "0", f"decoder ran after failure at {key}")
        except (KeyError, TypeError, ValueError) as error:
            errors.append(f"invalid frame row: {error}")

    expected_keys = {(frame, snr) for frame in range(1, 48) for snr in snrs}
    add(errors, set(groups) == expected_keys, "frame context keys differ")
    for key, rows in groups.items():
        add(errors, len(rows) == 3, f"receiver row count differs at {key}")
        add(errors, {row["receiver"] for row in rows} == set(RECEIVERS),
            f"receiver set differs at {key}")
        add(errors, len({row["acquired"] for row in rows}) == 1,
            f"acquisition result differs between arms at {key}")
        for column in HASH_COLUMNS:
            add(errors, len({row[column] for row in rows}) == 1,
                f"{column} differs between arms at {key}")

    pair_keys: set[tuple[int, int]] = set()
    for row in pairs:
        try:
            key = (int(row["frame"]), int(float(row["snr_db"])))
            add(errors, key not in pair_keys, f"duplicate paired context {key}")
            pair_keys.add(key)
            add(errors, row["pilot_id"] == pilot_id, f"paired pilot ID differs at {key}")
            add(errors, int(row["capture"]) == capture, f"paired capture differs at {key}")
            add(errors, int(row["hydrophone"]) == 3, f"paired hydrophone differs at {key}")
            add(errors, as_bool(row["all_sample_hashes_match"]),
                f"sample-hash gate failed at {key}")
            arms = {arm["receiver"]: arm for arm in groups.get(key, ())}
            for column in HASH_COLUMNS:
                add(errors, all(arm[column] == row[column] for arm in arms.values()),
                    f"paired {column} differs at {key}")
            acquired = as_bool(row["acquired"])
            add(errors, acquired == (key not in acquisition_failures),
                f"paired acquisition status differs at {key}")
            if acquired and set(arms) == set(RECEIVERS):
                mappings = (
                    ("standard", "standard_bit_errors", "standard_exact"),
                    ("standard_bp32", "standard_bp32_bit_errors", "standard_bp32_exact"),
                    ("ofdm_bp_feedback_ici", "ofdm_bp_feedback_ici_bit_errors",
                     "ofdm_bp_feedback_ici_exact"),
                )
                for receiver, error_column, exact_column in mappings:
                    add(errors, int(row[error_column]) == int(arms[receiver]["bit_errors"]),
                        f"paired errors differ for {receiver} at {key}")
                    add(errors, as_bool(row[exact_column]) ==
                        as_bool(arms[receiver]["frame_success"]),
                        f"paired exact result differs for {receiver} at {key}")
                add(errors, int(row["feedback_round0_bit_errors"]) ==
                    int(row["standard_bit_errors"]), f"round-zero errors differ at {key}")
                add(errors, as_bool(row["feedback_round0_exact"]) ==
                    as_bool(row["standard_exact"]), f"round-zero exact result differs at {key}")
            else:
                add(errors, row["standard_bit_errors"] == "" and
                    row["standard_bp32_bit_errors"] == "" and
                    row["ofdm_bp_feedback_ici_bit_errors"] == "",
                    f"failed acquisition contains paired errors at {key}")
        except (KeyError, TypeError, ValueError) as error:
            errors.append(f"invalid paired row: {error}")
    add(errors, pair_keys == expected_keys, "paired context keys differ")

    aggregate_keys: set[tuple[int, str]] = set()
    for row in aggregates:
        try:
            key = (int(float(row["snr_db"])), row["receiver"])
            add(errors, key not in aggregate_keys, f"duplicate aggregate row {key}")
            aggregate_keys.add(key)
            add(errors, row["pilot_id"] == pilot_id, f"aggregate pilot ID differs at {key}")
            add(errors, int(row["capture"]) == capture, f"aggregate capture differs at {key}")
            add(errors, int(row["hydrophone"]) == 3, f"aggregate hydrophone differs at {key}")
            all_rows = [item for context_key, context_rows in groups.items()
                        if context_key[1] == key[0] for item in context_rows
                        if item["receiver"] == key[1]]
            add(errors, len(all_rows) == 47, f"aggregate frame count differs at {key}")
            add(errors, int(row["frames"]) == 47, f"aggregate frames differ at {key}")
            bit_errors = sum(int(item["bit_errors"]) for item in all_rows
                             if item["bit_errors"] != "")
            decoded_bits = sum(int(item["decoded_bits"]) for item in all_rows)
            add(errors, int(row["bit_errors"]) == bit_errors,
                f"aggregate bit errors differ at {key}")
            add(errors, int(row["decoded_bits"]) == decoded_bits,
                f"aggregate decoded bits differ at {key}")
            if decoded_bits:
                add(errors, math.isclose(float(row["decoded_ber"]), bit_errors / decoded_bits,
                    rel_tol=0, abs_tol=1e-15), f"aggregate BER differs at {key}")
        except (KeyError, TypeError, ValueError) as error:
            errors.append(f"invalid aggregate row: {error}")
    add(errors, aggregate_keys == {(snr, receiver) for snr in snrs for receiver in RECEIVERS},
        "aggregate keys differ")

    add(errors, input_gate.get("status") == "pass", "input gate did not pass")
    add(errors, input_gate.get("contexts") == expected_contexts, "input-gate count differs")
    add(errors, input_gate.get("mismatch_count") == 0, "input gate has mismatches")
    add(errors, round0_gate.get("status") == "pass", "round-zero gate did not pass")
    add(errors, round0_gate.get("exact") is True, "round-zero gate is not exact")
    add(errors, round0_gate.get("mismatch_count") == 0, "round-zero gate has mismatches")
    add(errors, round0_gate.get("contexts_checked") +
        round0_gate.get("contexts_skipped") == expected_contexts,
        "round-zero context accounting differs")

    add(errors, completion.get("status") == "complete", "completion status differs")
    add(errors, completion.get("attempt_id") == ATTEMPT_ID, "completion attempt differs")
    add(errors, completion.get("job_id") == expected_job_id, "completion job differs")
    counts = {
        "contexts": expected_contexts,
        "frame_rows": expected_rows,
        "paired_rows": expected_contexts,
        "aggregate_rows": 3 * len(snrs),
        "acquisition_failures": len(acquisition_failures),
        "decode_errors": 0,
        "pairing_mismatches": 0,
        "round0_mismatches": 0,
    }
    for key, expected in counts.items():
        add(errors, completion.get(key) == expected, f"completion {key} differs")
    hashes = {
        "manifest_sha256": "manifest.json",
        "input_gate_sha256": "input_gate.json",
        "round0_gate_sha256": "round0_gate.json",
        "frames_sha256": "frames.csv",
        "paired_sha256": "paired.csv",
        "aggregate_sha256": "aggregate.csv",
    }
    for field, name in hashes.items():
        add(errors, completion.get(field) == sha256(root / name), f"{field} differs")

    return errors, {
        "job_id": expected_job_id,
        "contexts": expected_contexts,
        "frame_rows": len(frames),
        "paired_rows": len(pairs),
        "aggregate_rows": len(aggregates),
        "acquisition_failures": len(acquisition_failures),
    }


def main(argv: list[str] | None = None) -> int:
    arguments = sys.argv[1:] if argv is None else argv
    if len(arguments) != 1:
        print("usage: validate_job.py JOB_ROOT", file=sys.stderr)
        return 2
    root = Path(arguments[0]).resolve()
    errors, summary = validate(root)
    report = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "status": "pass" if not errors else "fail",
        "errors": errors,
        **summary,
    }
    (root / "validation.json").write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print(json.dumps(report, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
