#!/usr/bin/env python3
"""Apply the preregistered CTRL-OFDM-BP-ICI-001-A1 scientific gate."""

from __future__ import annotations

import csv
import hashlib
import json
import sys
from pathlib import Path


ATTEMPT_ID = "CTRL-OFDM-BP-ICI-001-A1"
REFERENCE_FRAMES_SHA256 = "cafb1647283e3d8546b07d9c42e9ff96ccb783e2b055334b7343d56c905464b8"
REFERENCE_PAIRED_SHA256 = "97c4d7cc0e9c88f62c97e648b60338c03ba99db506f0b739113904799885ed87"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def as_bool(value: str) -> bool:
    if value not in ("true", "false"):
        raise ValueError(f"invalid Boolean {value!r}")
    return value == "true"


def totals(frame_rows: list[dict[str, str]], receiver: str) -> tuple[int, int]:
    selected = [row for row in frame_rows if row["receiver"] == receiver]
    if len(selected) != 94:
        raise ValueError(f"{receiver} has {len(selected)} rows, expected 94")
    return (
        sum(int(row["bit_errors"]) for row in selected),
        sum(as_bool(row["frame_success"]) for row in selected),
    )


def validate(output: Path, reference: Path) -> dict:
    errors: list[str] = []
    validation = json.loads((output / "validation.json").read_text(encoding="utf-8"))
    if validation.get("status") != "pass":
        errors.append("per-job integrity validator did not pass")
    if sha256(reference / "frames.csv") != REFERENCE_FRAMES_SHA256:
        errors.append("authenticated CE-002 frames reference differs")
    if sha256(reference / "paired.csv") != REFERENCE_PAIRED_SHA256:
        errors.append("authenticated CE-002 paired reference differs")

    frame_rows = rows(output / "frames.csv")
    pair_rows = rows(output / "paired.csv")
    if len(frame_rows) != 376 or len(pair_rows) != 94:
        errors.append("anchor matrix is not 94 contexts by four arms")

    try:
        bp8_errors, bp8_exact = totals(frame_rows, "standard")
        bp32_errors, bp32_exact = totals(frame_rows, "standard_bp32")
        fixed_errors, fixed_exact = totals(frame_rows, "fixed_ici_bp32")
        feedback_errors, feedback_exact = totals(frame_rows, "ofdm_bp_feedback_ici")
    except (KeyError, TypeError, ValueError) as exception:
        errors.append(f"invalid receiver totals: {exception}")
        bp8_errors = bp8_exact = bp32_errors = bp32_exact = -1
        fixed_errors = fixed_exact = feedback_errors = feedback_exact = -1

    if (bp8_errors, bp8_exact) != (16831, 22):
        errors.append("authenticated Standard BP8 totals differ")
    if (bp32_errors, bp32_exact) != (14307, 27):
        errors.append("authenticated Standard BP32 totals differ")

    integrity_errors = list(errors)
    no_worse_bp8 = feedback_errors <= bp8_errors and feedback_exact >= bp8_exact
    no_worse_bp32 = feedback_errors <= bp32_errors and feedback_exact >= bp32_exact
    strict_gain = (
        feedback_errors < bp8_errors
        or feedback_exact > bp8_exact
        or feedback_errors < bp32_errors
        or feedback_exact > bp32_exact
    )
    ce002_error_gate = feedback_errors <= 7165
    bp32_exact_gate = feedback_exact >= 27
    benefit_pass = (
        no_worse_bp8
        and no_worse_bp32
        and strict_gain
        and ce002_error_gate
        and bp32_exact_gate
    )
    if not benefit_pass:
        errors.append("persistent ICI arm did not pass the preregistered gate")

    persistent_rows = [row for row in frame_rows if row.get("receiver") == "ofdm_bp_feedback_ici"]
    raw_errors = sum(int(row["raw_bit_errors"]) for row in persistent_rows)
    raw_exact = sum(as_bool(row["raw_exact"]) for row in persistent_rows)
    round0_errors = sum(int(row["round0_bit_errors"]) for row in persistent_rows)
    round0_exact = sum(as_bool(row["round0_exact"]) for row in persistent_rows)
    lost_ce002_contexts = {(16, 16.0), (16, 30.0), (18, 30.0), (37, 16.0), (42, 30.0)}
    pair_by_key = {(int(row["frame"]), float(row["snr_db"])): row for row in pair_rows}
    recovered = sorted(
        {key for key in lost_ce002_contexts
         if key in pair_by_key and as_bool(pair_by_key[key]["ofdm_bp_feedback_ici_exact"])}
    )

    integrity_pass = validation.get("status") == "pass" and not integrity_errors
    return {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "status": "pass" if not errors else "fail",
        "evidence_class": "exposed_anchor_development_evidence",
        "release_full_campaign": False,
        "release_unseen_confirmation": integrity_pass and benefit_pass,
        "paper_claim_authorized": False,
        "unseen_confirmation_required": True,
        "error_count": len(errors),
        "errors": errors,
        "integrity_pass": integrity_pass,
        "provenance": {
            "reference_root": str(reference),
            "reference_frames_sha256": sha256(reference / "frames.csv"),
            "reference_paired_sha256": sha256(reference / "paired.csv"),
            "contexts": len(pair_rows),
        },
        "receiver_anchor": {
            "contexts": len(pair_rows),
            "snr_db": [16, 30],
            "standard_bp8_errors": bp8_errors,
            "standard_bp8_exact_frames": bp8_exact,
            "standard_bp32_errors": bp32_errors,
            "standard_bp32_exact_frames": bp32_exact,
            "fixed_ici_bp32_errors": fixed_errors,
            "fixed_ici_bp32_exact_frames": fixed_exact,
            "persistent_ici_errors": feedback_errors,
            "persistent_ici_exact_frames": feedback_exact,
            "persistent_ici_raw_errors": raw_errors,
            "persistent_ici_raw_exact_frames": raw_exact,
            "persistent_ici_round0_errors": round0_errors,
            "persistent_ici_round0_exact_frames": round0_exact,
            "no_worse_than_bp8": no_worse_bp8,
            "no_worse_than_bp32": no_worse_bp32,
            "strict_gain": strict_gain,
            "ce002_error_ceiling_pass": ce002_error_gate,
            "bp32_exact_floor_pass": bp32_exact_gate,
            "benefit_pass": benefit_pass,
            "ce002_lost_contexts_recovered": [
                {"frame": frame, "snr_db": snr} for frame, snr in recovered
            ],
            "fixed_ici_role": "diagnostic only; excluded from the release decision",
            "benefit_rule": (
                "persistent ICI has no more errors and no fewer exact payloads than BP8 "
                "and BP32, with at least one strict improvement, no more than 7165 errors, "
                "and at least 27 exact payloads"
            ),
        },
    }


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        raise SystemExit("usage: validate_anchor.py OUTPUT CE002_REFERENCE_ROOT")
    output, reference = Path(argv[1]).resolve(), Path(argv[2]).resolve()
    result = validate(output, reference)
    target = output / "anchor_gate.json"
    temporary = output / "anchor_gate.json.tmp"
    temporary.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(target)
    if result["status"] != "pass":
        for error in result["errors"]:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"Validated CTRL-OFDM-BP-ICI-001-A1 exposed anchor: {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
