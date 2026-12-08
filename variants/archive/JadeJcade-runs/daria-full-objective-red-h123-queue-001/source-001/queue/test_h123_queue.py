from __future__ import annotations

import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import run_h123_queue as queue


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class AtomicEvidenceTests(unittest.TestCase):
    def test_atomic_state_and_append_only_events(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            queue.atomic_json(root / "state.json", {"value": 1})
            queue.atomic_json(root / "state.json", {"value": 2})
            self.assertEqual(json.loads((root / "state.json").read_text()), {"value": 2})
            queue.append_json_event(root / "events.jsonl", {"event": "a"})
            queue.append_json_event(root / "events.jsonl", {"event": "b"})
            self.assertEqual(
                [json.loads(line)["event"] for line in (root / "events.jsonl").read_text().splitlines()],
                ["a", "b"],
            )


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
