#!/usr/bin/env python3

from pathlib import Path
import tempfile
import unittest

import run_queue as queue


def spec(tag: str, root: Path, hydrophone: int) -> queue.CampaignSpec:
    return queue.CampaignSpec(
        tag=tag,
        root=root,
        hydrophone=hydrophone,
        attempt_id=f"attempt-{tag}",
        reference_index_sha256="0" * 64,
    )


class SequenceRunner(queue.QueueRunner):
    def __init__(self, campaigns, state_root, fail_on=""):
        super().__init__(campaigns, state_root)
        self.calls = []
        self.fail_on = fail_on

    def run_one(self, campaign):
        self.calls.append(campaign.tag)
        if campaign.tag == self.fail_on:
            raise queue.QueueError("scientific", f"{campaign.tag} failed")
        return campaign.tag * 32


class QueueTests(unittest.TestCase):
    def test_h2_must_complete_before_h3(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            campaigns = (spec("h2", root / "h2", 2), spec("h3", root / "h3", 3))
            runner = SequenceRunner(campaigns, root / "state")
            self.assertEqual(runner.execute(acquire_lock=False, install_signals=False), 0)
            self.assertEqual(runner.calls, ["h2", "h3"])
            receipt = queue.load_toml(root / "state" / "queue_completion.toml")
            self.assertEqual(receipt["status"], "complete")
            self.assertEqual(receipt["sequential_order"], "h2_then_h3")

    def test_h2_failure_blocks_h3_and_writes_nonretry_receipt(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            campaigns = (spec("h2", root / "h2", 2), spec("h3", root / "h3", 3))
            runner = SequenceRunner(campaigns, root / "state", fail_on="h2")
            self.assertEqual(runner.execute(acquire_lock=False, install_signals=False), 2)
            self.assertEqual(runner.calls, ["h2"])
            receipt = queue.load_toml(root / "state" / "queue_failure.toml")
            self.assertEqual(receipt["failure_kind"], "scientific")
            self.assertFalse(receipt["automatic_retry_authorized"])

    def test_existing_failure_receipt_blocks_all_work(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            state = root / "state"
            queue.atomic_text(state / "queue_failure.toml", 'status = "failed"\n')
            campaigns = (spec("h2", root / "h2", 2), spec("h3", root / "h3", 3))
            runner = SequenceRunner(campaigns, state)
            self.assertEqual(runner.execute(acquire_lock=False, install_signals=False), 2)
            self.assertEqual(runner.calls, [])

    def test_atomic_event_file_remains_parseable_as_lines(self):
        with tempfile.TemporaryDirectory() as temporary:
            runner = queue.QueueRunner((), Path(temporary))
            runner.event("first", value=1)
            runner.event("second", value=2)
            lines = runner.event_path.read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(lines), 2)
            self.assertIn(" first ", f" {lines[0]} ")
            self.assertIn(" second ", f" {lines[1]} ")

    def test_unknown_completion_status_is_integrity_failure(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            campaign_spec = spec("h2", root, 2)
            queue.atomic_text(root / "campaign_completion.toml", 'status = "mystery"\n')
            runner = queue.QueueRunner((campaign_spec,), root / "state")
            campaign = {
                "population": {"expected_cases": 9024, "expected_cells": 192},
                "provenance": {"frozen_lock_sha256": "f" * 64},
            }
            files = runner.campaign_files(campaign_spec)
            with self.assertRaises(queue.QueueError) as context:
                runner.completion_status(campaign_spec, campaign, files)
            self.assertEqual(context.exception.kind, "integrity")


if __name__ == "__main__":
    unittest.main()
