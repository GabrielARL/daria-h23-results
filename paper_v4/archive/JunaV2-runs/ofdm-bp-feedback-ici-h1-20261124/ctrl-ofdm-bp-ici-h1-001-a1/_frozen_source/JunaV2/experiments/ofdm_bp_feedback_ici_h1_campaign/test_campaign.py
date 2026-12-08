#!/usr/bin/env python3
"""Contract tests for the IRIS-BP H1 campaign harness."""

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
        self.assertEqual(plan["matrix"]["fresh_contexts"], 8_930)
        self.assertEqual(plan["matrix"]["imported_contexts"], 94)
        self.assertEqual(plan["matrix"]["logical_receiver_rows"], 27_072)
        self.assertEqual(plan["matrix"]["aggregate_rows"], 576)

    def test_execution_order_prioritizes_p05(self):
        jobs = campaign.build_plan()["jobs"]
        self.assertEqual([job["pilot_id"] for job in jobs[:4]], ["p05"] * 4)
        self.assertEqual([job["capture"] for job in jobs[:4]], [1, 2, 3, 4])
        self.assertEqual([job["pilot_id"] for job in jobs[4:8]], ["p15"] * 4)
        self.assertEqual([job["pilot_id"] for job in jobs[8:]], ["p025"] * 4)

    def test_red2_p05_fresh_selector_omits_only_imports(self):
        snrs = campaign.planned_snrs("p05", 2)
        self.assertEqual(len(snrs), 14)
        self.assertNotIn(16, snrs)
        self.assertNotIn(30, snrs)
        self.assertEqual(set(campaign.SNRS) - set(snrs), {16, 30})
        self.assertEqual(validate_job.planned_snrs("p05", 2), snrs)

    def test_other_curves_have_full_selector(self):
        for pilot_id in campaign.PILOT_IDS:
            for capture in campaign.CAPTURES:
                if (pilot_id, capture) != ("p05", 2):
                    self.assertEqual(campaign.planned_snrs(pilot_id, capture),
                                     list(campaign.SNRS))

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


class AnchorImportTests(unittest.TestCase):
    def test_authenticated_anchor_selects_three_arms(self):
        frames, pairs, receipt = campaign.authenticate_anchor(campaign.DEFAULT_ANCHOR_ROOT)
        self.assertEqual(len(frames), 282)
        self.assertEqual(len(pairs), 94)
        self.assertEqual(receipt["status"], "authenticated")
        self.assertEqual(receipt["benefit_gate"], "failed")
        self.assertEqual({row["receiver"] for row in frames}, set(campaign.RECEIVERS))
        self.assertEqual({int(float(row["snr_db"])) for row in frames}, {16, 30})

    def test_frozen_anchor_import_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            first = campaign.freeze_anchor_import(root, campaign.DEFAULT_ANCHOR_ROOT)
            second = campaign.freeze_anchor_import(root, campaign.DEFAULT_ANCHOR_ROOT)
            self.assertEqual(first, second)
            import_root = root / "imports" / "iris_anchor_red2_h1_p05_s16_s30"
            self.assertEqual(len(campaign.read_csv(import_root / "frames.csv")), 282)
            self.assertEqual(len(campaign.read_csv(import_root / "paired.csv")), 94)


class NormalizationTests(unittest.TestCase):
    def test_anchor_pair_defaults_are_explicit(self):
        row = {
            "capture": "2", "hydrophone": "1", "snr_db": "16.0", "frame": "1",
            "all_sample_hashes_match": "true",
        }
        normalized = validate_campaign.normalize_pair(
            row, "authenticated_anchor_import", "anchor"
        )
        self.assertEqual(normalized["pilot_id"], "p05")
        self.assertEqual(normalized["acquired"], "true")
        self.assertEqual(normalized["source_job_id"], "anchor")


if __name__ == "__main__":
    unittest.main()
