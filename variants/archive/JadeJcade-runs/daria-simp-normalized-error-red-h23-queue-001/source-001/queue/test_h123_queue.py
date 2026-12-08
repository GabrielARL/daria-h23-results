from __future__ import annotations

import copy
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest import mock

import run_h123_queue as queue


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class AtomicEvidenceTests(unittest.TestCase):
    def test_atomic_state_and_append_only_events(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path_value = root / "campaign"
            runner = queue.QueueRunner(root)
            runner.state("waiting", "path_regression", root=path_value)
            self.assertEqual(
                json.loads(runner.state_path.read_text())["root"], str(path_value)
            )
            runner.event("path_regression", root=path_value, log=root / "run.log")
            runner.event("second_event", root=path_value)
            events = [
                json.loads(line) for line in runner.event_path.read_text().splitlines()
            ]
            self.assertEqual(
                [event["event"] for event in events],
                ["path_regression", "second_event"],
            )
            self.assertEqual(events[0]["root"], str(path_value))
            self.assertEqual(events[0]["log"], str(root / "run.log"))

    def test_json_writers_reject_unknown_types(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with self.assertRaisesRegex(TypeError, "object.*not JSON serializable"):
                queue.atomic_json(root / "state.json", {"unsupported": object()})
            with self.assertRaisesRegex(TypeError, "object.*not JSON serializable"):
                queue.append_json_event(
                    root / "events.jsonl", {"unsupported": object()}
                )

    def test_first_h1_wait_serializes_campaign_path(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            h1_root = root / "h1-campaign"
            h1_score = root / "h1-score.json"
            h1_suite = root / "suite-completion.txt"
            runner = queue.QueueRunner(root / "state")
            active = mock.Mock(stdout="active\n")
            with (
                mock.patch.object(queue, "H1_ROOT", h1_root),
                mock.patch.object(queue, "H1_SCORE", h1_score),
                mock.patch.object(queue, "H1_SUITE_COMPLETION", h1_suite),
                mock.patch.object(queue, "systemctl", return_value=active),
                mock.patch.object(
                    runner,
                    "route_lock",
                    side_effect=AssertionError("H1 wait acquired the route lock"),
                ),
                mock.patch.object(
                    queue.time,
                    "sleep",
                    side_effect=RuntimeError("stop after first wait"),
                ),
                self.assertRaisesRegex(RuntimeError, "stop after first wait"),
            ):
                runner.wait_for_h1()
            state = json.loads(runner.state_path.read_text())
            event = json.loads(runner.event_path.read_text())
            self.assertEqual(state["h1_root"], str(h1_root))
            self.assertEqual(event["event"], "h1_wait")
            self.assertEqual(event["root"], str(h1_root))
            self.assertFalse(event["route_lock_held_while_waiting"])

    def test_complete_failed_h2_does_not_stop_h3(self):
        with tempfile.TemporaryDirectory() as temporary:
            runner = queue.QueueRunner(Path(temporary) / "state")
            h1 = queue.TerminalRecord("complete_failed", "1" * 64, "2" * 64)
            h2 = queue.TerminalRecord("complete_failed", "3" * 64, "4" * 64)
            h3 = queue.TerminalRecord("complete_passed", "5" * 64, "6" * 64)
            with (
                mock.patch.object(runner, "install_signal_handlers"),
                mock.patch.object(runner, "verify_pinned_sources"),
                mock.patch.object(runner, "wait_for_h1", return_value=h1),
                mock.patch.object(runner, "run_gate") as run_gate,
                mock.patch.object(runner, "prepare_campaign") as prepare,
                mock.patch.object(
                    runner, "run_campaign", side_effect=(h2, h3)
                ) as run_campaign,
            ):
                self.assertEqual(runner.execute(), 0)
            self.assertEqual(
                [call.args[0].tag for call in run_campaign.call_args_list],
                ["h2", "h3"],
            )
            self.assertEqual(run_gate.call_count, 4)
            self.assertEqual(prepare.call_count, 2)
            completion = json.loads(
                (runner.state_root / "queue-completion.json").read_text()
            )
            self.assertEqual(
                completion["campaigns"]["h2"]["scientific_status"],
                "complete_failed",
            )
            self.assertFalse(
                completion["matched_h2_h3_full_objective_baseline_available"]
            )

    def make_h1_evidence(self, root: Path, *, passed: bool) -> dict[str, object]:
        h1_root = root / "full-campaign-normalized_error"
        completion = h1_root / "aggregation" / "final" / "completion.json"
        completion.parent.mkdir(parents=True)
        completion.write_text("{}\n")
        baseline_root = root / "baseline"
        baseline_completion = baseline_root / "aggregation" / "final" / "completion.json"
        baseline_completion.parent.mkdir(parents=True)
        score_path = root / "full-score-normalized_error.json"
        outcome_path = root / "full-outcome-normalized_error.txt"
        suite_path = root / "suite-completion.txt"
        record = queue.TerminalRecord("complete_failed", "a" * 64, "b" * 64)
        candidate_total = 800_000 if passed else 900_000
        candidate_summary = h1_root / "aggregation" / "final" / "summary.json"
        candidate_summary.write_text(
            json.dumps({"candidate_total_errors": candidate_total}) + "\n"
        )
        baseline_summary = baseline_root / "aggregation" / "final" / "summary.json"
        baseline_summary.write_text(json.dumps({
            "candidate_total_errors": queue.H1_BASELINE_TOTAL_ERRORS,
            "old_total_errors": queue.REGISTERED_OLD_TOTAL_ERRORS[1],
        }) + "\n")
        baseline_completion.write_text(json.dumps({
            "schema_version": 1,
            "status": "complete_failed",
            "artifact_sha256": {"summary.json": digest(baseline_summary)},
        }) + "\n")
        score = {
            "schema_version": 1,
            "passed": passed,
            "paired_cases": 9024,
            "paired_cells": 192,
            "candidate_campaign": str(h1_root.resolve()),
            "baseline_campaign": str(baseline_root.resolve()),
            "attempt_id": "DARIA-SIMP-NORMALIZED-ERROR-001",
            "candidate_source_sha256": queue.CANDIDATE_SHA256,
            "candidate_config": queue.CONFIG,
            "effective_delta": "Inf (pinned source default)",
            "candidate_completion_sha256": record.completion_sha256,
            "baseline_completion_sha256": digest(baseline_completion),
            "candidate_total_errors": candidate_total,
            "baseline_total_errors": queue.H1_BASELINE_TOTAL_ERRORS,
            "old_daria_total_errors": queue.REGISTERED_OLD_TOTAL_ERRORS[1],
            "selection_gate": {
                "criterion": (
                    "aggregate total payload errors within five percent of both "
                    "references"
                ),
                "passed": passed,
            },
            "integrity": {
                "candidate_aggregation_integrity": True,
                "baseline_aggregation_integrity": True,
            },
        }
        score_path.write_text(json.dumps(score) + "\n")
        score_exit = "0" if passed else "2"
        outcome_path.write_text(
            "finished_utc=2026-12-02T00:00:00+00:00\n"
            "attempt=DARIA-SIMP-NORMALIZED-ERROR-001\n"
            "label=normalized_error\n"
            "controller_exit=2\n"
            f"full_score_exit={score_exit}\n"
            f"campaign={h1_root}\n"
            f"campaign_completion_sha256={record.completion_sha256}\n"
            f"full_score_sha256={digest(score_path)}\n"
        )
        selection = (
            {
                "status": "normalized_error_passed_full_gate",
                "attempt": "DARIA-SIMP-NORMALIZED-ERROR-001",
                "label": "normalized_error",
                "campaign": str(h1_root),
                "completion": record.completion_sha256,
            }
            if passed
            else {
                "status": "normalized_error_rejected_full_gate",
                "attempt": "BASELINE-RETAINED",
                "label": "baseline",
                "campaign": "not_run",
                "completion": digest(baseline_completion),
            }
        )
        suite_path.write_text(
            "finished_utc=2026-12-02T00:00:01+00:00\n"
            f"status={selection['status']}\n"
            f"selected_attempt={selection['attempt']}\n"
            f"selected_label={selection['label']}\n"
            f"selected_campaign={selection['campaign']}\n"
            "attempted_full_candidate=DARIA-SIMP-NORMALIZED-ERROR-001\n"
            f"full_score_exit={score_exit}\n"
            f"full_outcome_sha256={digest(outcome_path)}\n"
            f"selected_completion_sha256={selection['completion']}\n"
            f"candidate_full_score_sha256={digest(score_path)}\n"
        )
        return {
            "h1_root": h1_root,
            "baseline_root": baseline_root,
            "score_path": score_path,
            "outcome_path": outcome_path,
            "suite_path": suite_path,
            "record": record,
        }

    def wait_for_synthetic_h1(self, root: Path, evidence: dict[str, object]):
        runner = queue.QueueRunner(root / "state")
        with (
            mock.patch.object(queue, "H1_ROOT", evidence["h1_root"]),
            mock.patch.object(queue, "H1_SUITE_ROOT", root),
            mock.patch.object(queue, "H1_SCORE", evidence["score_path"]),
            mock.patch.object(queue, "H1_SUITE_COMPLETION", evidence["suite_path"]),
            mock.patch.object(queue, "H1_BASELINE_ROOT", evidence["baseline_root"]),
            mock.patch.object(
                queue,
                "H1_BASELINE_COMPLETION_SHA256",
                digest(
                    evidence["baseline_root"]
                    / "aggregation" / "final" / "completion.json"
                ),
            ),
            mock.patch.object(
                runner, "authenticate_terminal", return_value=evidence["record"]
            ),
        ):
            return runner.wait_for_h1()

    def test_h1_pass_and_fail_selections_are_authenticated(self):
        for passed in (False, True):
            with self.subTest(passed=passed), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                evidence = self.make_h1_evidence(root, passed=passed)
                self.assertEqual(
                    self.wait_for_synthetic_h1(root, evidence), evidence["record"]
                )

    def test_h1_score_arithmetic_tamper_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            evidence = self.make_h1_evidence(root, passed=False)
            score_path = evidence["score_path"]
            score = json.loads(score_path.read_text())
            score["selection_gate"]["passed"] = True
            score_path.write_text(json.dumps(score) + "\n")
            with self.assertRaises(queue.QueueError):
                self.wait_for_synthetic_h1(root, evidence)

    def test_h1_integrity_or_suite_selection_tamper_is_rejected(self):
        for tamper in ("integrity", "suite"):
            with self.subTest(tamper=tamper), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                evidence = self.make_h1_evidence(root, passed=True)
                if tamper == "integrity":
                    score_path = evidence["score_path"]
                    score = json.loads(score_path.read_text())
                    score["integrity"]["candidate_aggregation_integrity"] = False
                    score_path.write_text(json.dumps(score) + "\n")
                else:
                    suite_path = evidence["suite_path"]
                    suite_path.write_text(
                        suite_path.read_text().replace(
                            "selected_label=normalized_error",
                            "selected_label=baseline",
                        )
                    )
                with self.assertRaises(queue.QueueError):
                    self.wait_for_synthetic_h1(root, evidence)

    def test_queue_completion_fully_reauthenticates_h2_and_h3(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            runner = queue.QueueRunner(root / "state")
            roots = {
                "h1": (root / "h1", 1, "H1"),
                "h2": (root / "h2", 2, "H2"),
                "h3": (root / "h3", 3, "H3"),
            }
            records = {
                name: queue.TerminalRecord(
                    "complete_failed", str(index) * 64, str(index + 3) * 64
                )
                for index, name in enumerate(("h1", "h2", "h3"), start=1)
            }
            campaigns = {
                name: {
                    "root": str(roots[name][0]),
                    "scientific_status": record.status,
                    "completion_sha256": record.completion_sha256,
                    "summary_sha256": record.summary_sha256,
                }
                for name, record in records.items()
            }
            completion = {
                "schema_version": 1,
                "queue_id": queue.QUEUE_ID,
                "status": "complete",
                "finished_utc": "2026-12-02T00:00:00+00:00",
                "sequential_order": ["h1", "h2", "h3"],
                "authenticated_cases_per_hydrophone": queue.EXPECTED_CASES,
                "single_worker_policy": {
                    "second_worker_min_available_mib":
                        queue.SECOND_WORKER_MIN_AVAILABLE_MIB,
                    "host_physical_memory_is_below_threshold": True,
                },
                "comparison_scope": queue.QUEUE_COMPARISON_SCOPE,
                "matched_h2_h3_full_objective_baseline_available": False,
                "campaigns": campaigns,
            }

            def authenticate(path, *, hydrophone, attempt_id, label):
                self.assertEqual((path, hydrophone, attempt_id), roots[label])
                return records[label]

            with (
                mock.patch.object(runner, "terminal_roots", return_value=roots),
                mock.patch.object(runner, "wait_for_h1", return_value=records["h1"]),
                mock.patch.object(
                    runner, "authenticate_terminal", side_effect=authenticate
                ) as terminal_auth,
            ):
                runner.verify_queue_completion(completion)
            self.assertEqual(
                [call.kwargs["label"] for call in terminal_auth.call_args_list],
                ["h2", "h3"],
            )

            mutations = {
                "case_count": lambda value: value.update(
                    authenticated_cases_per_hydrophone=9023
                ),
                "comparison_scope": lambda value: value.update(
                    comparison_scope="substituted"
                ),
                "baseline_available": lambda value: value.update(
                    matched_h2_h3_full_objective_baseline_available=True
                ),
                "host_policy": lambda value: value[
                    "single_worker_policy"
                ].update(host_physical_memory_is_below_threshold=False),
            }
            for label, mutation in mutations.items():
                with self.subTest(label=label):
                    tampered = copy.deepcopy(completion)
                    mutation(tampered)
                    with self.assertRaises(queue.QueueError):
                        runner.verify_queue_completion(tampered)


class ManifestBindingTests(unittest.TestCase):
    def make_bound_manifest(self, root: Path):
        trial_root = root / "execution-001"
        scaffold = root / "scaffold"
        scaffold.mkdir()
        cases = root / "cases-h2.toml"
        cases.write_text("hydrophone = 2\n", encoding="utf-8")
        spec = queue.CampaignSpec(
            tag="h2",
            hydrophone=2,
            attempt_id="DARIA-SIMP-NORMALIZED-ERROR-RED-H2-001",
            scaffold=scaffold,
            cases=cases,
            trial_root=trial_root,
        )
        campaign = spec.campaign
        snapshot = campaign / "source-snapshot"
        snapshot.mkdir(parents=True)
        (campaign / "campaign.toml").write_text("synthetic = true\n")

        candidate = snapshot / "candidate.jl"
        shutil.copy2(queue.SOURCE_ROOT / "harness" / "candidate.jl", candidate)
        harness_specs = {
            "campaign_worker": "run_campaign_worker.jl",
            "profile_runner": "run_profile.jl",
            "adapter": "receiver_adapter.jl",
            "cases": "cases.toml",
            "prepare_campaign": "prepare_campaign.py",
            "campaign_controller": "campaign_controller.py",
            "campaign_aggregate": "campaign_aggregate.py",
        }
        source_relatives = {
            "campaign_worker": "harness/run_campaign_worker.jl",
            "profile_runner": "harness/run_profile.jl",
            "adapter": "harness/receiver_adapter.jl",
            "cases": "generated/cases-h2.toml",
            "prepare_campaign": "harness/prepare_campaign.py",
            "campaign_controller": "harness/campaign_controller.py",
            "campaign_aggregate": "harness/campaign_aggregate.py",
        }
        harness = {}
        for name, filename in harness_specs.items():
            source = queue.SOURCE_ROOT / source_relatives[name]
            destination = snapshot / filename
            shutil.copy2(source, destination)
            harness[name] = str(destination)
            harness[name + "_sha256"] = digest(destination)

        gate_records = {}
        for name, gate_root, filename, fixed_count in (
            ("anchor", spec.anchor, "anchor-completion.toml", 1),
            ("screen", spec.screen, "screen-completion.toml", 5),
        ):
            gate_root.mkdir(parents=True)
            external = gate_root / "completion.toml"
            external.write_text(f"profile = {json.dumps(name)}\n")
            frozen = snapshot / filename
            shutil.copy2(external, frozen)
            record = {
                "original_path": str(external),
                "sha256": digest(external),
                "original_root": str(gate_root),
                "integrity_gate_passed": True,
                "old_daria_stage_performance_diagnostic_only": True,
                "authorization_basis": "synthetic authenticated gate",
                "fixed_case_count": fixed_count,
            }
            if name == "anchor":
                record["anchor_gate_passed"] = True
            else:
                record["campaign_launch_authorized"] = True
            gate_records[name] = record

        scaffold_record = {
            "path": str(scaffold.resolve()),
            "attempt_id": "REBECCA-FAST-FULL-RED-H2-CURVE-001",
            "campaign_toml_sha256": "1" * 64,
            "frozen_lock_sha256": "2" * 64,
            "reference_index_sha256": "3" * 64,
            "reference_receipt_sha256": "4" * 64,
        }
        manifest = {
            "schema_version": 1,
            "attempt_id": spec.attempt_id,
            "status": "prepared",
            "candidate": {
                "path": str(candidate),
                "sha256": queue.CANDIDATE_SHA256,
                "outer_updates": queue.SCHEDULE["outer_updates"],
                "time_limit_seconds": queue.SCHEDULE["time_limit"],
                "bit_kkt_tolerance": queue.SCHEDULE["bit_kkt_tolerance"],
                "bit_max_sweeps": queue.SCHEDULE["bit_max_sweeps"],
                "channel_kkt_tolerance": queue.SCHEDULE[
                    "channel_kkt_tolerance"
                ],
                "config": queue.CONFIG,
            },
            "scaffold": copy.deepcopy(scaffold_record),
            "anchor": {
                **gate_records["anchor"],
                "path": str(snapshot / "anchor-completion.toml"),
            },
            "screen": {
                **gate_records["screen"],
                "path": str(snapshot / "screen-completion.toml"),
            },
            "gate_scope": copy.deepcopy(queue.expected_gate_scope(2)),
            "harness": harness,
            "population": copy.deepcopy(queue.expected_population(2)),
            "execution": copy.deepcopy(queue.EXPECTED_EXECUTION),
            "full_performance_gate": copy.deepcopy(
                queue.EXPECTED_FULL_PERFORMANCE_GATE
            ),
        }
        return spec, manifest, scaffold_record, gate_records

    def verify_bound_manifest(
        self,
        root: Path,
        spec: queue.CampaignSpec,
        manifest: dict,
        scaffold_record: dict,
        gate_records: dict,
    ):
        runner = queue.QueueRunner(root / "state")
        manifest_path = spec.campaign / "campaign.toml"
        real_load = queue.load_toml

        def synthetic_load(path: Path):
            if path.resolve() == manifest_path.resolve():
                return manifest
            return real_load(path)

        def gate_result(_spec, profile):
            return gate_records["anchor" if profile == "anchor" else "screen"]

        with (
            mock.patch.object(queue, "CAMPAIGNS", (spec,)),
            mock.patch.object(queue, "load_toml", side_effect=synthetic_load),
            mock.patch.object(
                runner, "verify_scaffold_binding", return_value=scaffold_record
            ),
            mock.patch.object(runner, "verify_gate", side_effect=gate_result),
        ):
            return runner.verify_manifest(
                spec.campaign,
                hydrophone=spec.hydrophone,
                attempt_id=spec.attempt_id,
            )

    def test_exact_manifest_scaffold_gate_and_protocol_binding_passes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            values = self.make_bound_manifest(root)
            self.assertIs(self.verify_bound_manifest(root, *values), values[1])

    def test_manifest_substitution_and_protocol_tampering_are_rejected(self):
        mutations = {
            "scaffold": lambda spec, manifest: manifest["scaffold"].update(
                path="/substituted/scaffold"
            ),
            "population": lambda spec, manifest: manifest["population"].update(
                snr_db=manifest["population"]["snr_db"][:-1]
            ),
            "execution": lambda spec, manifest: manifest["execution"].update(
                crc_filters_ber=True
            ),
            "gate_scope": lambda spec, manifest: manifest["gate_scope"].update(
                anchor_and_screen_are_integrity_only=False
            ),
            "full_gate": lambda spec, manifest: manifest[
                "full_performance_gate"
            ].update(screen_pass_is_not_full_performance=False),
            "frozen_gate_path": lambda spec, manifest: manifest["anchor"].update(
                path=manifest["screen"]["path"]
            ),
            "external_gate_path": lambda spec, manifest: manifest[
                "anchor"
            ].update(original_path=str(spec.screen / "completion.toml")),
        }
        for label, mutation in mutations.items():
            with self.subTest(label=label), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                spec, manifest, scaffold_record, gate_records = (
                    self.make_bound_manifest(root)
                )
                mutation(spec, manifest)
                with self.assertRaises(queue.QueueError):
                    self.verify_bound_manifest(
                        root, spec, manifest, scaffold_record, gate_records
                    )

    def test_external_or_frozen_gate_mutation_after_freeze_is_rejected(self):
        for target in ("external", "frozen"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                spec, manifest, scaffold_record, gate_records = (
                    self.make_bound_manifest(root)
                )
                path = (
                    spec.anchor / "completion.toml"
                    if target == "external"
                    else spec.campaign
                    / "source-snapshot"
                    / "anchor-completion.toml"
                )
                path.write_text("tampered = true\n")
                with self.assertRaises(queue.QueueError):
                    self.verify_bound_manifest(
                        root, spec, manifest, scaffold_record, gate_records
                    )


class TerminalAuthenticationTests(unittest.TestCase):
    def make_terminal(self, root: Path, status: str) -> Path:
        campaign = root / "campaign"
        final = campaign / "aggregation" / "final"
        final.mkdir(parents=True)
        manifest = campaign / "campaign.toml"
        manifest.write_text(
            'schema_version = 1\nattempt_id = "TEST-001"\n'
            "[population]\nhydrophone = 2\n"
        )
        candidate_errors = 500_000 if status == "complete_passed" else 600_000
        performance_passed = (
            100 * candidate_errors
            <= 105 * queue.REGISTERED_OLD_TOTAL_ERRORS[2]
        )
        summary = {
            "schema_version": 1,
            "campaign": str(campaign.resolve()),
            "campaign_manifest_sha256": digest(manifest),
            "attempt_id": "TEST-001",
            "hydrophone": 2,
            "expected_cases": 9024,
            "atomic_cases": 9024,
            "scored_payloads": 9024,
            "missing_cases": 0,
            "invalid_cases": 0,
            "identity_failures": 0,
            "ineligible_cases": 0,
            "candidate_total_errors": candidate_errors,
            "old_total_errors": queue.REGISTERED_OLD_TOTAL_ERRORS[2],
            "cells": 192,
            "comparison_scope": queue.H23_COMPARISON_SCOPE,
            "matched_full_objective_baseline_available": False,
            "provisional_gate": queue.H23_PROVISIONAL_GATE,
            "gates": {
                "population_complete": True,
                "case_identity_match": True,
                "all_outputs_eligible": True,
                "integrity_complete": True,
                "candidate_total_errors_within_five_percent_of_old_daria":
                    performance_passed,
                "provisional_old_daria_only_gate_passed": performance_passed,
                "full_performance_gate_passed": performance_passed,
            },
        }
        self.assertEqual(performance_passed, status == "complete_passed")
        (final / "summary.json").write_text(json.dumps(summary) + "\n")
        for name in ("frames.csv", "cells.csv", "diagnostics.json"):
            (final / name).write_text(name + "\n")
        hashes = {
            name: digest(final / name)
            for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json")
        }
        (final / "completion.json").write_text(json.dumps({
            "schema_version": 1,
            "status": status,
            "artifact_sha256": hashes,
        }) + "\n")
        return campaign

    def mutate_summary(self, campaign: Path, mutate) -> None:
        final = campaign / "aggregation" / "final"
        summary_path = final / "summary.json"
        summary = json.loads(summary_path.read_text())
        mutate(summary)
        summary_path.write_text(json.dumps(summary) + "\n")
        completion_path = final / "completion.json"
        completion = json.loads(completion_path.read_text())
        completion["artifact_sha256"]["summary.json"] = digest(summary_path)
        completion_path.write_text(json.dumps(completion) + "\n")

    def test_complete_failed_is_terminal_when_population_is_authenticated(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.make_terminal(Path(temporary), "complete_failed")
            runner = queue.QueueRunner(Path(temporary) / "state")
            record = runner.verify_aggregation(
                campaign, "TEST-001", hydrophone=2
            )
            self.assertEqual(record.status, "complete_failed")

    def test_changed_terminal_artifact_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.make_terminal(Path(temporary), "complete_passed")
            (campaign / "aggregation" / "final" / "frames.csv").write_text("changed\n")
            runner = queue.QueueRunner(Path(temporary) / "state")
            with self.assertRaises(queue.QueueError):
                runner.verify_aggregation(campaign, "TEST-001", hydrophone=2)

    def test_ineligible_cell_hydrophone_and_manifest_tampering_are_rejected(self):
        mutations = {
            "ineligible": lambda summary: summary.update(ineligible_cases=1),
            "eligibility_gate": lambda summary: summary["gates"].update(
                all_outputs_eligible=False
            ),
            "cell_count": lambda summary: summary.update(cells=191),
            "hydrophone": lambda summary: summary.update(hydrophone=3),
            "manifest_digest": lambda summary: summary.update(
                campaign_manifest_sha256="0" * 64
            ),
        }
        for label, mutation in mutations.items():
            with self.subTest(label=label), tempfile.TemporaryDirectory() as temporary:
                campaign = self.make_terminal(Path(temporary), "complete_failed")
                self.mutate_summary(campaign, mutation)
                runner = queue.QueueRunner(Path(temporary) / "state")
                with self.assertRaises(queue.QueueError):
                    runner.verify_aggregation(
                        campaign, "TEST-001", hydrophone=2
                    )

    def test_integrity_failed_status_cannot_advance(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.make_terminal(Path(temporary), "complete_failed")
            completion_path = campaign / "aggregation" / "final" / "completion.json"
            completion = json.loads(completion_path.read_text())
            completion["status"] = "integrity_failed"
            completion_path.write_text(json.dumps(completion) + "\n")
            runner = queue.QueueRunner(Path(temporary) / "state")
            with self.assertRaises(queue.QueueError):
                runner.verify_aggregation(campaign, "TEST-001", hydrophone=2)


if __name__ == "__main__":
    unittest.main()
