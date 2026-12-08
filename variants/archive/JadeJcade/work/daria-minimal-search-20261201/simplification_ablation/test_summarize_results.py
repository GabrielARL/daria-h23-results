#!/usr/bin/env python3.11
"""Synthetic receipt-chain tests for summarize_results.py.

All fixtures live under a TemporaryDirectory.  They contain no receiver cases
and invoke no Julia program, campaign controller, service, or worker.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest


SOURCE = Path(__file__).with_name("summarize_results.py")
SPEC = importlib.util.spec_from_file_location("daria_summary", SOURCE)
assert SPEC is not None and SPEC.loader is not None
summary = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = summary
SPEC.loader.exec_module(summary)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def write_receipt(path: Path, fields: list[tuple[str, str]]) -> None:
    path.write_text("\n".join(f"{key}={value}" for key, value in fields) + "\n")
    path.chmod(0o444)


class SyntheticSuite:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.suite = root / "suite"
        self.queue = root / "queue-003"
        self.output = root / "report"
        self.baseline_completion = (
            root / "baseline" / "aggregation" / "final" / "completion.json"
        )
        self.suite.mkdir()
        self.queue.mkdir()
        write_json(self.baseline_completion, {"status": "complete_passed"})
        self._make_queue()
        self._make_stages()
        self._make_full(summary.VARIANTS[0], passed=False)
        self._make_full(summary.VARIANTS[1], passed=True)
        self._make_suite_receipt()

    def _make_queue(self) -> None:
        names = (
            "EXPERIMENT_CARD.md", "VALIDATION.md", "generate_cases.py",
            "score_stage.py", "prepare_selected_campaign.py",
            "score_full_campaign.py", "run_after_baseline.sh",
            "daria-simplification-ablation-001.path",
            "daria-simplification-ablation-001.service",
        )
        lines = []
        for name in names:
            path = self.queue / name
            if name == "run_after_baseline.sh":
                calls = [
                    "run_variant two_term DARIA-SIMP-TWO-TERM-001 0 0 0 default 0 0",
                    "run_variant beta_only DARIA-SIMP-BETA-ONLY-001 0.8 0 0 default 0 0",
                    "run_variant temporal_only DARIA-SIMP-TEMPORAL-ONLY-001 0 0 1 default 0 1",
                    "run_variant quadratic_core DARIA-SIMP-QUADRATIC-CORE-001 0.8 0 1 default 0 1",
                    "run_variant robust_core DARIA-SIMP-FREQ-EV-001 0.8 0 1 0.926 0 1",
                    "run_variant no_frequency DARIA-SIMP-FREQ-001 0.8 1 1 0.926 0 1",
                    "run_variant no_expected_variance DARIA-SIMP-EV-001 0.8 0 1 0.926 0.2 1",
                ]
                path.write_text(
                    f"readonly source_sha={summary.CANDIDATE_SOURCE_SHA256}\n"
                    + "\n".join(calls)
                    + f'\n"full_campaign_order={summary.FULL_ORDER_TEXT}"\n'
                )
            else:
                path.write_text(f"synthetic {name}\n")
            lines.append(f"{digest(path)}  {name}")
            path.chmod(0o444)
        manifest = self.queue / "SHA256SUMS"
        manifest.write_text("\n".join(lines) + "\n")
        manifest.chmod(0o444)
        self.queue.chmod(0o555)
        summary.QUEUE_MANIFEST_SHA256 = digest(manifest)

    def _make_stages(self) -> None:
        cases = self.suite / "frozen-cases.toml"
        cases.write_text("synthetic = true\n")
        summary.CASES_SHA256 = digest(cases)
        candidate_cells = {
            str(snr): value for snr, value in zip(
                range(0, 15, 2), (20, 20, 20, 20, 10, 5, 3, 2), strict=True
            )
        }
        case_ids = [
            f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
            for snr in range(0, 15, 2)
            for frame in range(1, 48)
        ]
        case_ids_toml = ", ".join(json.dumps(value) for value in case_ids)
        for variant in summary.VARIANTS:
            profile = self.suite / variant.label / "ablation_slab376"
            profile.mkdir(parents=True)
            completion = profile / "completion.toml"
            config_lines = "\n".join(
                f"{key} = {value}" for key, value in variant.config.items()
            )
            completion.write_text(
                "schema_version = 1\n"
                'status = "complete_passed"\n'
                f'attempt_id = "{variant.attempt_id}"\n'
                'profile = "ablation_slab376"\n'
                f'candidate_source_sha256 = "{summary.CANDIDATE_SOURCE_SHA256}"\n'
                f"registered_case_ids = [{case_ids_toml}]\n"
                f"completed_case_ids = [{case_ids_toml}]\n"
                "not_run_after_registered_stop = []\n"
                'stopped_after_case = ""\n'
                "old_daria_reference_authentic = true\n"
                "source_identity_verified_after_run = true\n"
                "frozen_scaffold_verified_after_run = true\n"
                "[candidate_config]\n"
                f"{config_lines}\n"
            )
            report = {
                "stage": "slab376",
                "passed": True,
                "authenticated_identity_matches": 376,
                "candidate_errors_by_snr": candidate_cells,
                "baseline_errors_by_snr": candidate_cells,
                "old_daria_errors_by_snr": candidate_cells,
                "candidate_total_errors": 100,
                "baseline_total_errors": 100,
                "old_daria_total_errors": 100,
                "candidate_strict_successes": 10,
                "baseline_strict_successes": 10,
                "old_daria_strict_successes": 10,
                "candidate_zero_syndrome": 10,
                "baseline_zero_syndrome": 10,
                "diagnostic_threshold_passed": True,
                "diagnostics": {
                    "all_snr_cells_within_five_percent": True,
                    "packet_success_and_zero_syndrome_not_lower": True,
                },
                "profile_root": str(profile.resolve()),
                "profile_completion_sha256": digest(completion),
                "attempt_id": variant.attempt_id,
                "candidate_source_sha256": summary.CANDIDATE_SOURCE_SHA256,
                "candidate_config": variant.config,
                "effective_delta": variant.effective_delta,
                "profile": "ablation_slab376",
            }
            write_json(self.suite / variant.label / "slab376-score.json", report)

        fields = [
            ("finished_utc", "2026-12-01T15:00:00+00:00"),
            ("baseline_completion_sha256", digest(self.baseline_completion)),
            ("cases_sha256", summary.CASES_SHA256),
            ("candidate_source_sha256", summary.CANDIDATE_SOURCE_SHA256),
        ]
        for variant in summary.VARIANTS:
            fields.append((summary.STAGE_EXIT_KEYS[variant.label], "0"))
        for variant in summary.VARIANTS:
            fields.append((summary.STAGE_DIAGNOSTIC_KEYS[variant.label], "true"))
        fields.extend([
            ("slab_performance_controls_full_eligibility", "false"),
            (
                "full_eligibility_basis",
                "authenticated_anchor_screen_and_completed_slab",
            ),
            (
                "qualified_full_candidates",
                ",".join(variant.attempt_id for variant in summary.VARIANTS),
            ),
            ("full_campaign_order", summary.FULL_ORDER_TEXT),
        ])
        write_receipt(self.suite / "stage-completion.txt", fields)

    def _make_full(self, variant: summary.Variant, passed: bool) -> None:
        campaign = self.suite / f"full-campaign-{variant.label}"
        final = campaign / "aggregation" / "final"
        final.mkdir(parents=True)
        artifact_names = ("summary.json", "frames.csv", "cells.csv", "diagnostics.json")
        for name in artifact_names:
            (final / name).write_text(f"synthetic {name}\n")
        completion = final / "completion.json"
        write_json(completion, {
            "status": "complete_passed" if passed else "complete_failed",
            "artifact_sha256": {
                name: digest(final / name) for name in artifact_names
            },
        })
        candidate_errors = 104 if passed else 106
        score = self.suite / f"full-score-{variant.label}.json"
        write_json(score, {
            "schema_version": 1,
            "passed": passed,
            "paired_cases": 9024,
            "paired_cells": 192,
            "candidate_campaign": str(campaign.resolve()),
            "baseline_campaign": str(self.baseline_completion.parents[2].resolve()),
            "attempt_id": variant.attempt_id,
            "candidate_source_sha256": summary.CANDIDATE_SOURCE_SHA256,
            "candidate_config": variant.config,
            "effective_delta": variant.effective_delta,
            "candidate_completion_sha256": digest(completion),
            "baseline_completion_sha256": digest(self.baseline_completion),
            "candidate_total_errors": candidate_errors,
            "baseline_total_errors": 100,
            "old_daria_total_errors": 100,
            "selection_gate": {
                "criterion": "synthetic aggregate criterion",
                "passed": passed,
            },
            "integrity": {
                "candidate_aggregation_integrity": True,
                "baseline_aggregation_integrity": True,
            },
        })
        outcome = self.suite / f"full-outcome-{variant.label}.txt"
        write_receipt(outcome, [
            ("finished_utc", "2026-12-01T16:00:00+00:00"),
            ("attempt", variant.attempt_id),
            ("label", variant.label),
            ("controller_exit", "0"),
            ("full_score_exit", "0" if passed else "2"),
            ("campaign", str(campaign)),
            ("campaign_completion_sha256", digest(completion)),
            ("full_score_sha256", digest(score)),
        ])

    def _make_suite_receipt(self) -> None:
        first, second = summary.VARIANTS[:2]
        first_outcome = self.suite / f"full-outcome-{first.label}.txt"
        second_outcome = self.suite / f"full-outcome-{second.label}.txt"
        second_campaign = self.suite / f"full-campaign-{second.label}"
        second_completion = second_campaign / "aggregation/final/completion.json"
        second_score = self.suite / f"full-score-{second.label}.json"
        write_receipt(self.suite / "suite-completion.txt", [
            ("finished_utc", "2026-12-01T17:00:00+00:00"),
            ("status", "selected_full_passed"),
            ("selected_attempt", second.attempt_id),
            ("selected_label", second.label),
            ("selected_campaign", str(second_campaign)),
            (
                "qualified_full_candidates",
                ",".join(variant.attempt_id for variant in summary.VARIANTS),
            ),
            ("attempted_full_candidates", f"{first.attempt_id},{second.attempt_id}"),
            (
                "full_outcome_hashes",
                f"{first.attempt_id}:{digest(first_outcome)},"
                f"{second.attempt_id}:{digest(second_outcome)}",
            ),
            ("selected_completion_sha256", digest(second_completion)),
            ("selected_full_score_sha256", digest(second_score)),
        ])


class SummaryTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="daria-summary-test-")
        self.fixture = SyntheticSuite(Path(self.temporary.name))

    def tearDown(self) -> None:
        for directory, directories, files in os.walk(
            self.temporary.name, topdown=False
        ):
            for name in files:
                Path(directory, name).chmod(0o644)
            for name in directories:
                Path(directory, name).chmod(0o755)
        self.temporary.cleanup()

    def run_summary(self) -> dict:
        return summary.summarize(
            self.fixture.suite,
            self.fixture.queue,
            self.fixture.baseline_completion,
        )

    def test_terminal_first_pass_is_selected_and_all_rows_are_emitted(self) -> None:
        report = self.run_summary()
        self.assertEqual(report["validation_status"], "valid_terminal")
        self.assertTrue(report["selection_final"])
        self.assertEqual(
            report["selected_variant"]["attempt_id"],
            "DARIA-SIMP-BETA-ONLY-001",
        )
        self.assertEqual(len(report["variants"]), 7)
        self.assertEqual(
            [row["full_status"] for row in report["variants"][:3]],
            ["failed", "passed", "not_attempted"],
        )
        paths = summary.emit_report(
            report,
            self.fixture.output,
            self.fixture.suite,
            self.fixture.queue,
            self.fixture.baseline_completion,
            replace=False,
        )
        self.assertEqual(len(paths), 3)
        parsed = json.loads((self.fixture.output / paths[0].name).read_text())
        self.assertEqual(len(parsed["variants"]), 7)
        csv_lines = (self.fixture.output / "daria-simplification-summary.csv").read_text().splitlines()
        self.assertEqual(len(csv_lines), 8)

    def test_pass_without_suite_receipt_does_not_select(self) -> None:
        (self.fixture.suite / "suite-completion.txt").unlink()
        report = self.run_summary()
        self.assertEqual(report["validation_status"], "valid_incomplete")
        self.assertFalse(report["selection_final"])
        self.assertIsNone(report["selected_variant"])
        self.assertEqual(report["variants"][1]["full_status"], "passed")
        self.assertFalse(report["variants"][1]["selected"])

    def test_failed_slab_diagnostic_does_not_remove_full_eligibility(self) -> None:
        score = self.fixture.suite / "two_term" / "slab376-score.json"
        value = json.loads(score.read_text())
        value["candidate_total_errors"] = 106
        value["candidate_errors_by_snr"]["0"] += 6
        value["passed"] = False
        value["diagnostic_threshold_passed"] = False
        value["diagnostics"]["all_snr_cells_within_five_percent"] = False
        write_json(score, value)
        stage = self.fixture.suite / "stage-completion.txt"
        stage.chmod(0o644)
        stage.write_text(stage.read_text().replace(
            "two_term_slab_within_five_percent=true",
            "two_term_slab_within_five_percent=false",
        ))
        stage.chmod(0o444)
        report = self.run_summary()
        self.assertEqual(report["validation_status"], "valid_terminal")
        self.assertFalse(
            report["variants"][0]["slab_diagnostic_threshold_passed"]
        )
        self.assertEqual(report["variants"][0]["full_status"], "failed")
        self.assertEqual(
            report["selected_variant"]["attempt_id"],
            "DARIA-SIMP-BETA-ONLY-001",
        )

    def test_score_hash_tampering_invalidates_selection(self) -> None:
        score = self.fixture.suite / "full-score-beta_only.json"
        value = json.loads(score.read_text())
        value["candidate_total_errors"] = 1
        write_json(score, value)
        report = self.run_summary()
        self.assertEqual(report["validation_status"], "invalid")
        self.assertFalse(report["selection_final"])
        self.assertIsNone(report["selected_variant"])
        self.assertTrue(any("score hash differs" in error for error in report["errors"]))

    def test_invalid_late_stage_field_authenticates_no_slab_boolean(self) -> None:
        stage = self.fixture.suite / "stage-completion.txt"
        stage.chmod(0o644)
        stage.write_text(stage.read_text().replace(
            f"full_campaign_order={summary.FULL_ORDER_TEXT}",
            "full_campaign_order=wrong_order",
        ))
        stage.chmod(0o444)
        report = self.run_summary()
        self.assertEqual(report["validation_status"], "invalid")
        self.assertTrue(all(
            not row["slab_diagnostic_boolean_authenticated_by_stage_receipt"]
            for row in report["variants"]
        ))

    def test_report_cannot_be_written_inside_campaign_root(self) -> None:
        report = self.run_summary()
        with self.assertRaises(summary.ValidationError):
            summary.emit_report(
                report,
                self.fixture.suite / "report",
                self.fixture.suite,
                self.fixture.queue,
                self.fixture.baseline_completion,
                replace=False,
            )

    def test_report_cannot_be_written_inside_baseline_campaign(self) -> None:
        report = self.run_summary()
        baseline_campaign = self.fixture.baseline_completion.parents[2]
        with self.assertRaises(summary.ValidationError):
            summary.emit_report(
                report,
                baseline_campaign / "report",
                self.fixture.suite,
                self.fixture.queue,
                self.fixture.baseline_completion,
                replace=False,
            )


if __name__ == "__main__":
    unittest.main(verbosity=2)
