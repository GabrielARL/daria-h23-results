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

    def completion(self, summary_changes=None, **changes):
        self.config.output.mkdir(exist_ok=True)
        (self.config.output / "run.toml").write_text('receiver = "s2-log"\n')
        values = dict(status="complete", completed_cases=9024, total_cases=9024,
                      hydrophone=1, source_commit="a" * 40,
                      run_sha256=CONTROLLER.sha256(self.config.output / "run.toml"))
        summary = values | (summary_changes or {})
        (self.config.output / "summary.toml").write_text("\n".join(
            f'{key} = {json.dumps(value)}' for key, value in summary.items()) + "\n")
        values["summary_sha256"] = CONTROLLER.sha256(self.config.output / "summary.toml")
        values.update(changes)
        (self.config.output / "completion.toml").write_text("\n".join(
            f'{key} = {json.dumps(value)}' for key, value in values.items()) + "\n")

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
        command = CONTROLLER.worker_command(self.config)
        self.assertEqual(command[:5], ["/usr/bin/flock", "-n", "--no-fork",
                                      str(self.config.numerical_lock), "bash"])
        self.assertEqual(command[-2:], ["--source-commit", "a" * 40])
        partial = dataclasses.replace(self.config, max_new_cases=2)
        self.assertEqual(CONTROLLER.worker_command(partial)[-2:], ["--max-new-cases", "2"])

    def test_configuration_rejects_relative_and_invalid_identity(self):
        for config in (dataclasses.replace(self.config, output=Path("relative")),
                       dataclasses.replace(self.config, source_commit="short"),
                       dataclasses.replace(self.config, hydrophone=4),
                       dataclasses.replace(self.config, max_new_cases=0)):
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
        self.config.output.mkdir()
        path = self.config.output / "progress.toml"
        for body in ('completed_cases = 9025\ntotal_cases = 9024\n',
                     'completed_cases = 0\ntotal_cases = 9024\nhydrophone = 2\n',
                     'completed_cases = true\ntotal_cases = 9024\n'):
            path.write_text(body)
            with self.assertRaises(ValueError):
                CONTROLLER.read_progress(self.config)
        path.write_text('completed_cases = 7\ntotal_cases = 9024\ncurrent_case = "test"\n')
        self.assertEqual(CONTROLLER.read_progress(self.config)["completed_cases"], 7)

    def test_progress_retries_transient_replacement_window(self):
        self.config.output.mkdir()
        path = self.config.output / "progress.toml"
        path.write_text('completed_cases = 7\ntotal_cases = 9024\n')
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
        code = ("from pathlib import Path; "
                f"Path({str(self.config.output / 'progress.toml')!r}).write_text("
                "'completed_cases = 2\\ntotal_cases = 9024\\nstatus = \\\"paused\\\"\\n')")
        result, state = self.run_fake(code, config)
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
