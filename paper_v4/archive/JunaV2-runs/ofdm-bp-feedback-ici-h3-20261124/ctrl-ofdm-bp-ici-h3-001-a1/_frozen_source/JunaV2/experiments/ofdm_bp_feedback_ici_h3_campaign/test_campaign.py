#!/usr/bin/env python3
"""Contract tests for the all-fresh IRIS-BP H3 campaign harness."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import campaign
import validate_campaign
import validate_job


class CampaignPlanTests(unittest.TestCase):
    def test_plan_has_exact_matrix(self):
        plan = campaign.build_plan()
        self.assertEqual(plan["matrix"]["curve_jobs"], 12)
        self.assertEqual(plan["matrix"]["snr_cells"], 192)
        self.assertEqual(plan["matrix"]["logical_contexts"], 9_024)
        self.assertEqual(plan["matrix"]["fresh_contexts"], 9_024)
        self.assertEqual(plan["matrix"]["imported_contexts"], 0)
        self.assertEqual(plan["matrix"]["logical_receiver_rows"], 27_072)
        self.assertEqual(plan["matrix"]["fresh_receiver_rows"], 27_072)
        self.assertEqual(plan["matrix"]["imported_receiver_rows"], 0)
        self.assertEqual(plan["matrix"]["aggregate_rows"], 576)
        self.assertEqual(plan["matrix"]["hydrophones"], [3])
        self.assertEqual(plan["reuse"]["imported_contexts"], 0)

    def test_execution_order_prioritizes_p05(self):
        jobs = campaign.build_plan()["jobs"]
        self.assertEqual([job["pilot_id"] for job in jobs[:4]], ["p05"] * 4)
        self.assertEqual([job["capture"] for job in jobs[:4]], [1, 2, 3, 4])
        self.assertEqual([job["pilot_id"] for job in jobs[4:8]], ["p15"] * 4)
        self.assertEqual([job["pilot_id"] for job in jobs[8:]], ["p025"] * 4)

    def test_every_curve_has_full_fresh_selector(self):
        for pilot_id in campaign.PILOT_IDS:
            for capture in campaign.CAPTURES:
                snrs = campaign.planned_snrs(pilot_id, capture)
                self.assertEqual(snrs, list(campaign.SNRS))
                self.assertEqual(validate_job.planned_snrs(pilot_id, capture), snrs)

    def test_every_job_is_hydrophone_3_and_all_fresh(self):
        for job in campaign.build_plan()["jobs"]:
            self.assertEqual(job["hydrophone"], 3)
            self.assertTrue(job["job_id"].endswith("-h3"))
            self.assertEqual(job["snr_db"], list(campaign.SNRS))
            self.assertEqual(job["expected"], {
                "contexts": 752,
                "frame_rows": 2_256,
                "paired_rows": 752,
                "aggregate_rows": 48,
            })

    def test_plan_digest_rejects_mutation(self):
        plan = campaign.build_plan()
        campaign.verify_plan(plan)
        changed = json.loads(json.dumps(plan))
        changed["matrix"]["fresh_contexts"] += 1
        with self.assertRaises(campaign.ContractError):
            campaign.verify_plan(changed)

    def test_expected_context_key_count(self):
        self.assertEqual(len(validate_campaign.expected_context_keys()), 9_024)


class SourceLockTests(unittest.TestCase):
    def test_source_lock_authenticates_relative_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source.txt"
            source.write_text("frozen\n", encoding="utf-8")
            lock = root / "SOURCE_SHA256SUMS"
            lock.write_text(f"{campaign.sha256_file(source)}  source.txt\n", encoding="utf-8")
            evidence = campaign.verify_checksum_manifest(root, lock)
            self.assertEqual(evidence["entries"], 1)
            self.assertEqual(evidence["sha256"], campaign.sha256_file(lock))

    def test_source_lock_rejects_changed_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source.txt"
            source.write_text("before\n", encoding="utf-8")
            lock = root / "SOURCE_SHA256SUMS"
            lock.write_text(f"{campaign.sha256_file(source)}  source.txt\n", encoding="utf-8")
            source.write_text("after\n", encoding="utf-8")
            with self.assertRaises(campaign.ContractError):
                campaign.verify_checksum_manifest(root, lock)

    def test_source_lock_rejects_traversal(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            lock = root / "SOURCE_SHA256SUMS"
            lock.write_text(f"{'0' * 64}  ../outside\n", encoding="utf-8")
            with self.assertRaises(campaign.ContractError):
                campaign.verify_checksum_manifest(root, lock)


class NormalizationTests(unittest.TestCase):
    def test_fresh_pair_identity_is_preserved(self):
        row = {
            "pilot_id": "p15", "capture": "3", "hydrophone": "3",
            "snr_db": "16.0", "frame": "1",
            "all_sample_hashes_match": "true",
        }
        normalized = validate_campaign.normalize_pair(
            row, "fresh_curve_execution", "n1024-p15-red3-h3"
        )
        self.assertEqual(normalized["pilot_id"], "p15")
        self.assertEqual(normalized["hydrophone"], "3")
        self.assertEqual(normalized["acquired"], "true")
        self.assertEqual(normalized["source_job_id"], "n1024-p15-red3-h3")

    def test_missing_pair_identity_is_not_silently_defaulted(self):
        normalized = validate_campaign.normalize_pair(
            {"capture": "1", "hydrophone": "3"},
            "fresh_curve_execution", "n1024-p05-red1-h3"
        )
        self.assertEqual(normalized["pilot_id"], "")


if __name__ == "__main__":
    unittest.main()
