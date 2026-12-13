"""Pure-Python IRIS dispatch/receipt guards; no Julia or production lock is used.

Generated checkpoints below are synthetic hash fixtures, not Julia numerical
states. These tests exercise the Python controller's independent file bindings;
the Julia worker owns scientific deserialization and native-state validation.
"""
from __future__ import annotations

import argparse
import copy
import csv
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib
import unittest
from unittest.mock import patch

import iris_controller as C
import prepare_iris_campaign as P


ATTEMPT = "IRIS-BP-R12-N1024-20261213-001"
PAYLOAD_BITS = {"p025": 4834, "p05": 4574, "p15": 3554}
CONFIG_HASHES = {
    "p025": "9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
    "p05": "1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
    "p15": "47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960",
}
PARAMETERS = dict(ici_half_width=1, feedback_updates=3, bp_iterations=8,
                  channel_steps=8, channel_step_size=.2, maximum_backtracks=16,
                  anchor_weight=4., smoothness_weight=.2, channel_damping=.5,
                  data_weight_caps=[.25, .5, 1.], posterior_clip=20., folds=3)
CASE_PATTERN = re.compile(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h([1-3])-f([0-9]{2})$")


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def toml_text(document):
    """Minimal deterministic TOML writer for this fixture's scalar/table schema."""
    lines = []

    def table(values, prefix=()):
        for key, value in values.items():
            if isinstance(value, dict):
                continue
            lines.append(f"{json.dumps(str(key))} = {json.dumps(value, allow_nan=False)}")
        for key, value in values.items():
            if not isinstance(value, dict):
                continue
            path = (*prefix, str(key))
            lines.extend(("", "[" + ".".join(json.dumps(k) for k in path) + "]"))
            table(value, path)

    table(document)
    return "\n".join(lines) + "\n"


def write_toml(path, document):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(toml_text(document), encoding="utf-8")


def case_record(identifier):
    match = CASE_PATTERN.fullmatch(identifier)
    pilot, snr, capture, hydrophone, frame = match.groups()
    frame, capture, hydrophone = int(frame), int(capture), int(hydrophone)
    record = {name + "_sha256": sha_bytes((identifier + ":" + name).encode()) for name in P.FIVE}
    record.update(configuration="n1024-r05-" + pilot,
                  configuration_sha256=CONFIG_HASHES[pilot], source_commit=P.SOURCE,
                  source_runner_sha256=P.RUNNER, snapshot=frame,
                  payload_seed=100000 + capture * 5 + frame - 1,
                  noise_seed=10100000 + hydrophone * 1000 + capture * 5 + frame - 1,
                  payload_bits=PAYLOAD_BITS[pilot])
    return record


def reference_document(hydrophone=1):
    identifiers = P.population(hydrophone)
    if hydrophone != 1:
        identifiers = identifiers[:8272]
    return dict(metadata=dict(N=1024, rate="1/2", hydrophone=hydrophone,
                              index_sha256=P.INDEX_SHA256,
                              reference_case_count=len(identifiers), population_total_cases=9024,
                              case_start=1, case_end=len(identifiers),
                              corrected_hash_is_receiver_specific=True),
                cases={identifier: case_record(identifier) for identifier in identifiers})


class ReferenceExportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.reference = {h: reference_document(h) for h in (1, 2, 3)}

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="iris-reference-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def csv_index(self, rows):
        columns = ("configuration", "hydrophone", "snr_db", "capture", "frame",
                   "source_commit", "source_runner_sha256", "configuration_sha256",
                   "snapshot", "payload_seed", "noise_seed", "payload_bits",
                   *(name + "_sha256" for name in P.FIVE))
        stream = io.StringIO(newline="")
        writer = csv.DictWriter(stream, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)
        path = self.root / "frames.csv.gz"
        path.write_bytes(gzip.compress(stream.getvalue().encode(), mtime=0))
        return path

    def csv_rows(self, h=1):
        rows = []
        for identifier, values in self.reference[h]["cases"].items():
            match = CASE_PATTERN.fullmatch(identifier)
            row = dict(values, hydrophone=h, snr_db=match[2], capture=match[3], frame=match[5])
            rows.append(row)
        return rows

    def parse_rows(self, rows, h=1):
        path = self.csv_index(rows)
        with patch.object(P, "INDEX_SHA256", P.digest(path)):
            return P.references(path, h)

    def test_population_is_exact_and_disjoint(self):
        populations = [P.population(h) for h in (1, 2, 3)]
        for h, ids in enumerate(populations, 1):
            self.assertEqual((len(ids), len(set(ids))), (9024, 9024))
            self.assertEqual(ids[0], f"p025-snr00-red1-h{h}-f01")
            self.assertEqual(ids[-1], f"p15-snr30-red4-h{h}-f47")
            self.assertEqual(ids[8271], f"p15-snr30-red3-h{h}-f47")
            self.assertEqual(ids[8272], f"p15-snr00-red4-h{h}-f01")
        self.assertEqual(len(set().union(*map(set, populations))), 27072)
        for invalid in (True, 1.0, 0, -1, 4, "1"):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                P.population(invalid)

    def test_registered_full_and_prefix_reference_coverage(self):
        for h in (1, 2, 3):
            with self.subTest(h=h):
                actual = self.parse_rows(self.csv_rows(h), h)
                expected = P.population(h)[:9024 if h == 1 else 8272]
                self.assertEqual([identifier for identifier, _ in actual], expected)

    def test_csv_hash_mismatch_is_fatal(self):
        index = self.csv_index(self.csv_rows())
        with self.assertRaisesRegex(ValueError, "hash"):
            P.references(index, 1)

    def test_duplicate_case_is_fatal(self):
        rows = self.csv_rows()
        rows.append(copy.deepcopy(rows[0]))
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            self.parse_rows(rows)

    def test_missing_or_extra_case_is_fatal(self):
        for change in ("missing", "extra"):
            rows = self.csv_rows(2)
            if change == "missing":
                rows.pop()
            else:
                identifier = P.population(2)[8272]
                match = CASE_PATTERN.fullmatch(identifier)
                rows.append(dict(case_record(identifier), hydrophone=2,
                                 snr_db=match[2], capture=match[3], frame=match[5]))
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "coverage"):
                self.parse_rows(rows, 2)

    def test_foreign_generator_and_bad_hashes_are_fatal(self):
        for field, value in (("source_commit", "b" * 40),
                             ("source_runner_sha256", "b" * 64),
                             ("received_sha256", "missing"),
                             ("configuration_sha256", "f" * 63)):
            rows = self.csv_rows()
            rows[0][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.parse_rows(rows)

    def test_fractional_snr_is_fatal(self):
        rows = self.csv_rows()
        rows[0]["snr_db"] = "0.5"
        with self.assertRaisesRegex(ValueError, "Fractional"):
            self.parse_rows(rows)

    def test_payload_and_replay_integer_schema_are_validated(self):
        for field, value in (("payload_bits", 1), ("snapshot", -1),
                             ("payload_seed", -1), ("noise_seed", -1)):
            rows = self.csv_rows()
            rows[0][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.parse_rows(rows)

    def test_render_roundtrips_and_marks_missing_tail(self):
        for h in (1, 2, 3):
            rows = self.csv_rows(h)
            index = self.csv_index(rows)
            with patch.object(P, "INDEX_SHA256", P.digest(index)):
                rendered = P.render(index, h)
            document = tomllib.loads(rendered)
            expected = 9024 if h == 1 else 8272
            self.assertEqual(document["metadata"]["reference_case_count"], expected)
            self.assertEqual(document["metadata"]["population_total_cases"], 9024)
            self.assertEqual(len(document["cases"]), expected)
            self.assertTrue(document["metadata"]["corrected_hash_is_receiver_specific"])
            self.assertNotIn("corrected_sha256", next(iter(document["cases"].values())))


class ControllerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.reference_temporary = tempfile.TemporaryDirectory(prefix="iris-controller-reference-")
        cls.reference_path = Path(cls.reference_temporary.name) / "h1.toml"
        cls.reference = reference_document(1)
        cls.reference_bytes = toml_text(cls.reference).encode()
        cls.reference_path.write_bytes(cls.reference_bytes)

    @classmethod
    def tearDownClass(cls):
        cls.reference_temporary.cleanup()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="iris-controller-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.runner = self.root / "runner"
        self.runner.mkdir()
        for name in ("iris_controller.py", "iris_campaign.jl", "prepare_iris_campaign.py", "run_julia.sh"):
            (self.runner / name).write_text("synthetic source " + name + "\n")
        self.here_patch = patch.object(C, "HERE", self.runner)
        self.here_patch.start()
        self.addCleanup(self.here_patch.stop)
        # Only our initial generated export is registered for positive unit tests.
        # A changed reference's declared digest must NOT silently re-register it.
        self.export_patch = patch.dict(C.EXPORT_SHA256, {1: sha_bytes(self.reference_bytes)})
        self.export_patch.start()
        self.addCleanup(self.export_patch.stop)
        # Rendering has its own real TOML roundtrip tests. Avoid reparsing the
        # same eight-megabyte immutable export for every tiny artifact mutation;
        # identity still hashes its actual bytes on every admission.
        real_read = C.read_toml
        self.read_patch = patch.object(C, "read_toml", side_effect=lambda path:
            self.reference if Path(path) == self.reference_path else real_read(path))
        self.read_patch.start()
        self.addCleanup(self.read_patch.stop)
        self.args = argparse.Namespace(hydrophone=1, output=self.root / "output",
            source_commit="b" * 40, reference_index=self.reference_path,
            reference_sha256=sha_bytes(self.reference_bytes), case_start=1, case_end=2,
            max_new_cases=0)
        self.route = self.root / "numerical.lock"

    def plan(self):
        return C.identity(self.args)

    def changed_reference(self, mutate):
        document = copy.deepcopy(self.reference)
        mutate(document)
        path = self.root / "changed-reference.toml"
        write_toml(path, document)
        self.args.reference_index = path
        self.args.reference_sha256 = C.digest(path)

    def fixture(self, count=2, complete=True):
        plan = self.plan()
        out = self.args.output
        out.mkdir()
        source_records = {}
        for name in plan["source_sha256"]:
            path = self.runner / name
            digest = C.digest(path)
            destination = out / "source_snapshot" / digest
            destination.parent.mkdir(exist_ok=True)
            destination.write_bytes(path.read_bytes())
            source_records["runner/" + name] = dict(path=str(path), sha256=digest,
                snapshot="source_snapshot/" + digest, bytes=path.stat().st_size)
        ids = plan["case_ids"]
        selection = dict(case_start=self.args.case_start, case_end=self.args.case_end,
            population_total_cases=9024, total_cases=len(ids),
            scope="population" if len(ids) == 9024 else "case_range",
            canonical_population_sha256=sha_bytes(("\n".join(P.population(1)) + "\n").encode()))
        run = dict(schema_version=1, attempt_id=ATTEMPT, rate="1/2", hydrophone=1,
            source_commit=self.args.source_commit, case_ids=ids,
            reference_sha256=self.args.reference_sha256,
            reference_metadata=self.reference["metadata"], sources=source_records,
            numerical_threads=1, native_parameters=PARAMETERS,
            baseline_likelihood="legacy", native_strict_early_stopping=True,
            source_snapshot_before_decode=True, population_complete=False, **selection)
        write_toml(out / "run.toml", run)
        run_hash = C.digest(out / "run.toml")
        receipts = {}
        for ordinal, identifier in enumerate(ids[:count], self.args.case_start):
            state = out / "states" / f"{identifier}.jls.gz"
            state.parent.mkdir(exist_ok=True)
            state.write_bytes(gzip.compress(("synthetic hash fixture " + identifier).encode(), mtime=0))
            ref = self.reference["cases"][identifier]
            record = dict(status="complete", attempt_id=ATTEMPT, receiver="IRIS-BP", rate="1/2",
                case_id=identifier, population_case_index=ordinal, source_commit=self.args.source_commit,
                run_sha256=run_hash, reference_sha256=self.args.reference_sha256,
                state_path=f"states/{identifier}.jls.gz", state_sha256=C.digest(state),
                state_bytes=state.stat().st_size, input_sha256="c" * 64,
                input_identity=copy.deepcopy(ref), reference_identity=copy.deepcopy(ref),
                canonical_five_hashes_agree=True, state_persisted_before_payload_scoring=True,
                state_lossless_readback_verified=True, numerical_status="passed",
                decoder_calls=4, iterations_run=32, feedback_updates=3,
                payload_bits=4834, payload_errors=1, strict_accepted=False,
                false_accept=False, crc_valid=False, syndrome=3, known_bits_valid=True)
            receipt = out / "cases" / f"{identifier}.toml"
            write_toml(receipt, record)
            receipts[identifier] = C.digest(receipt)
            write_toml(out / "case_completion" / f"{identifier}.toml",
                dict(case_id=identifier, population_case_index=ordinal, run_sha256=run_hash,
                     receipt_sha256=C.digest(receipt), state_sha256=C.digest(state)))
        for directory in ("cases", "case_completion", "states"):
            (out / directory).mkdir(exist_ok=True)
        write_toml(out / "progress.toml", dict(status="complete" if complete else "paused",
            completed_cases=count, source_commit=self.args.source_commit, hydrophone=1,
            rate="1/2", attempt_id=ATTEMPT, run_sha256=run_hash,
            population_complete=complete and len(ids) == 9024, **selection))
        if complete:
            summary = dict(status="complete", attempt_id=ATTEMPT, rate="1/2", hydrophone=1,
                source_commit=self.args.source_commit, run_sha256=run_hash, completed_cases=count,
                population_complete=len(ids) == 9024, case_receipt_sha256=receipts,
                totals=dict(cases=count, payload_bits=4834 * count, payload_errors=count,
                            strict_successes=0, false_accepts=0, exact_payloads=0), **selection)
            write_toml(out / "summary.toml", summary)
            write_toml(out / "completion.toml", dict(status="complete", attempt_id=ATTEMPT,
                rate="1/2", hydrophone=1, source_commit=self.args.source_commit,
                run_sha256=run_hash, completed_cases=count,
                summary_sha256=C.digest(out / "summary.toml"),
                population_complete=len(ids) == 9024, **selection))
        return plan

    def rewrite(self, path, changes):
        document = C.read_toml(path)
        document.update(changes)
        write_toml(path, document)

    def rebind_receipt_marker(self, identifier):
        self.rewrite(self.args.output / "case_completion" / f"{identifier}.toml",
                     dict(receipt_sha256=C.digest(self.args.output / "cases" / f"{identifier}.toml")))

    def rebind_summary(self):
        summary = self.args.output / "summary.toml"
        if summary.exists():
            self.rewrite(summary, dict(case_receipt_sha256={
                p.stem: C.digest(p) for p in (self.args.output / "cases").glob("*.toml")}))
            self.rewrite(self.args.output / "completion.toml", dict(summary_sha256=C.digest(summary)))

    def rebind_run_hash(self):
        """Keep all mutable child hashes consistent after deliberately forging run.toml."""
        run_hash = C.digest(self.args.output / "run.toml")
        for receipt in (self.args.output / "cases").glob("*.toml"):
            self.rewrite(receipt, dict(run_sha256=run_hash))
            self.rewrite(self.args.output / "case_completion" / receipt.name,
                         dict(run_sha256=run_hash, receipt_sha256=C.digest(receipt)))
        for name in ("progress.toml", "summary.toml", "completion.toml"):
            path = self.args.output / name
            if path.exists():
                self.rewrite(path, dict(run_sha256=run_hash))
        self.rebind_summary()

    def test_identity_records_exact_assignment_and_source_pins(self):
        plan = self.plan()
        self.assertEqual(plan["case_ids"], P.population(1)[:2])
        self.assertEqual(plan["source_commit"], "b" * 40)
        self.assertEqual(plan["reference_sha256"], sha_bytes(self.reference_bytes))
        self.assertEqual(set(plan["source_sha256"]),
                         {"iris_controller.py", "iris_campaign.jl", "prepare_iris_campaign.py", "run_julia.sh"})
        for name, digest in plan["source_sha256"].items():
            self.assertEqual(digest, C.digest(self.runner / name))

    def test_registered_h1_full_and_h2_h3_prefix_launch_boundaries(self):
        self.args.case_end = 9024
        self.assertEqual(self.plan()["total_cases"], 9024)
        for hydrophone in (2, 3):
            document = reference_document(hydrophone)
            path = self.root / f"h{hydrophone}.toml"
            write_toml(path, document)
            self.args.hydrophone, self.args.reference_index = hydrophone, path
            self.args.reference_sha256 = C.digest(path)
            self.args.case_end = 8272
            with self.subTest(hydrophone=hydrophone), \
                 patch.dict(C.EXPORT_SHA256, {hydrophone: self.args.reference_sha256}), \
                 patch.object(C, "read_toml", return_value=document):
                plan = self.plan()
                self.assertEqual(plan["case_ids"], P.population(hydrophone)[:8272])
                self.args.case_end = 9024
                with self.assertRaisesRegex(ValueError, "lack canonical references"):
                    self.plan()

    def test_identity_rejects_bad_axes_paths_hashes_and_source(self):
        for key, value in (("source_commit", "b" * 39), ("reference_sha256", "c" * 64),
                           ("case_start", 0), ("case_end", 9025), ("max_new_cases", -1),
                           ("output", Path("relative")), ("reference_index", Path("relative.toml")),
                           ("hydrophone", 4), ("hydrophone", True)):
            original = getattr(self.args, key)
            setattr(self.args, key, value)
            with self.subTest(key=key, value=value), self.assertRaises((ValueError, FileNotFoundError, KeyError)):
                self.plan()
            setattr(self.args, key, original)

    def test_identity_rejects_foreign_reference_metadata(self):
        for key, value in (("rate", "1/4"), ("N", 2048), ("hydrophone", 2),
                           ("reference_case_count", 1), ("population_total_cases", 1),
                           ("case_end", 1), ("index_sha256", "a" * 64)):
            with self.subTest(key=key):
                self.changed_reference(lambda d: d["metadata"].__setitem__(key, value))
                with self.assertRaises(ValueError):
                    self.plan()

    def test_identity_rejects_missing_or_malformed_case_reference(self):
        for field in ("received_sha256", "payload_bits", "source_commit"):
            with self.subTest(field=field):
                first = P.population(1)[0]
                replacement = 1 if field == "payload_bits" else "invalid"
                self.changed_reference(lambda d: d["cases"][first].__setitem__(field, replacement))
                with self.assertRaises(ValueError):
                    self.plan()
        self.changed_reference(lambda d: d["cases"].pop(P.population(1)[1]))
        with self.assertRaises(ValueError):
            self.plan()

    def test_identity_rejects_foreign_reference_coverage_outside_selected_cases(self):
        # A two-case launch still authenticates its complete registered export.
        for change in ("missing_unselected", "foreign"):
            def mutate(document):
                if change == "missing_unselected":
                    document["cases"].pop(P.population(1)[-1])
                else:
                    document["cases"]["foreign-case"] = case_record(P.population(1)[0])
            self.changed_reference(mutate)
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.plan()

    def test_worker_command_is_only_iris_and_preserves_nonoverlap_bounds(self):
        first = C.worker_command(self.args)
        self.assertIn("iris_campaign.jl", " ".join(first))
        self.assertNotIn("s2_log_campaign.jl", first)
        self.assertEqual(first[first.index("--rate") + 1], "1/2")
        self.assertEqual(first[first.index("--case-end") + 1], "2")
        self.args.case_start, self.args.case_end = 3, 8272
        second = C.worker_command(self.args)
        self.assertEqual(second[second.index("--case-start") + 1], "3")
        self.assertIn("--depwarn=error", second)
        self.assertEqual(second[second.index("--source-commit") + 1], self.args.source_commit)

    def test_input_bundle_is_pinned_and_forwarded_without_reconstruction(self):
        bundle = self.root / "canonical-inputs"
        bundle.mkdir()
        completion = dict(status="complete", hydrophone=1, code_rate=.5,
                          ofdm_n=1024, case_ids=P.population(1)[:2])
        write_toml(bundle / "completion.toml", completion)
        write_toml(bundle / "source-provenance.toml", dict(source_commit=P.SOURCE))
        self.args.input_bundle = bundle
        plan = self.plan()
        self.assertEqual(plan["input_bundle"], str(bundle))
        self.assertEqual(plan["input_bundle_metadata_sha256"], {
            name: C.digest(bundle / name) for name in ("completion.toml", "source-provenance.toml")})
        command = C.worker_command(self.args)
        self.assertEqual(command[command.index("--input-bundle") + 1], str(bundle))
        write_toml(bundle / "completion.toml", completion | {"case_ids": P.population(1)[:1]})
        with self.assertRaisesRegex(ValueError, "lacks selected"):
            self.plan()

    def test_progress_retries_transient_atomic_publication_and_preserves_corruption(self):
        path = self.root / "progress.toml"
        path.write_text("invalid TOML = [")
        malformed = tomllib.TOMLDecodeError("synthetic incomplete publication", "", 0)
        with patch.object(C, "read_toml", side_effect=[FileNotFoundError(), malformed, {"status": "running"}]), \
             patch.object(C.time, "sleep") as sleep:
            self.assertEqual(C.read_progress(path), {"status": "running"})
            self.assertEqual(sleep.call_count, 2)
        with patch.object(C.time, "sleep"), self.assertRaises(tomllib.TOMLDecodeError):
            C.read_progress(path)
        path.unlink()
        with patch.object(C.time, "sleep"):
            self.assertIsNone(C.read_progress(path))

    def test_complete_and_paused_artifact_sets_are_distinct(self):
        plan = self.fixture()
        self.assertEqual(C.verify_artifacts(self.args, plan, True), 2)
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, False)
        (self.args.output / "completion.toml").unlink()
        (self.args.output / "summary.toml").unlink()
        self.rewrite(self.args.output / "progress.toml", dict(status="paused"))
        self.assertEqual(C.verify_artifacts(self.args, plan, False), 2)

    def test_partial_has_no_population_completion_claim(self):
        plan = self.fixture(count=1, complete=False)
        self.assertEqual(C.verify_artifacts(self.args, plan, False), 1)
        with self.assertRaises((ValueError, FileNotFoundError)):
            C.verify_artifacts(self.args, plan, True)

    def test_zero_exit_without_scientific_receipts_is_not_complete(self):
        self.args.output.mkdir()
        fake = type("Exited", (), {"pid": 12345, "returncode": 0, "poll": lambda self: 0})()
        with patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
             patch.object(C.subprocess, "Popen", return_value=fake), \
             self.assertRaises(FileNotFoundError):
            C.run(self.args)
        failure = json.loads((self.args.output / "controller_failure.json").read_text())
        self.assertEqual(failure["state"], "failed")
        self.assertEqual(failure["worker_exit_code"], 0)

    def test_foreign_marker_bindings_fail_even_when_file_hashes_match(self):
        plan = self.fixture()
        marker = self.args.output / "case_completion" / f"{plan['case_ids'][0]}.toml"
        original = C.read_toml(marker)
        for field, value in (("case_id", plan["case_ids"][1]),
                             ("run_sha256", "a" * 64), ("population_case_index", 2)):
            with self.subTest(field=field):
                write_toml(marker, original | {field: value})
                with self.assertRaises(ValueError):
                    C.verify_artifacts(self.args, plan, True)
        write_toml(marker, original)

    def test_corrupt_state_and_receipt_hashes_fail(self):
        plan = self.fixture()
        identifier = plan["case_ids"][0]
        state = self.args.output / "states" / f"{identifier}.jls.gz"
        original = state.read_bytes()
        state.write_bytes(original + b"corrupt")
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)
        state.write_bytes(original)
        self.rewrite(self.args.output / "cases" / f"{identifier}.toml", dict(payload_errors=2))
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_state_cannot_escape_or_alias_another_case(self):
        plan = self.fixture()
        first, second = plan["case_ids"]
        outside = self.root / "outside.jls.gz"
        outside.write_bytes(b"outside")
        self.rewrite(self.args.output / "cases" / f"{first}.toml",
                     dict(state_path="../outside.jls.gz", state_sha256=C.digest(outside)))
        self.rebind_receipt_marker(first)
        self.rewrite(self.args.output / "case_completion" / f"{first}.toml",
                     dict(state_sha256=C.digest(outside)))
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_one_case_cannot_reference_another_cases_state(self):
        plan = self.fixture()
        first, second = plan["case_ids"]
        state = self.args.output / "states" / f"{second}.jls.gz"
        self.rewrite(self.args.output / "cases" / f"{first}.toml",
                     dict(state_path=f"states/{second}.jls.gz", state_sha256=C.digest(state)))
        self.rebind_receipt_marker(first)
        self.rewrite(self.args.output / "case_completion" / f"{first}.toml",
                     dict(state_sha256=C.digest(state)))
        self.rebind_summary()
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_unknown_files_or_orphan_states_are_not_silently_ignored(self):
        plan = self.fixture()
        for directory, name in (("cases", "partial.tmp"), ("case_completion", "foreign.txt"),
                                ("states", "foreign.jls.gz")):
            path = self.args.output / directory / name
            path.write_bytes(b"unresolved synthetic artifact")
            with self.subTest(directory=directory), self.assertRaises(ValueError):
                C.verify_artifacts(self.args, plan, True)
            path.unlink()

    def test_missing_markers_and_nonprefix_receipts_are_fatal(self):
        plan = self.fixture()
        identifier = plan["case_ids"][0]
        marker = self.args.output / "case_completion" / f"{identifier}.toml"
        marker.unlink()
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)
        (self.args.output / "cases" / f"{identifier}.toml").unlink()
        (self.args.output / "states" / f"{identifier}.jls.gz").unlink()
        self.rewrite(self.args.output / "progress.toml", dict(completed_cases=1, status="paused"))
        (self.args.output / "completion.toml").unlink()
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, False)

    def test_source_snapshot_and_live_source_corruption_are_fatal(self):
        plan = self.fixture()
        source = self.runner / "iris_campaign.jl"
        snapshot = self.args.output / "source_snapshot" / C.digest(source)
        original = snapshot.read_bytes()
        snapshot.write_bytes(original + b"changed")
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)
        snapshot.write_bytes(original)
        source.write_bytes(original + b"changed")
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_source_closure_cannot_be_removed_even_after_rebinding_child_hashes(self):
        plan = self.fixture()
        self.rewrite(self.args.output / "run.toml", dict(sources={}))
        self.rebind_run_hash()
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_foreign_progress_registration_is_fatal(self):
        plan = self.fixture()
        path = self.args.output / "progress.toml"
        original = C.read_toml(path)
        for field, value in (("source_commit", "a" * 40), ("hydrophone", 2),
                             ("rate", "1/4"), ("completed_cases", 1),
                             ("population_complete", True), ("case_end", 3)):
            with self.subTest(field=field):
                write_toml(path, original | {field: value})
                with self.assertRaises(ValueError):
                    C.verify_artifacts(self.args, plan, True)
        write_toml(path, original)

    def test_foreign_summary_is_rejected_even_after_rebinding_hash(self):
        plan = self.fixture()
        summary = self.args.output / "summary.toml"
        original = C.read_toml(summary)
        mutations = ({"source_commit": "a" * 40}, {"completed_cases": 1},
                     {"totals": original["totals"] | {"payload_errors": 0}},
                     {"case_receipt_sha256": {plan["case_ids"][0]: "a" * 64}})
        for mutation in mutations:
            with self.subTest(mutation=next(iter(mutation))):
                write_toml(summary, original | mutation)
                self.rewrite(self.args.output / "completion.toml",
                             dict(summary_sha256=C.digest(summary)))
                with self.assertRaises(ValueError):
                    C.verify_artifacts(self.args, plan, True)

    def test_foreign_run_reference_binding_is_fatal(self):
        plan = self.fixture()
        self.rewrite(self.args.output / "run.toml", dict(reference_sha256="a" * 64))
        # Deliberately no hash rebinding: either registration or receipt binding must reject it.
        with self.assertRaises(ValueError):
            C.verify_artifacts(self.args, plan, True)

    def test_stop_and_both_failure_receipts_block_silent_resume(self):
        self.args.output.mkdir()
        for name in ("STOP", "failure.toml", "controller_failure.json"):
            path = self.args.output / name
            path.write_text("preserved synthetic failure\n")
            with self.subTest(name=name), \
                 patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
                 patch.object(C.subprocess, "Popen") as spawn, \
                 self.assertRaises(ValueError):
                C.run(self.args)
            spawn.assert_not_called()
            self.assertEqual(path.read_text(), "preserved synthetic failure\n")
            path.unlink()

    def test_plan_drift_blocks_before_worker_spawn(self):
        self.args.output.mkdir()
        plan = self.plan()
        (self.args.output / "controller_plan.json").write_text(json.dumps(plan | {"source_commit": "a" * 40}))
        with patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
             patch.object(C.subprocess, "Popen") as spawn, self.assertRaises(ValueError):
            C.run(self.args)
        spawn.assert_not_called()

    @unittest.skipIf(os.name == "nt", "POSIX subprocess flock regression; Windows locking is platform-specific")
    def test_lock_prevents_an_independent_process_and_retains_inode(self):
        # This is a private tempfile lock, never the real numerical route lock.
        source = str(Path(C.__file__).resolve().parent)
        code = ("import sys; sys.path.insert(0,sys.argv[1]); import iris_controller as c; "
                "lock=c.exclusive_lock(sys.argv[2]); lock.__enter__(); lock.__exit__(None,None,None)")
        command = [sys.executable, "-c", code, source, str(self.route)]
        with C.exclusive_lock(self.route):
            inode = self.route.stat().st_ino
            denied = subprocess.run(command, capture_output=True, text=True, timeout=10)
            self.assertNotEqual(denied.returncode, 0)
            self.assertIn("BlockingIOError", denied.stderr)
        allowed = subprocess.run(command, capture_output=True, text=True, timeout=10)
        self.assertEqual(allowed.returncode, 0, allowed.stderr)
        self.assertEqual(self.route.stat().st_ino, inode)

    def test_existing_route_owner_prevents_any_worker_spawn(self):
        with C.exclusive_lock(self.route), \
             patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
             patch.object(C.subprocess, "Popen") as spawn, \
             self.assertRaises(OSError):
            C.run(self.args)
        spawn.assert_not_called()

    def test_terminal_prefix_complete_is_not_full_population(self):
        self.fixture()
        fake = type("Exited", (), {"pid": 12345, "returncode": 0, "poll": lambda self: 0})()
        with patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
             patch.object(C.subprocess, "Popen", return_value=fake):
            C.run(self.args)
        status = json.loads((self.args.output / "status.json").read_text())
        self.assertEqual(status["state"], "complete")
        self.assertEqual(status["completed_cases"], 2)
        self.assertEqual(status["population_total_cases"], 9024)
        self.assertFalse(status["population_complete"])

    def test_bounded_pause_is_retained_as_paused(self):
        self.fixture(count=1, complete=False)
        fake = type("Exited", (), {"pid": 12345, "returncode": 0, "poll": lambda self: 0})()
        with patch.dict(os.environ, DARIA_IRIS_NUMERICAL_LOCK=str(self.route)), \
             patch.object(C.subprocess, "Popen", return_value=fake):
            C.run(self.args)
        status = json.loads((self.args.output / "status.json").read_text())
        self.assertEqual(status["state"], "paused")
        self.assertEqual(status["completed_cases"], 1)
        self.assertFalse(status["population_complete"])
        self.assertFalse((self.args.output / "completion.toml").exists())


if __name__ == "__main__":
    unittest.main()
