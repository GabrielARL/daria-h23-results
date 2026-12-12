"""Pure-Python supervisor tests; no Julia or production lock is touched."""
import dataclasses
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("s2_log_controller", ROOT / "s2_log_controller.py")
CONTROLLER = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = CONTROLLER
SPEC.loader.exec_module(CONTROLLER)


class ControllerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.runner = self.root / "runner"
        self.runner.mkdir()
        for name in ("run_julia.sh", "s2_log_campaign.jl"):
            (self.runner / name).write_text("synthetic source\n")
        self.config = CONTROLLER.Configuration(
            hydrophone=1, output=self.root / "output", source_commit="a" * 40,
            runner_dir=self.runner, numerical_lock=self.root / "numerical.lock",
            poll_seconds=0.01, stop_grace_seconds=0.2)

    def document(self, path, values):
        path.write_text("\n".join(
            f'{key} = {json.dumps(value)}' for key, value in values.items()) + "\n")

    def progress(self, config=None, **changes):
        config = config or self.config
        config.output.mkdir(exist_ok=True)
        values = dict(completed_cases=7, total_cases=config.total_cases,
                      hydrophone=config.hydrophone, source_commit=config.source_commit,
                      status="running", population_complete=False,
                      current_case=CONTROLLER.canonical_population(config.hydrophone)[
                          config.case_start - 1],
                      **CONTROLLER.range_identity(config))
        values.update(changes)
        self.document(config.output / "progress.toml", values)

    def completion(self, summary_changes=None, run_changes=None, config=None, **changes):
        config = config or self.config
        config.output.mkdir(exist_ok=True)
        registered = dict(receiver="s2-log", source_commit=config.source_commit,
                          hydrophone=config.hydrophone, total_cases=config.total_cases,
                          population_complete=False, **CONTROLLER.range_identity(config),
                          case_ids=CONTROLLER.canonical_population(config.hydrophone)[
                              config.case_start - 1:config.case_end])
        registered.update(run_changes or {})
        self.document(config.output / "run.toml", registered)
        values = dict(status="complete", completed_cases=config.total_cases,
                      total_cases=config.total_cases, hydrophone=config.hydrophone,
                      source_commit=config.source_commit,
                      population_complete=config.scope == "population",
                      **CONTROLLER.range_identity(config),
                      run_sha256=CONTROLLER.sha256(config.output / "run.toml"))
        summary = values | (summary_changes or {})
        self.document(config.output / "summary.toml", summary)
        values["summary_sha256"] = CONTROLLER.sha256(config.output / "summary.toml")
        values.update(changes)
        self.document(config.output / "completion.toml", values)

    def fake_command(self, code):
        return ["/usr/bin/flock", "-n", "--no-fork", str(self.config.numerical_lock),
                sys.executable, "-c", code]

    def run_fake(self, code, config=None):
        with patch.object(CONTROLLER, "worker_command", return_value=self.fake_command(code)):
            result = CONTROLLER.supervise(config or self.config)
        state = json.loads((self.config.output / "status.json").read_text())
        return result, state

    def test_full_case_count_and_command(self):
        self.assertEqual(CONTROLLER.TOTAL_CASES, 9024)
        self.assertEqual(self.config.total_cases, 9024)
        self.assertEqual(self.config.scope, "population")
        command = CONTROLLER.worker_command(self.config)
        self.assertEqual(command[:5], ["/usr/bin/flock", "-n", "--no-fork",
                                      str(self.config.numerical_lock), "bash"])
        self.assertEqual(command[-2:], ["--source-commit", "a" * 40])
        # The frozen d6 worker uses its full-population defaults and rejects
        # the newer explicit range flags.
        self.assertNotIn("--case-start", command)
        self.assertNotIn("--case-end", command)
        partial = dataclasses.replace(self.config, max_new_cases=2)
        self.assertEqual(CONTROLLER.worker_command(partial)[-2:], ["--max-new-cases", "2"])

    def test_canonical_populations_and_hash(self):
        for hydrophone in (1, 2, 3):
            ids = CONTROLLER.canonical_population(hydrophone)
            self.assertEqual(len(ids), 9024)
            self.assertEqual(len(set(ids)), 9024)
            self.assertEqual(ids[0], f"p025-snr00-red1-h{hydrophone}-f01")
            self.assertEqual(ids[-1], f"p15-snr30-red4-h{hydrophone}-f47")
        self.assertEqual(CONTROLLER.canonical_population_sha256(3),
                         "a7186a94bb45a775e377fc863125764347b42accdd218ffb520d638b99dded21")
        with self.assertRaises(ValueError):
            CONTROLLER.canonical_population(4)

    def test_inclusive_range_boundaries_and_tail_command(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001, case_end=9024)
        tail.validate()
        self.assertEqual(tail.total_cases, 3024)
        self.assertNotEqual(tail.total_cases, 3034)
        self.assertEqual(tail.scope, "case_range")
        ids = CONTROLLER.canonical_population(3)
        self.assertEqual(ids[tail.case_start - 1], "p05-snr30-red4-h3-f32")
        self.assertEqual(ids[tail.case_end - 1], "p15-snr30-red4-h3-f47")
        command = CONTROLLER.worker_command(tail)
        self.assertEqual(command[-6:-2], ["--case-start", "6001", "--case-end", "9024"])
        for position in (1, 9024):
            single = dataclasses.replace(self.config, case_start=position, case_end=position)
            single.validate()
            self.assertEqual(single.total_cases, 1)
            self.assertEqual(single.scope, "case_range")

    def test_range_plan_pins_bounds_hash_and_scope(self):
        self.config.output.mkdir()
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        plan = CONTROLLER.prepare_plan(tail)
        self.assertEqual(plan["total_cases"], 3024)
        self.assertEqual(plan["population_total_cases"], 9024)
        self.assertEqual((plan["case_start"], plan["case_end"]), (6001, 9024))
        self.assertEqual(plan["scope"], "case_range")
        self.assertIs(plan["population_complete"], False)
        self.assertEqual(plan["canonical_population_sha256"],
                         CONTROLLER.canonical_population_sha256(3))
        same_count_other_bounds = dataclasses.replace(tail, case_start=6000, case_end=9023)
        self.assertEqual(same_count_other_bounds.total_cases, 3024)
        with self.assertRaisesRegex(ValueError, "drift"):
            CONTROLLER.prepare_plan(same_count_other_bounds)

    def test_configuration_rejects_relative_and_invalid_identity(self):
        for config in (dataclasses.replace(self.config, output=Path("relative")),
                       dataclasses.replace(self.config, source_commit="short"),
                       dataclasses.replace(self.config, hydrophone=4),
                       dataclasses.replace(self.config, max_new_cases=0),
                       dataclasses.replace(self.config, case_start=0),
                       dataclasses.replace(self.config, case_end=9025),
                       dataclasses.replace(self.config, case_start=6001, case_end=6000),
                       dataclasses.replace(self.config, case_start=True),
                       dataclasses.replace(self.config, case_end=9024.0)):
            with self.assertRaises(ValueError):
                config.validate()

    def test_atomic_receipt_replacement(self):
        path = self.root / "receipt.json"
        CONTROLLER.atomic_json(path, {"complete": False})
        CONTROLLER.atomic_json(path, {"complete": True})
        self.assertEqual(json.loads(path.read_text()), {"complete": True})
        self.assertEqual(list(self.root.glob(".receipt.json.*")), [])

    def test_plan_is_immutable_and_pins_worker_source(self):
        self.config.output.mkdir()
        original = CONTROLLER.prepare_plan(self.config)
        self.assertEqual(original, CONTROLLER.prepare_plan(self.config))
        (self.runner / "s2_log_campaign.jl").write_text("changed source\n")
        with self.assertRaisesRegex(ValueError, "drift"):
            CONTROLLER.prepare_plan(self.config)
        saved = json.loads((self.config.output / "controller_plan.json").read_text())
        self.assertEqual(saved, original)

    def test_progress_rejects_foreign_identity_and_bad_counts(self):
        for changes in ({"completed_cases": 9025}, {"hydrophone": 2},
                        {"completed_cases": True}):
            self.progress(**changes)
            with self.assertRaises(ValueError):
                CONTROLLER.read_progress(self.config)
        self.progress()
        self.assertEqual(CONTROLLER.read_progress(self.config)["completed_cases"], 7)

    def test_progress_retries_transient_replacement_window(self):
        self.progress()
        path = self.config.output / "progress.toml"
        real_open = Path.open
        calls = {"count": 0}

        def flaky_open(candidate, *args, **kwargs):
            if candidate == path and calls["count"] == 0:
                calls["count"] += 1
                raise FileNotFoundError(path)
            return real_open(candidate, *args, **kwargs)

        with patch.object(CONTROLLER.Path, "open", new=flaky_open):
            progress = CONTROLLER.read_progress(self.config)
        self.assertEqual(progress["completed_cases"], 7)
        self.assertEqual(calls["count"], 1)

    def test_range_progress_checks_selected_count_and_identity(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        self.progress(tail, completed_cases=2)
        self.assertEqual(CONTROLLER.read_progress(tail)["total_cases"], 3024)
        for change in ({"total_cases": 9024}, {"total_cases": 3034},
                       {"completed_cases": 3025}, {"case_start": 6000},
                       {"case_end": 9023}, {"scope": "population"},
                       {"population_total_cases": 3024},
                       {"canonical_population_sha256": "0" * 64},
                       {"population_complete": True}, {"hydrophone": 2},
                       {"source_commit": "b" * 40}, {"case_start": True},
                       {"current_case": "p05-snr30-red4-h3-f31"},
                       {"current_case": "p025-snr00-red1-h3-f01"},
                       {"current_case": "p15-snr30-red4-h2-f47"},
                       {"current_case": 0}):
            self.progress(tail, **change)
            with self.assertRaises(ValueError, msg=str(change)):
                CONTROLLER.read_progress(tail)
        self.progress(tail, completed_cases=3024, status="complete")
        self.assertIs(CONTROLLER.read_progress(tail)["population_complete"], False)

    def test_population_progress_completion_flag_requires_terminal_full_count(self):
        self.progress(completed_cases=9024, status="complete", population_complete=True)
        self.assertIs(CONTROLLER.read_progress(self.config)["population_complete"], True)
        for change in ({"completed_cases": 9023, "status": "complete"},
                       {"completed_cases": 9024, "status": "running",
                        "population_complete": True},
                       {"completed_cases": 9024, "status": "complete",
                        "population_complete": False}):
            self.progress(**change)
            with self.assertRaises(ValueError):
                CONTROLLER.read_progress(self.config)

    def test_completion_checks_identity_count_and_run_hash(self):
        self.completion()
        self.assertEqual(CONTROLLER.verify_completion(self.config)["completed_cases"], 9024)
        for change in ({"source_commit": "b" * 40}, {"hydrophone": 2},
                       {"completed_cases": 9023}, {"run_sha256": "0" * 64}):
            self.completion(**change)
            with self.assertRaises(ValueError):
                CONTROLLER.verify_completion(self.config)
        self.completion()
        (self.config.output / "run.toml").write_text("changed run receipt\n")
        with self.assertRaisesRegex(ValueError, "hash mismatch"):
            CONTROLLER.verify_completion(self.config)

    def test_success_requires_verified_completion_and_preserves_launch(self):
        self.completion()
        result, state = self.run_fake("pass")
        self.assertEqual((result, state["status"]), (0, "complete"))
        self.assertEqual(state["completed_cases"], 9024)
        self.assertEqual(state["automatic_retries"], 0)
        self.assertEqual(len(list((self.config.output / "controller_launches").glob("*.json"))), 1)
        self.assertEqual(json.loads((self.config.output / "controller_launch.json").read_text()), state)

    def test_completion_rejects_missing_summary(self):
        self.completion()
        (self.config.output / "summary.toml").unlink()
        with self.assertRaises(FileNotFoundError):
            CONTROLLER.verify_completion(self.config)

    def test_completion_rejects_corrupt_summary(self):
        self.completion()
        (self.config.output / "summary.toml").write_text("corrupted summary\n")
        with self.assertRaisesRegex(ValueError, "summary hash mismatch"):
            CONTROLLER.verify_completion(self.config)

    def test_completion_rejects_foreign_or_incomplete_summary(self):
        for change in ({"status": "paused"}, {"completed_cases": 9023},
                       {"total_cases": 1}, {"hydrophone": 2},
                       {"source_commit": "b" * 40}, {"run_sha256": "0" * 64}):
            self.completion(summary_changes=change)
            with self.assertRaisesRegex(ValueError, "summary has wrong"):
                CONTROLLER.verify_completion(self.config)

    def test_range_completion_is_not_full_population_completion(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        self.completion(config=tail)
        complete = CONTROLLER.verify_completion(tail)
        self.assertEqual(complete["completed_cases"], 3024)
        self.assertEqual(complete["population_total_cases"], 9024)
        self.assertEqual(complete["scope"], "case_range")
        self.assertIs(complete["population_complete"], False)
        for change in ({"completed_cases": 3034}, {"total_cases": 9024},
                       {"case_start": 1}, {"case_end": 9023},
                       {"scope": "population"}, {"population_complete": True},
                       {"population_total_cases": 3024},
                       {"canonical_population_sha256": "0" * 64}):
            self.completion(config=tail, **change)
            with self.assertRaises(ValueError, msg=str(change)):
                CONTROLLER.verify_completion(tail)

    def test_completion_checks_registered_bounds_even_when_hash_matches(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        for change in ({"case_start": 6000}, {"case_end": 9023},
                       {"hydrophone": 2}, {"source_commit": "b" * 40},
                       {"total_cases": 3034}, {"scope": "population"},
                       {"population_total_cases": 3024}, {"population_complete": True},
                       {"canonical_population_sha256": "0" * 64},
                       {"case_ids": CONTROLLER.canonical_population(3)[5999:9023]}):
            self.completion(config=tail, run_changes=change)
            with self.assertRaisesRegex(ValueError, "registered run", msg=str(change)):
                CONTROLLER.verify_completion(tail)

    def test_range_summary_rejects_scope_and_hash_drift(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        for change in ({"case_start": 6000}, {"case_end": 9023},
                       {"scope": "population"}, {"population_complete": True},
                       {"canonical_population_sha256": "0" * 64},
                       {"population_total_cases": 3024}):
            self.completion(config=tail, summary_changes=change)
            with self.assertRaisesRegex(ValueError, "summary has wrong"):
                CONTROLLER.verify_completion(tail)

    def test_range_supervisor_reports_only_selected_completion(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001)
        self.completion(config=tail)
        result, state = self.run_fake("pass", tail)
        self.assertEqual((result, state["status"], state["completed_cases"]),
                         (0, "complete", 3024))
        self.assertEqual(state["total_cases"], 3024)
        self.assertEqual(state["population_total_cases"], 9024)
        self.assertEqual((state["case_start"], state["case_end"]), (6001, 9024))
        self.assertEqual(state["scope"], "case_range")
        self.assertIs(state["population_complete"], False)

    def test_range_partial_limit_remains_paused_and_not_population_complete(self):
        tail = dataclasses.replace(self.config, hydrophone=3, case_start=6001, max_new_cases=2)
        self.progress(tail, completed_cases=2, status="paused")
        result, state = self.run_fake("pass", tail)
        self.assertEqual((result, state["status"], state["completed_cases"]),
                         (0, "paused", 2))
        self.assertEqual(state["total_cases"], 3024)
        self.assertIs(state["population_complete"], False)

    def test_zero_exit_without_completion_fails(self):
        result, state = self.run_fake("pass")
        self.assertEqual((result, state["status"]), (1, "failed"))
        self.assertIn("completion validation failed", state["reason"])

    def test_worker_failure_is_not_retried(self):
        marker = self.root / "calls"
        code = f"from pathlib import Path; p=Path({str(marker)!r}); p.write_text('one'); raise SystemExit(7)"
        result, state = self.run_fake(code)
        self.assertEqual((result, state["status"], state["worker_exit_code"]), (1, "failed", 7))
        self.assertEqual(marker.read_text(), "one")
        self.assertEqual(len(list((self.config.output / "controller_launches").glob("*.json"))), 1)

    def test_controller_lock_blocks_second_owner(self):
        self.config.output.mkdir()
        with (self.config.output / "controller.lock").open("a+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaisesRegex(RuntimeError, "another controller"):
                CONTROLLER.supervise(self.config)
        self.assertFalse((self.config.output / "controller_launch.json").exists())

    def test_numerical_lock_failure_is_terminal(self):
        with self.config.numerical_lock.open("a+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result, state = self.run_fake("pass")
        self.assertEqual((result, state["status"]), (1, "failed"))
        self.assertNotEqual(state["worker_exit_code"], 0)

    def test_stop_present_means_no_child_and_preserves_stop(self):
        self.config.output.mkdir()
        (self.config.output / "STOP").write_text("operator pause\n")
        with patch.object(CONTROLLER.subprocess, "Popen") as popen:
            result = CONTROLLER.supervise(self.config)
        popen.assert_not_called()
        state = json.loads((self.config.output / "status.json").read_text())
        self.assertEqual((result, state["status"]), (0, "paused"))
        self.assertTrue((self.config.output / "STOP").exists())

    def test_worker_stop_is_forwarded_and_reaped(self):
        code = ("from pathlib import Path; import time; "
                f"Path({str(self.config.output / 'STOP')!r}).write_text('pause'); time.sleep(20)")
        result, state = self.run_fake(code)
        self.assertEqual((result, state["status"]), (0, "paused"))
        with self.assertRaises(ProcessLookupError):
            os.kill(state["worker_pid"], 0)

    def test_explicit_partial_is_paused_not_complete(self):
        config = dataclasses.replace(self.config, max_new_cases=2)
        self.progress(config, completed_cases=2, status="paused")
        result, state = self.run_fake("pass", config)
        self.assertEqual((result, state["status"], state["completed_cases"]), (0, "paused", 2))

    def test_invalid_progress_stops_worker_and_fails(self):
        code = ("from pathlib import Path; import time; "
                f"Path({str(self.config.output / 'progress.toml')!r}).write_text("
                "'completed_cases = 1\\ntotal_cases = 8\\n'); time.sleep(20)")
        result, state = self.run_fake(code)
        self.assertEqual((result, state["status"]), (1, "failed"))
        self.assertIn("invalid worker progress", state["reason"])

    def test_partial_limit_does_not_hide_a_foreign_completion(self):
        self.completion(source_commit="b" * 40)
        config = dataclasses.replace(self.config, max_new_cases=2)
        result, state = self.run_fake("pass", config)
        self.assertEqual((result, state["status"]), (1, "failed"))
        self.assertIn("wrong source_commit", state["reason"])

    def test_signal_is_forwarded_reaped_and_recorded(self):
        code = ("import os, signal, time; "
                f"os.kill({os.getpid()}, signal.SIGTERM); time.sleep(20)")
        result, state = self.run_fake(code)
        self.assertEqual((result, state["status"], state["reason"]),
                         (128 + 15, "interrupted", "SIGTERM"))
        with self.assertRaises(ProcessLookupError):
            os.kill(state["worker_pid"], 0)


if __name__ == "__main__":
    unittest.main()
