from __future__ import annotations

import hashlib
import json
from pathlib import Path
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
            runner = queue.QueueRunner(root / "state")
            active = mock.Mock(stdout="active\n")
            with (
                mock.patch.object(queue, "H1_ROOT", h1_root),
                mock.patch.object(queue, "systemctl", return_value=active),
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


class TerminalAuthenticationTests(unittest.TestCase):
    def make_terminal(self, root: Path, status: str) -> Path:
        campaign = root / "campaign"
        final = campaign / "aggregation" / "final"
        final.mkdir(parents=True)
        summary = {
            "attempt_id": "TEST-001",
            "expected_cases": 9024,
            "atomic_cases": 9024,
            "scored_payloads": 9024,
            "missing_cases": 0,
            "invalid_cases": 0,
            "identity_failures": 0,
            "gates": {
                "population_complete": True,
                "full_performance_gate_passed": status == "complete_passed",
            },
        }
        (final / "summary.json").write_text(json.dumps(summary) + "\n")
        for name in ("frames.csv", "cells.csv", "diagnostics.json"):
            (final / name).write_text(name + "\n")
        hashes = {
            name: digest(final / name)
            for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json")
        }
        (final / "completion.json").write_text(json.dumps({
            "status": status,
            "artifact_sha256": hashes,
        }) + "\n")
        return campaign

    def test_complete_failed_is_terminal_when_population_is_authenticated(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.make_terminal(Path(temporary), "complete_failed")
            runner = queue.QueueRunner(Path(temporary) / "state")
            record = runner.verify_aggregation(campaign, "TEST-001")
            self.assertEqual(record.status, "complete_failed")

    def test_changed_terminal_artifact_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.make_terminal(Path(temporary), "complete_passed")
            (campaign / "aggregation" / "final" / "frames.csv").write_text("changed\n")
            runner = queue.QueueRunner(Path(temporary) / "state")
            with self.assertRaises(queue.QueueError):
                runner.verify_aggregation(campaign, "TEST-001")


if __name__ == "__main__":
    unittest.main()
