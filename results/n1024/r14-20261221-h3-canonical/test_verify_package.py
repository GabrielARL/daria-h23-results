import copy
import csv
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import struct
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("publication_verifier", ROOT / "verify_package.py")
V = importlib.util.module_from_spec(spec)
spec.loader.exec_module(V)


class VerifierTests(unittest.TestCase):
    def test_git_preserves_hashed_csv_bytes(self):
        self.assertIn("* -text", (ROOT / ".gitattributes").read_text().splitlines())

    def config(self):
        real, imag, precision = [1.] * 4, [0.] * 4, [2.] * 4
        raw = b"ComplexF64:(4,)\n" + b"".join(struct.pack("<dd", a, b) for a, b in zip(real, imag))
        raw += b"Float64:(4,)\n" + b"".join(struct.pack("<d", a) for a in precision)
        return dict(formula="2log1p(E/2)", weight_formula="2/(2+E)", iterations=50,
                    early_stop_on_accepted=False, fit_scale=1., fixed_derivative_matching_constant=2.,
                    loss_identity="log_expected_residual_energy_derivative_matched",
                    channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10,
                    coordinate=dict(V.COORDINATE), prior_gain_real=real, prior_gain_imag=imag,
                    prior_precision=precision, prior_sha256=hashlib.sha256(raw).hexdigest())

    def test_canonical_population_and_partition(self):
        identifiers = V.ids()
        self.assertEqual(len(identifiers), 9024)
        self.assertEqual(len(set(identifiers)), 9024)
        self.assertEqual(identifiers[0], "p025-snr00-red1-h3-f01")
        self.assertEqual(identifiers[-1], "p15-snr30-red4-h3-f47")
        self.assertEqual(len(identifiers[:6000]), 6000)
        self.assertFalse(set(identifiers[:6000]) & set(identifiers[6000:]))

    def test_accept_exact_frozen_configuration(self):
        V.validate_configuration(self.config())

    def test_reject_changed_loss(self):
        c = self.config()
        c["formula"] = "E"
        with self.assertRaises(ValueError):
            V.validate_configuration(c)

    def test_reject_early_stopping(self):
        c = self.config()
        c["early_stop_on_accepted"] = True
        with self.assertRaises(ValueError):
            V.validate_configuration(c)

    def test_reject_changed_iteration_budget(self):
        c = self.config()
        c["iterations"] = 49
        with self.assertRaises(ValueError):
            V.validate_configuration(c)

    def test_reject_changed_native_prior(self):
        c = self.config()
        c["prior_gain_real"][0] = 1.1
        with self.assertRaises(ValueError):
            V.validate_configuration(c)

    def test_reject_archive_traversal(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "unsafe.tar.gz"
            with tarfile.open(path, "w:gz") as archive:
                entry = tarfile.TarInfo("../escape")
                entry.size = 1
                archive.addfile(entry, io.BytesIO(b"x"))
            with self.assertRaises(ValueError):
                V.safe_archive(path)

    def test_reject_archive_links(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "unsafe.tar.gz"
            with tarfile.open(path, "w:gz") as archive:
                entry = tarfile.TarInfo("link")
                entry.type = tarfile.SYMTYPE
                entry.linkname = "elsewhere"
                archive.addfile(entry)
            with self.assertRaises(ValueError):
                V.safe_archive(path)

    def test_reject_duplicate_archive_members(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "unsafe.tar.gz"
            with tarfile.open(path, "w:gz") as archive:
                for _ in range(2):
                    entry = tarfile.TarInfo("same")
                    entry.size = 1
                    archive.addfile(entry, io.BytesIO(b"x"))
            with self.assertRaises(ValueError):
                V.safe_archive(path)

    def test_archive_roundtrip(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "metadata.tar.gz"
            V.write_archive(path, {"b": b"two", "a": b"one"})
            self.assertEqual(V.safe_archive(path), {"a": b"one", "b": b"two"})


@unittest.skipUnless((ROOT / "metadata.tar.gz").exists(), "Requires the built metadata package")
class PublishedCaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        members = V.safe_archive(ROOT / "metadata.tar.gz")
        cls.members = members
        identifier = V.ids()[0]
        cls.raw = members[f"prefix/cases/{identifier}.toml"]
        cls.marker = members[f"prefix/case_completion/{identifier}.toml"]
        cls.registered_run = V.toml(members["prefix/run.toml"])
        cls.summary = V.toml(members["prefix/summary.toml"])
        cls.reference = next(csv.DictReader(io.StringIO(members["canonical_reference.csv"].decode())))

    def check(self, raw=None, marker=None, reference=None, index=1):
        return V.check_case(self.raw if raw is None else raw, self.marker if marker is None else marker,
                            self.registered_run, self.summary, index,
                            self.reference if reference is None else reference)

    def test_admit_exact_first_case(self):
        self.assertEqual(self.check()["case_id"], V.ids()[0])

    def test_reject_receipt_byte_change(self):
        with self.assertRaises(ValueError):
            self.check(raw=self.raw + b"\n")

    def test_reject_marker_run_change(self):
        with self.assertRaises(ValueError):
            self.check(marker=self.marker.replace(V.RUNS["prefix"].encode(), b"0" * 64))

    def test_reject_wrong_global_case_index(self):
        with self.assertRaises(ValueError):
            self.check(index=2)

    def test_reject_payload_identity_mismatch(self):
        ref = dict(self.reference, payload_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_reject_transmitted_identity_mismatch(self):
        ref = dict(self.reference, transmitted_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_reject_replayed_identity_mismatch(self):
        ref = dict(self.reference, replayed_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_reject_noise_identity_mismatch(self):
        ref = dict(self.reference, noise_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_reject_received_identity_mismatch(self):
        ref = dict(self.reference, received_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_reject_corrected_identity_mismatch(self):
        ref = dict(self.reference, corrected_sha256="0" * 64)
        with self.assertRaises(ValueError):
            self.check(reference=ref)

    def test_historical_full_state_attestation(self):
        bindings = json.loads((ROOT / "case_bindings.json").read_text())
        inventory = json.loads((ROOT / "saved_state_inventory.json").read_text())
        proof = V.historical_state_audit(self.members, bindings, inventory)
        self.assertEqual(proof["historical_states_read_back"], 9024)
        self.assertFalse(proof["current_full_population_state_rehash"])

    def test_reject_changed_historical_state_sha_map(self):
        bindings = json.loads((ROOT / "case_bindings.json").read_text())
        inventory = json.loads((ROOT / "saved_state_inventory.json").read_text())
        bindings[0]["state_sha256"] = "0" * 64
        with self.assertRaises(ValueError):
            V.historical_state_audit(self.members, bindings, inventory)

    def test_reject_current_state_size_drift(self):
        bindings = json.loads((ROOT / "case_bindings.json").read_text())
        inventory = json.loads((ROOT / "saved_state_inventory.json").read_text())
        inventory[0]["state_bytes"] += 1
        with self.assertRaises(ValueError):
            V.historical_state_audit(self.members, bindings, inventory)

    def test_reject_state_modified_after_terminal_audit(self):
        bindings = json.loads((ROOT / "case_bindings.json").read_text())
        inventory = json.loads((ROOT / "saved_state_inventory.json").read_text())
        inventory[0]["state_mtime_ns"] = 10 ** 30
        with self.assertRaises(ValueError):
            V.historical_state_audit(self.members, bindings, inventory)


if __name__ == "__main__":
    unittest.main()
