"""Contract tests use one authentic compact receipt, never run a receiver."""
import copy
import importlib.util
import pathlib
import tarfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("verify_results", ROOT / "verify_results.py")
v = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)


class ReceiptContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tarfile.open(ROOT / "evidence.tar.gz", "r:gz") as archive:
            cls.run_record = v.decode(archive.extractfile("daria-prefix/run.toml").read())
            cls.summary = v.decode(archive.extractfile("daria-prefix/summary.toml").read())
            cid = "p025-snr00-red1-h1-f01"
            cls.raw = archive.extractfile("daria-prefix/cases/" + cid + ".toml").read()
            cls.receipt = v.decode(cls.raw)
            cls.marker = v.decode(archive.extractfile("daria-prefix/case_completion/" + cid + ".toml").read())

    def check_receipt(self, edit=None, edit_marker=None, edit_summary=None):
        receipt, marker, summary = copy.deepcopy(self.receipt), copy.deepcopy(self.marker), copy.deepcopy(self.summary)
        if edit:
            edit(receipt)
        if edit_marker:
            edit_marker(marker)
        if edit_summary:
            edit_summary(summary)
        return v.validate_receipt(receipt, marker, self.raw, "daria-prefix", self.run_record, summary)

    def test_authentic_receipt(self):
        self.assertEqual(self.check_receipt(), "p025-snr00-red1-h1-f01")

    def test_wrong_run_rejected(self):
        with self.assertRaisesRegex(ValueError, "run binding"):
            self.check_receipt(lambda r: r.update(run_sha256="0" * 64))

    def test_wrong_source_rejected(self):
        with self.assertRaisesRegex(ValueError, "Source or attempt"):
            self.check_receipt(lambda r: r.update(source_commit="0" * 40))

    def test_receipt_hash_rejected(self):
        with self.assertRaisesRegex(ValueError, "Receipt hash"):
            self.check_receipt(edit_marker=lambda m: m.update(receipt_sha256="0" * 64))

    def test_partial_numerical_result_rejected(self):
        with self.assertRaisesRegex(ValueError, "numerical"):
            self.check_receipt(lambda r: r.update(numerical_status="failed"))

    def test_denominator_rejected(self):
        with self.assertRaisesRegex(ValueError, "denominator"):
            self.check_receipt(lambda r: r.update(payload_bits=9999))

    def test_schedule_rejected(self):
        with self.assertRaisesRegex(ValueError, "schedule"):
            self.check_receipt(lambda r: r.update(iterations_run=49))

    def test_loss_rejected(self):
        with self.assertRaisesRegex(ValueError, "loss"):
            self.check_receipt(lambda r: r["configuration"].update(formula="E"))

    def test_false_accept_rejected(self):
        with self.assertRaisesRegex(ValueError, "False-accept"):
            self.check_receipt(lambda r: r.update(false_accept=True))

    def test_wrong_graph_rejected(self):
        with self.assertRaisesRegex(ValueError, "identity scope"):
            self.check_receipt(lambda r: r["input_identity"].update(graph_sha256="0" * 64))

    def test_binary_source_excluded(self):
        self.assertFalse(v.source_is_text(b"\x1f\x8b\x08\x00binary-state"))
        self.assertFalse(v.source_is_text(b"valid-looking\x00serialization"))
        self.assertTrue(v.source_is_text(b"# frozen source\n"))

    def test_bool_is_not_case_index(self):
        self.assertFalse(v.integer(True, 1))

    def test_full_population_unique(self):
        ids = v.expected_ids()
        self.assertEqual(len(ids), 9024)
        self.assertEqual(len(set(ids)), 9024)
        self.assertEqual(ids[187], "p025-snr06-red1-h1-f47")
        self.assertEqual(ids[188], "p025-snr08-red1-h1-f01")


class IrisContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tarfile.open(ROOT / "evidence.tar.gz", "r:gz") as archive:
            cls.run_record = v.decode(archive.extractfile("iris/run.toml").read())
            cls.summary = v.decode(archive.extractfile("iris/summary.toml").read())
            cid = "p025-snr00-red1-h1-f01"
            cls.raw = archive.extractfile("iris/cases/" + cid + ".toml").read()
            cls.receipt = v.decode(cls.raw)
            cls.marker = v.decode(archive.extractfile("iris/case_completion/" + cid + ".toml").read())

    def check_receipt(self, edit=None):
        receipt = copy.deepcopy(self.receipt)
        if edit:
            edit(receipt)
        return v.validate_receipt(receipt, self.marker, self.raw, "iris", self.run_record, self.summary)

    def test_authentic_iris_receipt(self):
        self.assertEqual(self.check_receipt(), "p025-snr00-red1-h1-f01")

    def test_native_parameters_rejected(self):
        with self.assertRaisesRegex(ValueError, "native parameters"):
            self.check_receipt(lambda r: r["configuration"]["native_parameters"].update(bp_iterations=7))

    def test_feedback_schedule_rejected(self):
        with self.assertRaisesRegex(ValueError, "feedback schedule"):
            self.check_receipt(lambda r: r.update(decoder_calls=5))

    def test_selected_round_rejected(self):
        with self.assertRaisesRegex(ValueError, "selected round"):
            self.check_receipt(lambda r: r.update(selected_round=4))

    def test_unverified_readback_rejected(self):
        with self.assertRaisesRegex(ValueError, "readback/identity"):
            self.check_receipt(lambda r: r.update(state_lossless_readback_verified=False))


if __name__ == "__main__":
    unittest.main()
