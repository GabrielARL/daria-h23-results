"""Negative registration tests; no numerical worker or remote connection."""

from copy import deepcopy
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("takeover_validator", ROOT / "validate_queue.py")
VALIDATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VALIDATOR)


class TakeoverTests(unittest.TestCase):
    def setUp(self):
        self.queue = json.loads((ROOT / "queue.json").read_text())

    def reject(self, mutation):
        queue = deepcopy(self.queue)
        mutation(queue)
        with self.assertRaises(ValueError):
            VALIDATOR.validate_queue(queue)

    def test_accepted_transfer_reconciles_ready_and_pending_counts(self):
        result = VALIDATOR.validate_queue(self.queue)
        self.assertEqual(result["transferred_cases"], 4565)
        self.assertEqual(result["runnable_input_cases"], 2272)
        self.assertEqual(result["pending_input_reference_cases"], 2293)
        self.assertFalse(result["takeover_execution_confirmed"])

    def test_validation_is_nonmutating(self):
        before = deepcopy(self.queue)
        VALIDATOR.validate_queue(self.queue)
        self.assertEqual(before, self.queue)

    def test_all_top_level_fields_are_required_except_metadata_texts(self):
        for key in self.queue:
            with self.subTest(key=key):
                self.reject(lambda q: q.pop(key))

    def test_hold_is_user_confirmed_not_remote_process_inspection(self):
        for key in ("user_confirmed_remote_hold", "remote_transfer_ack_received",
                    "remote_processes_inspected_live", "remote_campaign_controls_modified"):
            with self.subTest(key=key):
                self.reject(lambda q: q.__setitem__(key, not q[key]))

    def test_n2048_ownership_does_not_change(self):
        self.reject(lambda q: q.__setitem__("n2048_ownership_changed", True))
        self.reject(lambda q: q.__setitem__("N", 2048))
        self.reject(lambda q: q.__setitem__("rate", "1/4"))

    def test_h1_is_unchanged_and_has_priority(self):
        self.reject(lambda q: q.__setitem__("local_h1_service_modified", True))
        self.reject(lambda q: q.__setitem__("local_h1_action", "stop"))
        self.reject(lambda q: q.__setitem__("predecessor_policy", "run_parallel_with_h1"))

    def test_preparation_does_not_claim_arming_or_launch(self):
        self.reject(lambda q: q.__setitem__("runner_armed", True))
        self.reject(lambda q: q.__setitem__("runner_source_commit", "a" * 40))
        self.reject(lambda q: q.__setitem__("takeover_execution_confirmed", True))
        self.reject(lambda q: q["jobs"][1].__setitem__("state", "running"))
        self.reject(lambda q: q["jobs"][1].__setitem__("execution_confirmed", True))

    def test_original_outputs_and_completed_cases_are_preserved(self):
        self.reject(lambda q: q.__setitem__("preserve_original_outputs", False))
        self.reject(lambda q: q.__setitem__("rerun_completed_cases", True))
        self.reject(lambda q: q["jobs"][0].__setitem__("case_start", 8987))
        self.reject(lambda q: q["jobs"][1].__setitem__("case_start", 6000))

    def test_exact_intervals_and_previous_owners(self):
        for index in range(5):
            for key, value in (("case_start", 1), ("case_end", 9023), ("cases", 0),
                               ("owner", "other"), ("previous_owner", "other"),
                               ("hydrophone", 1), ("receiver", "other")):
                with self.subTest(job=index, field=key):
                    self.reject(lambda q: q["jobs"][index].__setitem__(key, value))

    def test_exactly_five_distinct_ranges(self):
        self.reject(lambda q: q["jobs"].pop())
        self.reject(lambda q: q["jobs"].append(deepcopy(q["jobs"][0])))
        self.reject(lambda q: q["jobs"].__setitem__(0, deepcopy(q["jobs"][1])))

    def test_blocked_cases_are_not_ready_or_dropped_from_counts(self):
        for index in (0, 2, 3, 4):
            with self.subTest(job=index):
                self.reject(lambda q: q["jobs"][index].__setitem__("input_reference_ready", True))
                self.reject(lambda q: q["jobs"][index].__setitem__("state", "complete"))
        for key in ("planned_transferred_cases", "runnable_input_cases", "queued_after_h1_cases",
                    "pending_input_reference_cases"):
            with self.subTest(count=key):
                self.reject(lambda q: q.__setitem__(key, 0))

    def test_scientific_source_and_loader_identity_cannot_drift(self):
        for key in ("scientific_source_commit", "input_loader_source_commit"):
            with self.subTest(key=key):
                self.reject(lambda q: q.__setitem__(key, "a" * 40))
        for key, value in (("forced_outer_updates", 1), ("precision", "Float32"),
                           ("retune_receiver", True), ("daria_variant", "s2")):
            with self.subTest(setting=key):
                self.reject(lambda q: q["scientific_settings"].__setitem__(key, value))

    def test_all_four_bundle_pins_are_exact(self):
        for key in VALIDATOR.PINS:
            with self.subTest(key=key):
                self.reject(lambda q: q["h3_input_bundle"].__setitem__(key, "a" * 64))
                self.reject(lambda q: q["h3_input_bundle"].pop(key))

    def test_metadata_verification_does_not_claim_full_object_audit(self):
        self.reject(lambda q: q["h3_input_bundle"].__setitem__("metadata_pin_check_is_full_object_audit", True))

    def test_bundle_range_is_not_extended_to_missing_reference_cases(self):
        self.reject(lambda q: q["h3_input_bundle"].__setitem__("case_end", 9024))
        self.reject(lambda q: q["h3_input_bundle"].__setitem__("independent_reference_case_end", 9024))

    def test_resource_and_preflight_guards(self):
        for key, value in (("minimum_free_disk_bytes", 0), ("worker_count_per_machine", 2),
                           ("numerical_threads", 2), ("preflight_new_cases", 0)):
            with self.subTest(key=key):
                self.reject(lambda q: q.__setitem__(key, value))
        self.reject(lambda q: q.__setitem__("launch_gates", []))
        self.reject(lambda q: q["launch_gates"].__setitem__(0, ""))

    def test_boolean_and_integer_fields_do_not_alias(self):
        self.reject(lambda q: q.__setitem__("schema_version", True))
        self.reject(lambda q: q.__setitem__("runner_armed", 0))
        self.reject(lambda q: q["jobs"][0].__setitem__("input_reference_ready", 0))

    def test_malformed_job_is_rejected(self):
        self.reject(lambda q: q["jobs"].__setitem__(0, None))
        self.reject(lambda q: q["jobs"][0].__setitem__("job_id", []))

    def test_job_order_does_not_change_contract(self):
        self.queue["jobs"].reverse()
        VALIDATOR.validate_queue(self.queue)

    def test_local_pin_check_refuses_missing_files(self):
        queue = deepcopy(self.queue)
        queue["h3_input_bundle"]["local_bundle_root"] = "/nonexistent/takeover-test-bundle"
        with self.assertRaises(ValueError):
            VALIDATOR.verify_local_pins(queue)

    def test_local_pin_check_rejects_changed_digest_without_writing(self):
        with patch.object(VALIDATOR.Path, "is_file", return_value=True), \
                patch.object(VALIDATOR.Path, "is_symlink", return_value=False), \
                patch.object(VALIDATOR.Path, "open"), \
                patch.object(VALIDATOR.hashlib, "file_digest") as digest:
            digest.return_value.hexdigest.return_value = "0" * 64
            with self.assertRaisesRegex(ValueError, "metadata pin mismatch"):
                VALIDATOR.verify_local_pins(self.queue)


if __name__ == "__main__":
    unittest.main()
