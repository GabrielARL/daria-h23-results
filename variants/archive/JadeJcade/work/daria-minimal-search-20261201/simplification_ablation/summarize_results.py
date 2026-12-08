#!/usr/bin/env python3.11
"""Validate and summarize the frozen DARIA simplification suite.

This program is deliberately read-only with respect to the suite, its full
campaigns, and queued-source-003.  It writes a Markdown report and matching
JSON/CSV tables only to an explicitly supplied directory outside those roots.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import os
from dataclasses import dataclass
from pathlib import Path
import re
import stat
import tempfile
import tomllib
from typing import Any


DEFAULT_SUITE_ROOT = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "daria-simplification-ablation-001"
)
DEFAULT_QUEUE_ROOT = DEFAULT_SUITE_ROOT / "queued-source-003"
DEFAULT_BASELINE_COMPLETION = Path(
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/"
    "r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/"
    "execution-001/campaign-exec-002/aggregation/final/completion.json"
)

QUEUE_MANIFEST_SHA256 = (
    "d45f1b5cd0a080376a3e74201ba253ef78b76627e4db216b95d2ca5f898d0736"
)
CANDIDATE_SOURCE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
)
CASES_SHA256 = (
    "a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64"
)
FULL_ORDER_TEXT = (
    "two_term_then_beta_only_then_temporal_only_then_quadratic_core_then_"
    "robust_core_then_no_frequency_then_no_expected_variance"
)


@dataclass(frozen=True)
class Variant:
    order: int
    label: str
    attempt_id: str
    beta: float
    expected_variance_weight: float
    temporal_weight: float
    delta: float | None
    frequency_weight: float
    noise_subtraction: float

    @property
    def config(self) -> dict[str, float]:
        value = {
            "beta": self.beta,
            "expected_variance_weight": self.expected_variance_weight,
            "frequency_weight": self.frequency_weight,
            "lambda": 4.0,
            "noise_subtraction": self.noise_subtraction,
            "rho": 3.0,
            "temporal_weight": self.temporal_weight,
        }
        if self.delta is not None:
            value["delta"] = self.delta
        return value

    @property
    def effective_delta(self) -> str | float:
        if self.delta is None:
            return "Inf (pinned source default)"
        return self.delta


VARIANTS = (
    Variant(1, "two_term", "DARIA-SIMP-TWO-TERM-001", 0, 0, 0, None, 0, 0),
    Variant(2, "beta_only", "DARIA-SIMP-BETA-ONLY-001", 0.8, 0, 0, None, 0, 0),
    Variant(
        3, "temporal_only", "DARIA-SIMP-TEMPORAL-ONLY-001",
        0, 0, 1, None, 0, 1,
    ),
    Variant(
        4, "quadratic_core", "DARIA-SIMP-QUADRATIC-CORE-001",
        0.8, 0, 1, None, 0, 1,
    ),
    Variant(
        5, "robust_core", "DARIA-SIMP-FREQ-EV-001",
        0.8, 0, 1, 0.926, 0, 1,
    ),
    Variant(
        6, "no_frequency", "DARIA-SIMP-FREQ-001",
        0.8, 1, 1, 0.926, 0, 1,
    ),
    Variant(
        7, "no_expected_variance", "DARIA-SIMP-EV-001",
        0.8, 0, 1, 0.926, 0.2, 1,
    ),
)
BY_LABEL = {variant.label: variant for variant in VARIANTS}
BY_ATTEMPT = {variant.attempt_id: variant for variant in VARIANTS}

STAGE_EXIT_KEYS = {
    "two_term": "two_term_exit",
    "beta_only": "beta_only_exit",
    "temporal_only": "temporal_only_exit",
    "quadratic_core": "quadratic_core_exit",
    "robust_core": "robust_core_exit",
    "no_frequency": "no_frequency_exit",
    "no_expected_variance": "no_expected_variance_exit",
}
STAGE_DIAGNOSTIC_KEYS = {
    label: f"{label}_slab_within_five_percent" for label in BY_LABEL
}


class ValidationError(ValueError):
    """A durable artifact disagrees with the frozen protocol."""


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValidationError(f"expected a JSON object: {path}")
    return value


def load_toml(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        value = tomllib.load(handle)
    if not isinstance(value, dict):
        raise ValidationError(f"expected a TOML table: {path}")
    return value


def immutable_regular_file(path: Path, description: str) -> None:
    try:
        info = path.lstat()
    except FileNotFoundError as error:
        raise ValidationError(f"{description} is absent: {path}") from error
    if not stat.S_ISREG(info.st_mode) or path.is_symlink():
        raise ValidationError(f"{description} is not a regular non-symlink file: {path}")
    if info.st_mode & 0o222:
        raise ValidationError(f"{description} is writable, not immutable: {path}")


def parse_receipt(path: Path, description: str) -> dict[str, str]:
    immutable_regular_file(path, description)
    result: dict[str, str] = {}
    with path.open(encoding="utf-8") as handle:
        for line_number, raw in enumerate(handle, 1):
            line = raw.rstrip("\n")
            if not line or "=" not in line:
                raise ValidationError(
                    f"{description} has an invalid line {line_number}: {path}"
                )
            key, value = line.split("=", 1)
            if not key or key in result:
                raise ValidationError(
                    f"{description} has a missing or duplicate key at line "
                    f"{line_number}: {path}"
                )
            result[key] = value
    finished = result.get("finished_utc", "")
    if len(finished) < 11 or finished[4] != "-" or "T" not in finished:
        raise ValidationError(f"{description} has no valid finished_utc: {path}")
    return result


def require_keys(
    value: dict[str, Any], expected: set[str], description: str
) -> None:
    actual = set(value)
    if actual != expected:
        missing = sorted(expected - actual)
        extra = sorted(actual - expected)
        raise ValidationError(
            f"{description} keys differ; missing={missing}, extra={extra}"
        )


def validate_queue(queue_root: Path) -> dict[str, Any]:
    queue_root = queue_root.resolve(strict=True)
    if queue_root.is_symlink() or not queue_root.is_dir():
        raise ValidationError(f"queue root is not a real directory: {queue_root}")
    if queue_root.stat().st_mode & 0o222:
        raise ValidationError(f"queue root is writable: {queue_root}")
    manifest = queue_root / "SHA256SUMS"
    immutable_regular_file(manifest, "queue manifest")
    actual_manifest_sha = sha256(manifest)
    if actual_manifest_sha != QUEUE_MANIFEST_SHA256:
        raise ValidationError(
            "queued-source-003 manifest hash differs: "
            f"{actual_manifest_sha}"
        )
    entries: dict[str, str] = {}
    with manifest.open(encoding="utf-8") as handle:
        for line_number, raw in enumerate(handle, 1):
            fields = raw.rstrip("\n").split("  ", 1)
            if len(fields) != 2:
                raise ValidationError(
                    f"queue manifest line {line_number} is malformed"
                )
            expected_hash, name = fields
            if (
                len(expected_hash) != 64
                or any(character not in "0123456789abcdef" for character in expected_hash)
                or not name
                or Path(name).name != name
                or name in entries
            ):
                raise ValidationError(
                    f"queue manifest line {line_number} is unsafe or duplicated"
                )
            entries[name] = expected_hash
    expected_names = {
        "EXPERIMENT_CARD.md", "VALIDATION.md", "generate_cases.py",
        "score_stage.py", "prepare_selected_campaign.py",
        "score_full_campaign.py", "run_after_baseline.sh",
        "daria-simplification-ablation-001.path",
        "daria-simplification-ablation-001.service",
    }
    if set(entries) != expected_names:
        raise ValidationError("queue manifest file set differs from queue-003")
    for name, expected_hash in entries.items():
        artifact = queue_root / name
        immutable_regular_file(artifact, f"queued source {name}")
        actual_hash = sha256(artifact)
        if actual_hash != expected_hash:
            raise ValidationError(
                f"queued source hash differs for {name}: {actual_hash}"
            )
    runner_text = (queue_root / "run_after_baseline.sh").read_text(encoding="utf-8")
    normalized_runner = re.sub(r"\\\s*\n\s*", " ", runner_text)
    normalized_runner = re.sub(r"\s+", " ", normalized_runner)
    expected_calls = [
        "run_variant two_term DARIA-SIMP-TWO-TERM-001 0 0 0 default 0 0",
        "run_variant beta_only DARIA-SIMP-BETA-ONLY-001 0.8 0 0 default 0 0",
        "run_variant temporal_only DARIA-SIMP-TEMPORAL-ONLY-001 0 0 1 default 0 1",
        "run_variant quadratic_core DARIA-SIMP-QUADRATIC-CORE-001 0.8 0 1 default 0 1",
        "run_variant robust_core DARIA-SIMP-FREQ-EV-001 0.8 0 1 0.926 0 1",
        "run_variant no_frequency DARIA-SIMP-FREQ-001 0.8 1 1 0.926 0 1",
        "run_variant no_expected_variance DARIA-SIMP-EV-001 0.8 0 1 0.926 0.2 1",
    ]
    positions = [normalized_runner.find(value) for value in expected_calls]
    if any(position < 0 for position in positions) or positions != sorted(positions):
        raise ValidationError("summarizer variant configuration/order differs from queue-003")
    if f"readonly source_sha={CANDIDATE_SOURCE_SHA256}" not in runner_text:
        raise ValidationError("summarizer candidate-source hash differs from queue-003")
    if f'"full_campaign_order={FULL_ORDER_TEXT}"' not in runner_text:
        raise ValidationError("summarizer full-order receipt text differs from queue-003")
    return {
        "path": str(queue_root),
        "manifest_sha256": actual_manifest_sha,
        "verified_files": len(entries),
        "registered_variants_verified": len(expected_calls),
    }


def ratio(candidate: Any, reference: Any) -> float | None:
    if not isinstance(candidate, int) or not isinstance(reference, int):
        return None
    if reference == 0:
        return None
    return candidate / reference


def within_five_percent(candidate: int, reference: int) -> bool:
    return candidate == 0 if reference == 0 else 100 * candidate <= 105 * reference


def empty_slab() -> dict[str, Any]:
    return {
        "status": "not_available",
        "score_path": None,
        "score_sha256": None,
        "candidate_total_errors": None,
        "baseline_total_errors": None,
        "old_daria_total_errors": None,
        "ratio_to_baseline": None,
        "ratio_to_old_daria": None,
        "diagnostic_threshold_passed": None,
        "all_snr_cells_within_five_percent": None,
        "packet_success_and_zero_syndrome_not_lower": None,
        "authenticated_identity_matches": None,
        "diagnostic_boolean_authenticated_by_stage_receipt": False,
        "detail_hash_anchored_by_immutable_receipt": False,
    }


def validate_slab_score(
    suite_root: Path, variant: Variant, score_path: Path
) -> dict[str, Any]:
    report = load_json(score_path)
    expected_fields = {
        "stage": "slab376",
        "attempt_id": variant.attempt_id,
        "candidate_source_sha256": CANDIDATE_SOURCE_SHA256,
        "candidate_config": variant.config,
        "effective_delta": variant.effective_delta,
        "profile": "ablation_slab376",
        "authenticated_identity_matches": 376,
    }
    for key, expected in expected_fields.items():
        if report.get(key) != expected:
            raise ValidationError(
                f"{variant.attempt_id} slab score {key} is not {expected!r}"
            )
    expected_profile = (suite_root / variant.label / "ablation_slab376").resolve()
    try:
        score_profile = Path(str(report.get("profile_root", ""))).resolve(strict=True)
    except FileNotFoundError as error:
        raise ValidationError(
            f"{variant.attempt_id} slab profile root is absent"
        ) from error
    if score_profile != expected_profile:
        raise ValidationError(f"{variant.attempt_id} slab profile root differs")
    profile_completion = expected_profile / "completion.toml"
    if report.get("profile_completion_sha256") != sha256(profile_completion):
        raise ValidationError(
            f"{variant.attempt_id} slab profile-completion hash differs"
        )
    completion = load_toml(profile_completion)
    expected_case_ids = [
        f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
        for snr in range(0, 15, 2)
        for frame in range(1, 48)
    ]
    completion_fields = {
        "schema_version": 1,
        "attempt_id": variant.attempt_id,
        "profile": "ablation_slab376",
        "candidate_source_sha256": CANDIDATE_SOURCE_SHA256,
        "candidate_config": variant.config,
        "registered_case_ids": expected_case_ids,
        "completed_case_ids": expected_case_ids,
        "not_run_after_registered_stop": [],
        "stopped_after_case": "",
        "old_daria_reference_authentic": True,
        "source_identity_verified_after_run": True,
        "frozen_scaffold_verified_after_run": True,
    }
    for key, expected in completion_fields.items():
        if completion.get(key) != expected:
            raise ValidationError(
                f"{variant.attempt_id} slab completion {key} is not {expected!r}"
            )
    if completion.get("status") not in ("complete_passed", "complete_rejected"):
        raise ValidationError(f"{variant.attempt_id} slab completion is not terminal")
    totals = (
        report.get("candidate_total_errors"),
        report.get("baseline_total_errors"),
        report.get("old_daria_total_errors"),
    )
    if any(not isinstance(value, int) or value < 0 for value in totals):
        raise ValidationError(f"{variant.attempt_id} slab totals are invalid")
    candidate, baseline, old = totals
    recalculated = (
        within_five_percent(candidate, baseline)
        and within_five_percent(candidate, old)
    )
    if (
        report.get("passed") is not recalculated
        or report.get("diagnostic_threshold_passed") is not recalculated
    ):
        raise ValidationError(
            f"{variant.attempt_id} slab diagnostic Boolean differs from totals"
        )
    for key in (
        "candidate_errors_by_snr", "baseline_errors_by_snr",
        "old_daria_errors_by_snr",
    ):
        cells = report.get(key)
        if not isinstance(cells, dict) or set(cells) != {
            str(value) for value in range(0, 15, 2)
        }:
            raise ValidationError(f"{variant.attempt_id} slab {key} is incomplete")
        if any(not isinstance(value, int) or value < 0 for value in cells.values()):
            raise ValidationError(f"{variant.attempt_id} slab {key} is invalid")
    if sum(report["candidate_errors_by_snr"].values()) != candidate:
        raise ValidationError(f"{variant.attempt_id} slab candidate cells do not sum")
    if sum(report["baseline_errors_by_snr"].values()) != baseline:
        raise ValidationError(f"{variant.attempt_id} slab baseline cells do not sum")
    if sum(report["old_daria_errors_by_snr"].values()) != old:
        raise ValidationError(f"{variant.attempt_id} slab old-DARIA cells do not sum")
    diagnostics = report.get("diagnostics")
    if not isinstance(diagnostics, dict):
        raise ValidationError(f"{variant.attempt_id} slab diagnostics are absent")
    for key in (
        "all_snr_cells_within_five_percent",
        "packet_success_and_zero_syndrome_not_lower",
    ):
        if not isinstance(diagnostics.get(key), bool):
            raise ValidationError(f"{variant.attempt_id} slab diagnostic {key} is invalid")
    cell_gate = all(
        within_five_percent(
            report["candidate_errors_by_snr"][str(snr)],
            report["baseline_errors_by_snr"][str(snr)],
        )
        and within_five_percent(
            report["candidate_errors_by_snr"][str(snr)],
            report["old_daria_errors_by_snr"][str(snr)],
        )
        for snr in range(0, 15, 2)
    )
    if diagnostics["all_snr_cells_within_five_percent"] is not cell_gate:
        raise ValidationError(
            f"{variant.attempt_id} slab per-SNR diagnostic differs from counts"
        )
    count_names = (
        "candidate_strict_successes", "baseline_strict_successes",
        "old_daria_strict_successes", "candidate_zero_syndrome",
        "baseline_zero_syndrome",
    )
    counts = {name: report.get(name) for name in count_names}
    if any(not isinstance(value, int) or value < 0 for value in counts.values()):
        raise ValidationError(f"{variant.attempt_id} slab count diagnostics are invalid")
    count_gate = (
        counts["candidate_strict_successes"] >= counts["baseline_strict_successes"]
        and counts["candidate_strict_successes"] >= counts["old_daria_strict_successes"]
        and counts["candidate_zero_syndrome"] >= counts["baseline_zero_syndrome"]
    )
    if diagnostics["packet_success_and_zero_syndrome_not_lower"] is not count_gate:
        raise ValidationError(
            f"{variant.attempt_id} slab packet/syndrome diagnostic differs from counts"
        )
    return {
        "status": "complete",
        "score_path": str(score_path),
        "score_sha256": sha256(score_path),
        "candidate_total_errors": candidate,
        "baseline_total_errors": baseline,
        "old_daria_total_errors": old,
        "ratio_to_baseline": ratio(candidate, baseline),
        "ratio_to_old_daria": ratio(candidate, old),
        "diagnostic_threshold_passed": recalculated,
        "all_snr_cells_within_five_percent": diagnostics[
            "all_snr_cells_within_five_percent"
        ],
        "packet_success_and_zero_syndrome_not_lower": diagnostics[
            "packet_success_and_zero_syndrome_not_lower"
        ],
        "authenticated_identity_matches": 376,
        "diagnostic_boolean_authenticated_by_stage_receipt": False,
        "detail_hash_anchored_by_immutable_receipt": False,
    }


def validate_stage_receipt(
    suite_root: Path,
    baseline_completion: Path,
    slabs: dict[str, dict[str, Any]],
) -> tuple[dict[str, str], list[str]]:
    path = suite_root / "stage-completion.txt"
    receipt = parse_receipt(path, "stage receipt")
    expected_keys = {
        "finished_utc", "baseline_completion_sha256", "cases_sha256",
        "candidate_source_sha256", "slab_performance_controls_full_eligibility",
        "full_eligibility_basis", "qualified_full_candidates",
        "full_campaign_order",
        *STAGE_EXIT_KEYS.values(), *STAGE_DIAGNOSTIC_KEYS.values(),
    }
    require_keys(receipt, expected_keys, "stage receipt")
    if receipt["baseline_completion_sha256"] != sha256(baseline_completion):
        raise ValidationError("stage receipt baseline-completion hash differs")
    if receipt["cases_sha256"] != CASES_SHA256:
        raise ValidationError("stage receipt case-registry hash differs")
    cases = suite_root / "frozen-cases.toml"
    if not cases.is_file() or sha256(cases) != CASES_SHA256:
        raise ValidationError("frozen case registry is absent or differs")
    if receipt["candidate_source_sha256"] != CANDIDATE_SOURCE_SHA256:
        raise ValidationError("stage receipt candidate-source hash differs")
    if receipt["slab_performance_controls_full_eligibility"] != "false":
        raise ValidationError("stage receipt incorrectly makes the slab a gate")
    if receipt["full_eligibility_basis"] != (
        "authenticated_anchor_screen_and_completed_slab"
    ):
        raise ValidationError("stage receipt full-eligibility basis differs")
    if receipt["full_campaign_order"] != FULL_ORDER_TEXT:
        raise ValidationError("stage receipt full-campaign order differs")

    qualified: list[str] = []
    for variant in VARIANTS:
        try:
            exit_code = int(receipt[STAGE_EXIT_KEYS[variant.label]])
        except ValueError as error:
            raise ValidationError(
                f"{variant.attempt_id} has a non-integer stage exit"
            ) from error
        diagnostic = receipt[STAGE_DIAGNOSTIC_KEYS[variant.label]]
        if exit_code == 0:
            qualified.append(variant.attempt_id)
            slab = slabs[variant.label]
            if slab["status"] != "complete":
                raise ValidationError(
                    f"{variant.attempt_id} is qualified without a complete slab score"
                )
            expected = "true" if slab["diagnostic_threshold_passed"] else "false"
            if diagnostic != expected:
                raise ValidationError(
                    f"{variant.attempt_id} slab diagnostic differs from stage receipt"
                )
        elif exit_code == 2:
            if diagnostic != "not_run" or slabs[variant.label]["status"] == "complete":
                raise ValidationError(
                    f"{variant.attempt_id} rejected stage state is inconsistent"
                )
        else:
            raise ValidationError(
                f"{variant.attempt_id} stage receipt has unsupported exit {exit_code}"
            )
    expected_qualified = ",".join(qualified) if qualified else "none"
    if receipt["qualified_full_candidates"] != expected_qualified:
        raise ValidationError("stage receipt qualified-candidate order differs")
    for attempt in qualified:
        slabs[BY_ATTEMPT[attempt].label][
            "diagnostic_boolean_authenticated_by_stage_receipt"
        ] = True
    return receipt, qualified


def validate_aggregation_completion(completion_path: Path) -> str:
    completion = load_json(completion_path)
    if completion.get("status") not in ("complete_passed", "complete_failed"):
        raise ValidationError(f"full aggregation is not terminal: {completion_path}")
    final_root = completion_path.parent
    artifact_hashes = completion.get("artifact_sha256")
    if not isinstance(artifact_hashes, dict):
        raise ValidationError(f"full aggregation has no artifact hashes: {completion_path}")
    for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json"):
        artifact = final_root / name
        if not artifact.is_file() or artifact_hashes.get(name) != sha256(artifact):
            raise ValidationError(
                f"full aggregation artifact hash differs for {name}: {completion_path}"
            )
    return sha256(completion_path)


def campaign_root_from_completion(completion_path: Path) -> Path:
    resolved = completion_path.resolve()
    if (
        resolved.name != "completion.json"
        or resolved.parent.name != "final"
        or resolved.parent.parent.name != "aggregation"
    ):
        raise ValidationError(
            "baseline completion must be CAMPAIGN/aggregation/final/completion.json"
        )
    return resolved.parents[2]


def empty_full(suite_root: Path, variant: Variant) -> dict[str, Any]:
    campaign = suite_root / f"full-campaign-{variant.label}"
    score = suite_root / f"full-score-{variant.label}.json"
    if campaign.exists() or score.exists():
        status = "in_progress"
    else:
        status = "not_attempted"
    return {
        "status": status,
        "attempted": status != "not_attempted",
        "outcome_path": None,
        "outcome_sha256": None,
        "score_path": str(score) if score.exists() else None,
        "score_sha256": sha256(score) if score.is_file() else None,
        "paired_cases": None,
        "paired_cells": None,
        "candidate_total_errors": None,
        "baseline_total_errors": None,
        "old_daria_total_errors": None,
        "ratio_to_baseline": None,
        "ratio_to_old_daria": None,
        "selection_gate_passed": None,
        "integrity_passed": None,
        "selected": False,
    }


def validate_full_outcome(
    suite_root: Path,
    baseline_completion: Path,
    variant: Variant,
) -> dict[str, Any]:
    outcome_path = suite_root / f"full-outcome-{variant.label}.txt"
    receipt = parse_receipt(outcome_path, f"{variant.attempt_id} full outcome")
    expected_keys = {
        "finished_utc", "attempt", "label", "controller_exit",
        "full_score_exit", "campaign", "campaign_completion_sha256",
        "full_score_sha256",
    }
    require_keys(receipt, expected_keys, f"{variant.attempt_id} full outcome")
    if receipt["attempt"] != variant.attempt_id or receipt["label"] != variant.label:
        raise ValidationError(f"{variant.attempt_id} full outcome identity differs")
    if receipt["controller_exit"] not in {"0", "2", "99"}:
        raise ValidationError(f"{variant.attempt_id} controller exit is invalid")
    if receipt["full_score_exit"] not in {"0", "2"}:
        raise ValidationError(f"{variant.attempt_id} full score exit is invalid")
    expected_campaign = (suite_root / f"full-campaign-{variant.label}").resolve()
    try:
        campaign = Path(receipt["campaign"]).resolve(strict=True)
    except FileNotFoundError as error:
        raise ValidationError(f"{variant.attempt_id} campaign is absent") from error
    if campaign != expected_campaign:
        raise ValidationError(f"{variant.attempt_id} campaign path differs")
    completion_path = campaign / "aggregation" / "final" / "completion.json"
    completion_sha = validate_aggregation_completion(completion_path)
    if receipt["campaign_completion_sha256"] != completion_sha:
        raise ValidationError(f"{variant.attempt_id} completion hash differs")
    score_path = suite_root / f"full-score-{variant.label}.json"
    score_sha = sha256(score_path)
    if receipt["full_score_sha256"] != score_sha:
        raise ValidationError(f"{variant.attempt_id} score hash differs")
    report = load_json(score_path)
    expected_fields = {
        "schema_version": 1,
        "attempt_id": variant.attempt_id,
        "candidate_source_sha256": CANDIDATE_SOURCE_SHA256,
        "candidate_config": variant.config,
        "effective_delta": variant.effective_delta,
        "candidate_completion_sha256": completion_sha,
        "baseline_completion_sha256": sha256(baseline_completion),
        "paired_cases": 9024,
        "paired_cells": 192,
        "candidate_campaign": str(campaign),
        "baseline_campaign": str(campaign_root_from_completion(baseline_completion)),
    }
    for key, expected in expected_fields.items():
        if report.get(key) != expected:
            raise ValidationError(
                f"{variant.attempt_id} full score {key} is not {expected!r}"
            )
    totals = (
        report.get("candidate_total_errors"),
        report.get("baseline_total_errors"),
        report.get("old_daria_total_errors"),
    )
    if any(not isinstance(value, int) or value < 0 for value in totals):
        raise ValidationError(f"{variant.attempt_id} full totals are invalid")
    candidate, baseline, old = totals
    gate = within_five_percent(candidate, baseline) and within_five_percent(candidate, old)
    selection_gate = report.get("selection_gate")
    integrity = report.get("integrity")
    integrity_passed = (
        isinstance(integrity, dict)
        and integrity.get("candidate_aggregation_integrity") is True
        and integrity.get("baseline_aggregation_integrity") is True
    )
    passed = gate and integrity_passed
    if (
        not isinstance(selection_gate, dict)
        or selection_gate.get("passed") is not gate
        or report.get("passed") is not passed
    ):
        raise ValidationError(f"{variant.attempt_id} full score Boolean differs from totals")
    expected_exit = "0" if passed else "2"
    if receipt["full_score_exit"] != expected_exit:
        raise ValidationError(f"{variant.attempt_id} full score exit differs")
    return {
        "status": "passed" if passed else "failed",
        "attempted": True,
        "outcome_path": str(outcome_path),
        "outcome_sha256": sha256(outcome_path),
        "score_path": str(score_path),
        "score_sha256": score_sha,
        "paired_cases": 9024,
        "paired_cells": 192,
        "candidate_total_errors": candidate,
        "baseline_total_errors": baseline,
        "old_daria_total_errors": old,
        "ratio_to_baseline": ratio(candidate, baseline),
        "ratio_to_old_daria": ratio(candidate, old),
        "selection_gate_passed": gate,
        "integrity_passed": integrity_passed,
        "selected": False,
    }


def validate_full_order(
    qualified: list[str], full: dict[str, dict[str, Any]]
) -> list[str]:
    qualified_labels = [BY_ATTEMPT[attempt].label for attempt in qualified]
    observed_labels = [
        variant.label for variant in VARIANTS
        if full[variant.label]["status"] in {"passed", "failed"}
    ]
    if observed_labels != qualified_labels[:len(observed_labels)]:
        raise ValidationError("immutable full outcomes are not a prefix of the fixed order")
    passes = [
        label for label in observed_labels if full[label]["status"] == "passed"
    ]
    if passes:
        first_pass_index = observed_labels.index(passes[0])
        if first_pass_index != len(observed_labels) - 1 or len(passes) != 1:
            raise ValidationError("a full campaign was attempted after the first pass")
    in_progress_labels = [
        variant.label for variant in VARIANTS
        if full[variant.label]["status"] == "in_progress"
    ]
    if len(in_progress_labels) > 1:
        raise ValidationError("more than one full campaign appears in progress")
    if in_progress_labels:
        next_index = len(observed_labels)
        if (
            next_index >= len(qualified_labels)
            or in_progress_labels[0] != qualified_labels[next_index]
        ):
            raise ValidationError("in-progress full campaign is outside the fixed order")
        if passes:
            raise ValidationError("a full campaign is in progress after a pass")
    return [BY_LABEL[label].attempt_id for label in observed_labels]


def validate_suite_receipt(
    suite_root: Path,
    baseline_completion: Path,
    qualified: list[str],
    attempted: list[str],
    full: dict[str, dict[str, Any]],
) -> tuple[dict[str, str], Variant | None]:
    path = suite_root / "suite-completion.txt"
    receipt = parse_receipt(path, "suite receipt")
    status_value = receipt.get("status")
    if status_value == "no_simplification_integrity_eligible":
        expected_keys = {
            "finished_utc", "status", "selected_attempt", "full_campaign",
            "selected_completion_sha256",
        }
        require_keys(receipt, expected_keys, "suite receipt")
        if qualified or attempted:
            raise ValidationError("suite receipt says no eligible variant but attempts exist")
        expected = {
            "selected_attempt": "BASELINE-RETAINED",
            "full_campaign": "not_run",
            "selected_completion_sha256": sha256(baseline_completion),
        }
        for key, value in expected.items():
            if receipt[key] != value:
                raise ValidationError(f"suite receipt {key} differs")
        return receipt, None

    if status_value not in {
        "selected_full_passed", "no_simplification_passed_full_gate"
    }:
        raise ValidationError(f"suite receipt status is unsupported: {status_value!r}")
    expected_keys = {
        "finished_utc", "status", "selected_attempt", "selected_label",
        "selected_campaign", "qualified_full_candidates",
        "attempted_full_candidates", "full_outcome_hashes",
        "selected_completion_sha256", "selected_full_score_sha256",
    }
    require_keys(receipt, expected_keys, "suite receipt")
    qualified_csv = ",".join(qualified) if qualified else "none"
    attempted_csv = ",".join(attempted)
    if receipt["qualified_full_candidates"] != qualified_csv:
        raise ValidationError("suite receipt qualified order differs")
    if receipt["attempted_full_candidates"] != attempted_csv:
        raise ValidationError("suite receipt attempted order differs")
    expected_hashes = ",".join(
        f"{attempt}:{full[BY_ATTEMPT[attempt].label]['outcome_sha256']}"
        for attempt in attempted
    )
    if receipt["full_outcome_hashes"] != expected_hashes:
        raise ValidationError("suite receipt outcome hash chain differs")

    if status_value == "selected_full_passed":
        passing = [
            attempt for attempt in attempted
            if full[BY_ATTEMPT[attempt].label]["status"] == "passed"
        ]
        if len(passing) != 1 or passing[0] != attempted[-1]:
            raise ValidationError("suite receipt has no unique first full pass")
        selected = BY_ATTEMPT.get(receipt["selected_attempt"])
        if selected is None or selected.attempt_id != passing[0]:
            raise ValidationError("suite receipt selected attempt is not the first pass")
        selected_full = full[selected.label]
        campaign = suite_root / f"full-campaign-{selected.label}"
        expected = {
            "selected_label": selected.label,
            "selected_campaign": str(campaign),
            "selected_completion_sha256": (
                validate_aggregation_completion(
                    campaign / "aggregation" / "final" / "completion.json"
                )
            ),
            "selected_full_score_sha256": selected_full["score_sha256"],
        }
        for key, value in expected.items():
            if receipt[key] != value:
                raise ValidationError(f"suite receipt {key} differs")
        return receipt, selected

    if any(full[BY_ATTEMPT[attempt].label]["status"] == "passed" for attempt in attempted):
        raise ValidationError("suite receipt retains the baseline despite a full pass")
    if attempted != qualified:
        raise ValidationError("suite receipt stopped before all eligible variants failed")
    expected = {
        "selected_attempt": "BASELINE-RETAINED",
        "selected_label": "baseline",
        "selected_campaign": "not_run",
        "selected_completion_sha256": sha256(baseline_completion),
        "selected_full_score_sha256": "not_applicable",
    }
    for key, value in expected.items():
        if receipt[key] != value:
            raise ValidationError(f"suite receipt {key} differs")
    return receipt, None


def table_rows(
    slabs: dict[str, dict[str, Any]], full: dict[str, dict[str, Any]]
) -> list[dict[str, Any]]:
    rows = []
    for variant in VARIANTS:
        rows.append({
            "order": variant.order,
            "attempt_id": variant.attempt_id,
            "label": variant.label,
            "beta": variant.beta,
            "expected_variance_weight": variant.expected_variance_weight,
            "temporal_weight": variant.temporal_weight,
            "delta": "default_Inf" if variant.delta is None else variant.delta,
            "frequency_weight": variant.frequency_weight,
            "noise_subtraction": variant.noise_subtraction,
            "slab_status": slabs[variant.label]["status"],
            "slab_candidate_errors": slabs[variant.label]["candidate_total_errors"],
            "slab_baseline_errors": slabs[variant.label]["baseline_total_errors"],
            "slab_old_daria_errors": slabs[variant.label]["old_daria_total_errors"],
            "slab_ratio_to_baseline": slabs[variant.label]["ratio_to_baseline"],
            "slab_ratio_to_old_daria": slabs[variant.label]["ratio_to_old_daria"],
            "slab_diagnostic_threshold_passed": slabs[variant.label][
                "diagnostic_threshold_passed"
            ],
            "slab_all_snr_cells_within_five_percent": slabs[variant.label][
                "all_snr_cells_within_five_percent"
            ],
            "slab_packet_success_and_zero_syndrome_not_lower": slabs[
                variant.label
            ]["packet_success_and_zero_syndrome_not_lower"],
            "slab_diagnostic_boolean_authenticated_by_stage_receipt": slabs[
                variant.label
            ]["diagnostic_boolean_authenticated_by_stage_receipt"],
            "slab_detail_hash_anchored_by_immutable_receipt": slabs[
                variant.label
            ]["detail_hash_anchored_by_immutable_receipt"],
            "full_status": full[variant.label]["status"],
            "full_attempted": full[variant.label]["attempted"],
            "full_paired_cases": full[variant.label]["paired_cases"],
            "full_paired_cells": full[variant.label]["paired_cells"],
            "full_candidate_errors": full[variant.label]["candidate_total_errors"],
            "full_baseline_errors": full[variant.label]["baseline_total_errors"],
            "full_old_daria_errors": full[variant.label]["old_daria_total_errors"],
            "full_ratio_to_baseline": full[variant.label]["ratio_to_baseline"],
            "full_ratio_to_old_daria": full[variant.label]["ratio_to_old_daria"],
            "full_selection_gate_passed": full[variant.label][
                "selection_gate_passed"
            ],
            "full_integrity_passed": full[variant.label]["integrity_passed"],
            "selected": full[variant.label]["selected"],
        })
    return rows


def summarize(
    suite_root: Path,
    queue_root: Path,
    baseline_completion: Path,
) -> dict[str, Any]:
    suite_root = suite_root.resolve(strict=True)
    queue_root = queue_root.resolve(strict=True)
    errors: list[str] = []
    warnings: list[str] = []
    checks: dict[str, Any] = {
        "queue": "not_checked",
        "stage_receipt": "not_available",
        "full_outcomes": "not_available",
        "full_order": "not_available",
        "suite_receipt": "not_available",
    }
    evidence: dict[str, Any] = {
        "suite_root": str(suite_root),
        "queue_root": str(queue_root),
        "baseline_completion": str(baseline_completion),
    }
    try:
        evidence["queue"] = validate_queue(queue_root)
        checks["queue"] = "valid"
    except (OSError, ValueError, json.JSONDecodeError) as error:
        checks["queue"] = "invalid"
        errors.append(str(error))

    slabs = {variant.label: empty_slab() for variant in VARIANTS}
    for variant in VARIANTS:
        score = suite_root / variant.label / "slab376-score.json"
        if not score.exists():
            profile = suite_root / variant.label / "ablation_slab376"
            if profile.exists():
                slabs[variant.label]["status"] = "in_progress"
            continue
        try:
            slabs[variant.label] = validate_slab_score(suite_root, variant, score)
        except (OSError, ValueError, json.JSONDecodeError) as error:
            slabs[variant.label]["status"] = "invalid"
            errors.append(str(error))

    stage_path = suite_root / "stage-completion.txt"
    qualified: list[str] = []
    if stage_path.exists():
        try:
            stage_receipt, qualified = validate_stage_receipt(
                suite_root, baseline_completion, slabs
            )
            checks["stage_receipt"] = "valid"
            evidence["stage_receipt"] = {
                "path": str(stage_path), "sha256": sha256(stage_path),
                "finished_utc": stage_receipt["finished_utc"],
            }
        except (OSError, ValueError, json.JSONDecodeError) as error:
            checks["stage_receipt"] = "invalid"
            errors.append(str(error))
    elif any(slab["status"] == "complete" for slab in slabs.values()):
        warnings.append("slab scores exist, but the immutable stage receipt is not yet available")
    if any(slab["status"] == "complete" for slab in slabs.values()):
        warnings.append(
            "queue-003's immutable stage receipt authenticates each slab threshold "
            "Boolean, but it does not hash the quantitative slab score; slab totals "
            "and secondary diagnostics are validated current-file details"
        )

    full = {variant.label: empty_full(suite_root, variant) for variant in VARIANTS}
    expected_outcomes = {
        f"full-outcome-{variant.label}.txt" for variant in VARIANTS
    }
    unexpected_outcomes = {
        path.name for path in suite_root.glob("full-outcome-*.txt")
    } - expected_outcomes
    if unexpected_outcomes:
        errors.append(
            "unregistered full-outcome receipt(s): "
            + ", ".join(sorted(unexpected_outcomes))
        )
    for variant in VARIANTS:
        outcome = suite_root / f"full-outcome-{variant.label}.txt"
        if not outcome.exists():
            continue
        try:
            full[variant.label] = validate_full_outcome(
                suite_root, baseline_completion, variant
            )
        except (OSError, ValueError, json.JSONDecodeError) as error:
            full[variant.label]["status"] = "invalid"
            full[variant.label]["attempted"] = True
            errors.append(str(error))

    attempted: list[str] = []
    if checks["stage_receipt"] == "valid" and not unexpected_outcomes:
        try:
            attempted = validate_full_order(qualified, full)
            checks["full_order"] = "valid"
            checks["full_outcomes"] = (
                "valid" if attempted else "not_available"
            )
        except ValidationError as error:
            checks["full_order"] = "invalid"
            errors.append(str(error))
    elif any(value["attempted"] for value in full.values()):
        warnings.append(
            "full-campaign artifacts exist before a valid immutable stage receipt"
        )

    selected: Variant | None = None
    suite_receipt_path = suite_root / "suite-completion.txt"
    suite_status = "incomplete"
    if suite_receipt_path.exists():
        if checks["stage_receipt"] != "valid" or checks["full_order"] != "valid":
            checks["suite_receipt"] = "invalid"
            errors.append("suite receipt cannot be validated without valid stage and order checks")
        else:
            try:
                suite_receipt, selected = validate_suite_receipt(
                    suite_root, baseline_completion, qualified, attempted, full
                )
                checks["suite_receipt"] = "valid"
                suite_status = suite_receipt["status"]
                evidence["suite_receipt"] = {
                    "path": str(suite_receipt_path),
                    "sha256": sha256(suite_receipt_path),
                    "finished_utc": suite_receipt["finished_utc"],
                }
            except (OSError, ValueError, json.JSONDecodeError) as error:
                checks["suite_receipt"] = "invalid"
                errors.append(str(error))

    if errors:
        validation_status = "invalid"
        selected = None
        selection_final = False
    elif checks["suite_receipt"] == "valid":
        validation_status = "valid_terminal"
        selection_final = True
    else:
        validation_status = "valid_incomplete"
        selection_final = False
        selected = None
        if suite_receipt_path.exists():
            warnings.append("suite receipt exists but has not validated")
        else:
            warnings.append("immutable suite completion is absent; no variant is selected")

    if selected is not None:
        full[selected.label]["selected"] = True
    rows = table_rows(slabs, full)
    return {
        "schema_version": 1,
        "validation_status": validation_status,
        "suite_status": suite_status,
        "selection_final": selection_final,
        "selected_variant": (
            {
                "order": selected.order,
                "attempt_id": selected.attempt_id,
                "label": selected.label,
                "reason": "first validated full-population pass in the fixed simplicity order",
            }
            if selected is not None else None
        ),
        "baseline_retained": (
            selection_final and suite_status in {
                "no_simplification_integrity_eligible",
                "no_simplification_passed_full_gate",
            }
        ),
        "selection_rule": {
            "population": "9024 paired cases and 192 cells",
            "performance_gate": (
                "candidate aggregate payload errors are no greater than 105 percent "
                "of both the current baseline and old DARIA"
            ),
            "slab_role": "diagnostic only",
            "order": [variant.attempt_id for variant in VARIANTS],
        },
        "checks": checks,
        "evidence": evidence,
        "errors": errors,
        "warnings": warnings,
        "variants": rows,
    }


def display_ratio(value: Any) -> str:
    if not isinstance(value, (int, float)):
        return "—"
    return f"{value:.4f}"


def display_integer(value: Any) -> str:
    return str(value) if isinstance(value, int) else "—"


def render_markdown(report: dict[str, Any]) -> str:
    selected = report["selected_variant"]
    if report["validation_status"] == "invalid":
        outcome = "Invalid evidence — no variant selected."
    elif report["validation_status"] == "valid_incomplete":
        outcome = "Incomplete — no variant selected."
    elif selected is not None:
        outcome = (
            f"Selected `{selected['attempt_id']}`: the first validated "
            "full-population pass in the fixed simplicity order."
        )
    else:
        outcome = "Terminal result — no simplification passed; the baseline is retained."
    lines = [
        "# DARIA simplification result", "", outcome, "",
        "The 376-case slab is diagnostic only. Selection requires a validated "
        "9,024-case score against both the current baseline and old DARIA, plus "
        "the immutable suite receipt that hashes the attempted full outcomes.", "",
        "| Order | Attempt | Slab candidate / baseline / old | Slab diagnostic | "
        "Full candidate / baseline / old | Full result | Selected |",
        "| ---: | --- | --- | --- | --- | --- | --- |",
    ]
    for row in report["variants"]:
        slab_totals = " / ".join(
            display_integer(row[key]) for key in (
                "slab_candidate_errors", "slab_baseline_errors",
                "slab_old_daria_errors",
            )
        )
        slab_gate = row["slab_diagnostic_threshold_passed"]
        if slab_gate is True:
            slab_result = "within 5% (diagnostic)"
        elif slab_gate is False:
            slab_result = "outside 5% (diagnostic)"
        else:
            slab_result = row["slab_status"].replace("_", " ")
        full_totals = " / ".join(
            display_integer(row[key]) for key in (
                "full_candidate_errors", "full_baseline_errors",
                "full_old_daria_errors",
            )
        )
        lines.append(
            f"| {row['order']} | `{row['attempt_id']}` | {slab_totals} | "
            f"{slab_result} | {full_totals} | "
            f"{row['full_status'].replace('_', ' ')} | "
            f"{'yes' if row['selected'] else 'no'} |"
        )
    lines.extend(["", "## Validation", ""])
    for key, value in report["checks"].items():
        lines.append(f"- {key.replace('_', ' ')}: `{value}`")
    if report["errors"]:
        lines.extend(["", "## Evidence errors", ""])
        lines.extend(f"- {value}" for value in report["errors"])
    if report["warnings"]:
        lines.extend(["", "## Current-state notes", ""])
        lines.extend(f"- {value}" for value in report["warnings"])
    lines.append("")
    return "\n".join(lines)


def render_csv(rows: list[dict[str, Any]]) -> str:
    output = io.StringIO(newline="")
    fieldnames = list(rows[0])
    writer = csv.DictWriter(output, fieldnames=fieldnames, lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return output.getvalue()


def is_within(path: Path, root: Path) -> bool:
    try:
        path.relative_to(root)
        return True
    except ValueError:
        return False


def atomic_write(path: Path, content: str, replace: bool) -> None:
    if path.exists() and not replace:
        raise FileExistsError(f"refusing to replace {path}; pass --replace")
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{path.name}.", dir=path.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if temporary.exists():
            temporary.unlink()


def emit_report(
    report: dict[str, Any],
    output_dir: Path,
    suite_root: Path,
    queue_root: Path,
    baseline_completion: Path,
    replace: bool,
) -> list[Path]:
    output_dir = output_dir.resolve()
    suite_root = suite_root.resolve()
    queue_root = queue_root.resolve()
    baseline_campaign = campaign_root_from_completion(baseline_completion)
    protected_roots = (suite_root, queue_root, baseline_campaign)
    if any(is_within(output_dir, root) for root in protected_roots):
        raise ValidationError(
            "output directory must be outside the ablation campaign, baseline "
            "campaign, and frozen queue roots"
        )
    if output_dir.exists() and output_dir.is_symlink():
        raise ValidationError("output directory must not be a symlink")
    output_dir.mkdir(parents=True, exist_ok=True)
    names_and_content = (
        (
            "daria-simplification-summary.json",
            json.dumps(report, indent=2, sort_keys=True) + "\n",
        ),
        ("daria-simplification-summary.csv", render_csv(report["variants"])),
        ("daria-simplification-summary.md", render_markdown(report)),
    )
    if not replace:
        existing = [output_dir / name for name, _ in names_and_content
                    if (output_dir / name).exists()]
        if existing:
            raise FileExistsError(
                "refusing to replace existing report file(s): "
                + ", ".join(str(path) for path in existing)
                + "; pass --replace"
            )
    paths = []
    for name, content in names_and_content:
        path = output_dir / name
        atomic_write(path, content, replace)
        paths.append(path)
    return paths


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite-root", type=Path, default=DEFAULT_SUITE_ROOT)
    parser.add_argument("--queue-root", type=Path, default=DEFAULT_QUEUE_ROOT)
    parser.add_argument(
        "--baseline-completion", type=Path, default=DEFAULT_BASELINE_COMPLETION
    )
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument(
        "--replace", action="store_true",
        help="atomically replace existing report files outside the evidence roots",
    )
    args = parser.parse_args()
    try:
        report = summarize(
            args.suite_root, args.queue_root, args.baseline_completion
        )
        paths = emit_report(
            report, args.output_dir, args.suite_root, args.queue_root,
            args.baseline_completion, args.replace
        )
    except (OSError, ValueError, json.JSONDecodeError) as error:
        parser.exit(2, f"error: {error}\n")
    print(json.dumps({
        "validation_status": report["validation_status"],
        "selection_final": report["selection_final"],
        "selected_variant": report["selected_variant"],
        "outputs": [str(path) for path in paths],
    }, sort_keys=True))
    if report["validation_status"] == "invalid":
        return 2
    if report["validation_status"] == "valid_incomplete":
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
