"""Synthetic offline tests; never reconstruct a signal or run a receiver."""
from pathlib import Path
import hashlib
import json
import struct
import tempfile
import tomllib
import unittest
from unittest import mock

import verify_canonical_tail as V


def encode(value):
    if isinstance(value, str):
        return json.dumps(value)
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(map(encode, value)) + "]"
    if isinstance(value, dict):
        return "{ " + ", ".join(json.dumps(k) + " = " + encode(v) for k, v in value.items()) + " }"
    raise TypeError(type(value))


def write_toml(path, record):
    path.write_text("\n".join(json.dumps(k) + " = " + encode(v) for k, v in record.items()) + "\n")


class InputGateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.native = V.original_verifier()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="half-rate-input-gates-")
        self.root = Path(self.temp.name)
        self.request = self.root / "request.toml"
        self.bundle = self.root / "bundle"
        self.bundle.mkdir()
        (self.bundle / "objects").mkdir()
        (self.bundle / "cases").mkdir()

    def tearDown(self):
        self.temp.cleanup()

    def reference(self):
        return {**{s + "_sha256": "a" * 64 for s in V.FIVE}, "configuration_sha256": "b" * 64,
                "snapshot": 1, "payload_seed": 100005, "noise_seed": 10103005, "payload_bits": 2}

    def fixture(self, nonfinite=False):
        self.ids = V.canonical_ids()[:2]
        payload = b"\x00\x01"
        signal = struct.pack("<dddd", float("nan") if nonfinite else 1.0, 0.0, 2.0, 0.0)
        objects = {}
        expected = self.reference()
        for stage in V.FIVE:
            raw = payload if stage == "payload" else signal
            digest = hashlib.sha256(raw).hexdigest()
            (self.bundle / "objects" / (digest + ".bin")).write_bytes(raw)
            expected[stage + "_sha256"] = digest
            objects[stage] = dict(path="objects/" + digest + ".bin", sha256=digest, bytes=len(raw),
                                  elements=2, shape=[2], dtype="UInt8" if stage == "payload" else "ComplexF64",
                                  endianness="little", storage_order="column-major")
        req = dict(schema_version=1, ofdm_n=1024, rate_numerator=1, rate_denominator=2, hydrophone=3,
                   case_ids=self.ids, cases={identifier: dict(expected) for identifier in self.ids})
        write_toml(self.request, req)
        self.request_sha = V.sha(self.request)
        self.metadata = {}
        for identifier in self.ids:
            m = dict(case_id=identifier, request_sha256=self.request_sha, canonical_identity=dict(expected),
                     configuration_sha256=expected["configuration_sha256"], capture_sha256=V.CAPTURES[int(identifier.split("-red")[1][0])],
                     arrays=objects, noise_power=1.0, reference_power=1.0, sample_rate_hz=9600.0,
                     graph_sha256=V.GRAPH_SHA, no_receiver_solve=True)
            self.metadata[identifier] = m
            write_toml(self.bundle / "cases" / (identifier + ".toml"), m)
        provenance = dict(schema_version=1, request_sha256=self.request_sha, production_receiver_solves=0,
            canonical_runner_sha256=V.RUNNER_SHA, source_archive_sha256=V.SOURCE_ARCHIVE_SHA,
            julia_version="1.12.6", julia_threads=1, blas_threads=1, fftw_threads=1, endianness="little",
            source_files=[dict(path="/producer/runner", label="runner", sha256=V.RUNNER_SHA),
                          dict(path="/producer/config", label="configuration", sha256="b" * 64)],
            runtime=dict(project_sha256="c" * 64, manifest_sha256="d" * 64,
                         numerical_libraries={"/producer/libfftw.so": "e" * 64},
                         package_versions={"FFTW": "1.10.0"}))
        write_toml(self.bundle / "source-provenance.toml", provenance)
        self.completion = dict(status="complete", schema_version=1, request_sha256=self.request_sha,
            case_ids=self.ids, cases={}, ofdm_n=1024, code_rate=0.5, hydrophone=3,
            julia_version="1.12.6", production_receiver_solves=0,
            provenance_sha256=V.sha(self.bundle / "source-provenance.toml"))
        self.seal()

    def seal(self):
        self.completion["cases"] = {identifier: V.sha(self.bundle / "cases" / (identifier + ".toml"))
                                    for identifier in self.ids}
        write_toml(self.bundle / "completion.toml", self.completion)

    def verify_fixture(self):
        # Only synthetic test code can replace the production hard pins.
        with mock.patch.object(V, "REQUEST_SHA", self.request_sha), mock.patch.object(V, "REQUEST_COUNT", 2):
            return V.verify(self.request, self.bundle)

    def test_old_five_field_gate(self):
        expected = self.reference()
        for key in expected:
            missing = dict(expected)
            del missing[key]
            with self.assertRaises(ValueError):
                self.native.validate_identity(missing, missing)
        for stage in V.FIVE:
            changed = dict(expected)
            changed[stage + "_sha256"] = "f" * 64
            with self.assertRaises(ValueError):
                self.native.validate_identity(changed, expected)

    def test_old_corrected_is_separate(self):
        expected = dict(self.reference(), corrected_sha256="c" * 64)
        self.native.validate_identity(dict(expected, corrected_sha256="d" * 64), expected)

    def test_old_object_integrity_path_shape(self):
        self.fixture()
        info = self.metadata[self.ids[0]]["arrays"]["payload"]
        expected = info["sha256"]
        self.native.verify_object(self.bundle, info, "payload", expected, set())
        for changed in (dict(info, path="../escape"), dict(info, shape=[1, 2])):
            with self.assertRaises(ValueError):
                self.native.verify_object(self.bundle, changed, "payload", expected, set())
        (self.bundle / info["path"]).write_bytes(b"\x00\x00")
        with self.assertRaises(ValueError):
            self.native.verify_object(self.bundle, info, "payload", expected, set())

    def test_no_prefix_overlap_and_exact_tail_order(self):
        ids = V.canonical_ids()
        self.assertEqual(ids[0], "p05-snr30-red4-h3-f32")
        self.assertEqual(ids[-1], "p15-snr30-red3-h3-f47")
        self.assertNotIn("p05-snr30-red4-h3-f31", ids)
        self.assertEqual(len(ids), len(set(ids)))

    def test_complete_synthetic_bundle_passes_both_verifiers(self):
        self.fixture()
        result = self.verify_fixture()
        self.assertEqual(result["case_count"], 2)
        self.assertEqual(result["finite_complex_objects_checked"], 1)
        self.assertTrue(result["source_runtime_provenance_bound"])
        self.assertEqual(self.native.verify(self.request, self.bundle)["case_count"], 2)

    def test_capture_and_case_zero_solve_rejected(self):
        self.fixture()
        identifier = self.ids[0]
        for key, value in (("capture_sha256", "f" * 64), ("no_receiver_solve", False)):
            before = self.metadata[identifier][key]
            self.metadata[identifier][key] = value
            write_toml(self.bundle / "cases" / (identifier + ".toml"), self.metadata[identifier])
            self.seal()
            with self.subTest(field=key), self.assertRaises(ValueError):
                self.verify_fixture()
            self.metadata[identifier][key] = before
        write_toml(self.bundle / "cases" / (identifier + ".toml"), self.metadata[identifier])
        self.seal()

    def test_nonfinite_complex_rejected_despite_matching_hash(self):
        self.fixture(nonfinite=True)
        self.assertEqual(self.native.verify(self.request, self.bundle)["case_count"], 2)
        with self.assertRaisesRegex(ValueError, "Nonfinite"):
            self.verify_fixture()

    def test_completion_zero_solve_and_provenance_binding_rejected(self):
        self.fixture()
        self.completion["production_receiver_solves"] = 1
        self.seal()
        with self.assertRaisesRegex(ValueError, "zero-solve"):
            self.verify_fixture()
        self.completion["production_receiver_solves"] = 0
        self.seal()
        with (self.bundle / "source-provenance.toml").open("a") as stream:
            stream.write("\n# changed\n")
        with self.assertRaisesRegex(ValueError, "provenance binding"):
            self.verify_fixture()

    def test_source_and_runtime_metadata_rejected(self):
        self.fixture()
        path = self.bundle / "source-provenance.toml"
        original = tomllib.loads(path.read_text())
        for key, value in (("blas_threads", 2), ("source_files", []), ("runtime", {})):
            altered = dict(original)
            altered[key] = value
            write_toml(path, altered)
            self.completion["provenance_sha256"] = V.sha(path)
            self.seal()
            with self.subTest(field=key), self.assertRaises(ValueError):
                self.verify_fixture()

    def test_foreign_tmp_and_symlink_members_rejected(self):
        self.fixture()
        for name in ("unexpected.json", "objects/partial.tmp", "cases/partial.tmp"):
            path = self.bundle / name
            path.write_text("unregistered")
            with self.subTest(member=name), self.assertRaisesRegex(ValueError, "members"):
                self.verify_fixture()
            path.unlink()
        link = self.bundle / "link"
        link.symlink_to(self.request)
        with self.assertRaisesRegex(ValueError, "Symlink"):
            self.verify_fixture()

    def test_production_request_hash_cannot_be_substituted(self):
        self.fixture()
        with self.assertRaisesRegex(ValueError, "approved canonical"):
            V.verify(self.request, self.bundle)
        self.assertEqual(len(V.canonical_ids()), 2272)
        self.assertEqual(V.canonical_ids()[-1], "p15-snr30-red3-h3-f47")


if __name__ == "__main__":
    unittest.main()
