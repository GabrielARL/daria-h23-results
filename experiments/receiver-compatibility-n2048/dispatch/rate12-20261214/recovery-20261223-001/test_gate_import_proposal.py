"""Mutation checks against the exact public metadata, without numerical work."""
import copy
from pathlib import Path
import unittest
import gate_import_proposal as proposal


class GateImportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.repository = Path(__file__).resolve().parents[5]
        cls.old, cls.current = proposal.public_archives(cls.repository)
        cls.proof, cls.mapping = proposal.build_proposal(cls.old, cls.current)
        cls.gate = proposal.parse(cls.old[proposal.ID_PREFIX + "validation/p05.toml"])
        cls.origin_gate_receipt = proposal.parse(
            cls.old[proposal.ID_PREFIX + "cases/" + proposal.GATE_CASE + ".toml"])

    def test_all_p05_cases_are_imports_and_gate_keeps_its_origin(self):
        self.assertEqual(self.proof["exact_import_cases"], 7148)
        p05 = [row for row in self.mapping if row["pilot_id"] == "p05"]
        self.assertEqual(len(p05), 3008)
        self.assertEqual({row["population_case_index"] for row in p05}, set(range(3009, 6017)))
        self.assertTrue(all(row["origin_run_sha256"] == proposal.OLD_RUN for row in p05))
        self.assertEqual(self.proof["gate"]["run_sha256"], proposal.OLD_RUN)
        self.assertFalse(self.proof["gate"]["current_native_equivalence_claimed"])
        self.assertFalse(self.proof["completion_proof_created"])
        self.assertFalse(self.proof["actual_gate_bytes_inspected"])

    def test_archive_changes_rejected_before_parsing(self):
        with self.assertRaisesRegex(ValueError, "Pinned metadata archive"):
            proposal.archive_files(b"not the original archive", proposal.OLD_ARCHIVE)

    def test_missing_original_gate_holds(self):
        old = dict(self.old)
        old.pop(proposal.ID_PREFIX + "validation/p05.toml")
        with self.assertRaisesRegex(ValueError, "p05 gate report missing"):
            proposal.build_proposal(old, self.current)

    def test_foreign_gate_cannot_be_relabelled(self):
        gate = copy.deepcopy(self.gate)
        gate["run_sha256"] = proposal.CURRENT_RUN
        with self.assertRaisesRegex(ValueError, "foreign original"):
            proposal.check_gate(gate, self.origin_gate_receipt)

    def test_native_exactness_cannot_be_dropped(self):
        gate = copy.deepcopy(self.gate)
        gate["full_raw_exact"] = False
        with self.assertRaisesRegex(ValueError, "native gate evidence"):
            proposal.check_gate(gate, self.origin_gate_receipt)

    def test_synthetic_or_different_case_gate_rejected(self):
        gate = copy.deepcopy(self.gate)
        gate["case_id"] = "synthetic-p05"
        with self.assertRaisesRegex(ValueError, "foreign original"):
            proposal.check_gate(gate, self.origin_gate_receipt)

    def test_wrong_gate_receipt_case_rejected(self):
        row = copy.deepcopy(self.origin_gate_receipt)
        row["case_id"] = "synthetic-p05"
        with self.assertRaisesRegex(ValueError, "physical case receipt"):
            proposal.check_gate(self.gate, row)

    def test_gate_contents_not_claimed_from_report(self):
        self.assertNotIn("word_sha256", self.gate)
        self.assertNotIn("input_sha256", self.gate)
        self.assertFalse(self.proof["gate"]["report_contains_input_or_word_hash"])
        self.assertFalse(self.proof["gate"]["binary_contents_to_physical_case_link_freshly_verified"])

    def test_nonimported_p05_case_holds(self):
        old = dict(self.old)
        old.pop(proposal.ID_PREFIX + "cases/" + proposal.GATE_CASE + ".toml")
        old.pop(proposal.ID_PREFIX + "case_completion/" + proposal.GATE_CASE + ".toml")
        with self.assertRaisesRegex(ValueError, "nonimported case"):
            proposal.build_proposal(old, self.current)

    def test_unregistered_origin_source_rejected(self):
        old = dict(self.old)
        path = "results/registration.toml"
        old[path] = old[path].replace(proposal.OLD_SOURCE.encode(), b"0" * 40)
        with self.assertRaisesRegex(ValueError, "Unregistered record bytes"):
            proposal.build_proposal(old, self.current)

    def test_missing_origin_source_snapshot_pin_rejected(self):
        reg = proposal.parse(self.old["results/registration.toml"])
        reg["sources"]["0000"].pop("snapshot")
        with self.assertRaisesRegex(ValueError, "Unregistered source record"):
            proposal.sources(reg, 5608)

    def test_changed_physical_input_cannot_be_hidden_by_a_new_marker(self):
        current = dict(self.current)
        identifier = proposal.POPULATION[0][0]
        path = proposal.ID_PREFIX + "cases/" + identifier + ".toml"
        row = proposal.parse(current[path])
        before_hash = proposal.sha(current[path])
        old_input = row["input_identity"]["received_sha256"]
        current[path] = current[path].replace(old_input.encode(), b"0" * 64)
        marker = proposal.ID_PREFIX + "case_completion/" + identifier + ".toml"
        current[marker] = current[marker].replace(before_hash.encode(), proposal.sha(current[path]).encode())
        with self.assertRaisesRegex(ValueError, "Imported scientific record differs"):
            proposal.build_proposal(self.old, current)

    def test_changed_saved_state_cannot_be_hidden_by_a_new_marker(self):
        current = dict(self.current)
        identifier = proposal.POPULATION[0][0]
        path = proposal.ID_PREFIX + "cases/" + identifier + ".toml"
        row = proposal.parse(current[path]); before_hash = proposal.sha(current[path])
        state_hash = row["state_sha256"]
        current[path] = current[path].replace(state_hash.encode(), b"0" * 64)
        marker = proposal.ID_PREFIX + "case_completion/" + identifier + ".toml"
        current[marker] = current[marker].replace(before_hash.encode(), proposal.sha(current[path]).encode())
        current[marker] = current[marker].replace(state_hash.encode(), b"0" * 64)
        with self.assertRaisesRegex(ValueError, "Imported scientific record differs"):
            proposal.build_proposal(self.old, current)

    def test_current_gate_invented_without_origin_review_holds(self):
        current = dict(self.current)
        current[proposal.ID_PREFIX + "validation/p05.toml"] = (
            self.old[proposal.ID_PREFIX + "validation/p05.toml"])
        with self.assertRaisesRegex(ValueError, "Unexpected current-run p05 gate"):
            proposal.build_proposal(self.old, current)


if __name__ == "__main__":
    unittest.main()
