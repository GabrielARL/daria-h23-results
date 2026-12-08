#!/usr/bin/env python3
import copy
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare
import validate


class ArchivedAcquisitionContract(unittest.TestCase):
    def setUp(self):
        self.reference = {field: "1" for field in prepare.reference.PAIR_FIELDS}
        for field in prepare.reference.HASH_FIELDS:
            self.reference[field] = "a" * 64
        self.reference.update(acquired="true", payload_bits="2024", time_scale="0.9999",
                              frequency_offset_hz="2.5", timing_samples="11.0")
        self.row = dict(self.reference, receiver="receiver3", status="decoded", decoded_bits="2024",
                        bit_errors="0", frame_success="true", sample_hashes_match="true")
        for field in prepare.reference.HASH_FIELDS:
            self.row["reference_" + field] = self.reference[field]

    def test_matching_acquisition_is_accepted(self):
        validate.check_row(self.row, self.reference)

    def test_changed_correction_is_rejected_with_unchanged_received_samples(self):
        for field, value in (("corrected_sha256", "b" * 64), ("time_scale", "1.001"),
                             ("frequency_offset_hz", "-25.0"), ("timing_samples", "9.0")):
            with self.subTest(field=field):
                row = dict(self.row, **{field: value})
                with self.assertRaises(ValueError):
                    validate.check_row(row, self.reference)

    def test_cross_platform_requires_explicit_permission_and_records_mismatch(self):
        row = dict(self.row, corrected_sha256="b" * 64, sample_hashes_match="false")
        with self.assertRaises(ValueError):
            validate.check_row(row, self.reference, cross_platform=True)
        validate.check_row(row, self.reference, cross_platform=True, allow_cross_platform=True)
        with self.assertRaises(ValueError):
            validate.check_row(row, self.reference, cross_platform=False, allow_cross_platform=True)

    def test_cross_platform_never_allows_changed_acquisition_or_payload(self):
        for field, value in (("payload_sha256", "b" * 64), ("time_scale", "1.001"),
                             ("reference_power", "2.0")):
            with self.subTest(field=field):
                row = dict(self.row, **{field: value})
                with self.assertRaises(ValueError):
                    validate.check_row(row, self.reference, cross_platform=True, allow_cross_platform=True)

    def test_gradient_evidence_rejects_fallback_and_wrong_bp_input(self):
        entry = {"mode": "receiver3", "fallback_used": False, "bp_input": "negative_optimized_logits",
                 "ldpc_scope": "frame", "decoder_calls": 1, "codewords": 1,
                 "ofdm_symbols": 5, "steps_attempted": 1, "accepted_steps": 1,
                 "initial_objective": 2.0, "final_objective": 1.0}
        validate.check_gradient_trace([entry], "receiver3")
        for key, value in (("fallback_used", True), ("bp_input", "pilot_llr"), ("mode", "standard")):
            bad = dict(entry, **{key: value})
            with self.assertRaises(ValueError):
                validate.check_gradient_trace([bad], "receiver3")

    def test_resume_rejects_different_policy_or_runtime(self):
        manifest = {"baseline_check": False, "full_traces": False, "allow_cross_platform": True,
                    "source": {"files": [{"archive": "source/core.jl", "sha256": "a" * 64}]},
                    "frontend_source": [], "environment": {"files": []}}
        for field, value in (("baseline_check", True), ("full_traces", True), ("allow_cross_platform", False)):
            with self.subTest(field=field), self.assertRaises(ValueError):
                validate.check_requested_policy(manifest, {field: value})
        changed = copy.deepcopy(manifest)
        changed["source"]["files"][0]["sha256"] = "b" * 64
        with self.assertRaises(ValueError):
            validate.check_requested_policy(manifest, expected_source=changed)
        validate.check_requested_policy(manifest, expected_source=manifest)


if __name__ == "__main__":
    unittest.main()
