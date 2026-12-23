"""Metadata/scheduler tests only: no receiver, physical arrays or saved states."""
import copy
import gzip
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile
import tomllib
import unittest
from unittest import mock

import shard_policy as P
import shard_controller as C
import review_predecessors as R

HERE = Path(__file__).resolve().parent
DISPATCH = HERE.parent.parent
REPO = DISPATCH.parents[3]


def assignment(shard=1):
    return P.binding(DISPATCH, shard, P.OWNERS[shard], P.OWNERS[shard])


def run_record(shard=1):
    return dict(assignment(shard), N=2048, rate="1/4", population_cases=9024, threads=1,
                source_commit="a" * 40, numerical_lock_path="C:/registered/numerical.lock",
                **{"input_" + name + "_sha256": P.INPUT_PINS[name] for name in ("completion", "provenance", "reference")})


class PolicyTests(unittest.TestCase):
    def test_partition_exact_and_disjoint(self):
        one, two = set(P.assigned(1)), set(P.assigned(2))
        self.assertEqual(len(one), 4512)
        self.assertFalse(one & two)
        self.assertEqual(one | two, set(range(1, 9025)))

    def test_all_ordinals_preserve_capture_and_pilot(self):
        ids = [P.case_id(i) for i in range(1, 9025)]
        self.assertEqual(len(set(ids)), 9024)
        for shard, captures in ((1, (1, 2)), (2, (3, 4))):
            for index in P.assigned(shard):
                self.assertIn(int(P.case_id(index).split("-red")[1].split("-")[0]), captures)
        self.assertEqual(P.case_id(1505), "p025-snr00-red3-h1-f01")
        self.assertEqual(P.case_id(9024), "p15-snr30-red4-h1-f47")

    def test_actual_owner_not_thinkpad_or_other_host(self):
        assignment(1)
        assignment(2)
        for actual in ("gabiel-ThinkPad-L440", P.OWNERS[2]):
            with self.assertRaises(ValueError):
                P.binding(DISPATCH, 1, P.OWNERS[1], actual)

    def test_active_plan_hash_not_old_queue(self):
        with tempfile.TemporaryDirectory(dir=HERE) as directory:
            path = Path(directory)
            (path / "ACTIVE_QUEUE.json").write_text(json.dumps(dict(kind="old_parent_queue")))
            with self.assertRaises(ValueError):
                P.binding(path, 1, P.OWNERS[1], P.OWNERS[1])

    def test_indices_reject_foreign_full_population_duplicate_bool(self):
        for bad in ([1505], list(range(1, 9025)), [1, 1], [2, 1], [True], [], [1.0]):
            with self.subTest(bad=str(bad)[:30]), self.assertRaises(ValueError):
                P.validate_indices(1, bad)

    def test_preflight_four_owned_low_high_cases(self):
        self.assertEqual(P.preflight_indices(1), [1, 706, 6017, 6722])
        self.assertEqual(P.preflight_indices(2), [1505, 2210, 7521, 8226])
        for shard in (1, 2):
            self.assertEqual(P.validate_indices(shard, P.preflight_indices(shard)), P.preflight_indices(shard))

    def test_run_reject_legacy_identity_change(self):
        good = run_record()
        P.validate_run(good, assignment())
        for field, value in (("hydrophone", 2), ("assigned_cases", 9024), ("shard", True),
                             ("input_reference_sha256", "f" * 64), ("legacy_run_sha256", "f" * 64)):
            bad = copy.deepcopy(good)
            bad[field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                P.validate_run(bad, assignment())

    def test_chunk_never_fills_other_owners_gap(self):
        self.assertEqual(P.chunk(1, set(range(1, 1504)), 47), [1504])
        self.assertEqual(P.chunk(1, set(range(1, 1505)), 47)[0], 3009)
        self.assertEqual(P.chunk(2, set(range(1505, 3008)), 47), [3008])
        self.assertEqual(P.chunk(2, set(range(1505, 3009)), 47)[0], 4513)

    def test_resume_missing_case_only_within_assigned_set(self):
        done = set(P.assigned(2)) - {4513, 7521}
        self.assertEqual(P.pending(2, done), [4513, 7521])
        self.assertEqual(P.chunk(2, done, 47), [4513])
        with self.assertRaises(ValueError):
            P.pending(2, done | {1})

    def test_iris_requires_exact_assigned_4512_not9024(self):
        P.require_iris_predecessor(2, P.assigned(2))
        for bad in (P.assigned(2)[:-1], list(range(1, 9025)), P.assigned(1)):
            with self.assertRaises(ValueError):
                P.require_iris_predecessor(2, bad)

    def test_disk_budget_uses4512_and_10gib(self):
        measurements = {name: dict(max_state_bytes=100, peak_rss_bytes=1000) for name in ("daria", "iris")}
        budget = P.storage_budget(2, measurements, P.RESERVE + 2**30, 2**20)
        self.assertEqual(budget["planned_cases_per_receiver"], 4512)
        self.assertEqual(budget["two_receivers_assigned_population_estimated_bytes"], 4512 * 2 * (200 + 2**20))
        with self.assertRaises(ValueError):
            P.storage_budget(1, measurements, P.RESERVE, 0)

    def test_manifest_lists_roundtrip_without_legacy_rebinding(self):
        record = dict(run_record(), files=[dict(path="C:\\source.py", sha256="a" * 64)])
        self.assertEqual(tomllib.loads(C.manifest_text(record)), record)

    def test_regular_rejects_symlinked_parent(self):
        with tempfile.TemporaryDirectory(dir=HERE) as directory:
            root = Path(directory)
            (root / "real").mkdir()
            (root / "real/file").write_text("evidence")
            (root / "alias").symlink_to(root / "real", target_is_directory=True)
            with self.assertRaises(ValueError):
                P.sha(root / "alias/file")


class PublishedMetadataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = DISPATCH / "acknowledgements/acer/r14-h1-inputs-20261218-001"
        cls.references = tomllib.loads(gzip.decompress((root / "reference.toml.gz").read_bytes()).decode())["cases"]
        with tarfile.open(root / "receipts-and-source.tar.gz") as archive:
            cls.input_receipt = tomllib.loads(archive.extractfile("cases/p025-snr00-red1-h1-f01.toml").read().decode())

    def receipt(self, index=1, receiver="daria"):
        identity = copy.deepcopy(self.references[P.case_id(index)])
        identity.update(population_case_index=index, hydrophone=1,
                        **{name + "_sha256": P.INPUT_PINS[name] for name in ("completion", "provenance", "reference")})
        # Synthetic solver metadata over authentic published INPUT identity;
        # this is a schema test, not a newly measured BER/receiver result.
        return dict(N=2048, rate="1/4", case_id=P.case_id(index), case_index=index, receiver=receiver,
                    source_commit="a" * 40, run_sha256="b" * 64, status="complete", input_identity=identity,
                    lossless_readback=True, state_persisted_before_payload_scoring=True, native_optimized_exact=True,
                    payload_bits=identity["payload_bits"], payload_errors=0, state_bytes=100,
                    syndrome=0, crc_valid=True, known_bits_valid=True, strict_accepted=True, false_accept=False,
                    iterations_run=50)

    def test_real_input_schema_matches_population(self):
        row = self.input_receipt
        self.assertEqual(row["population_case_index"], 1)
        self.assertEqual(row["canonical_identity"], self.references[P.case_id(1)])
        self.assertNotIn("population_case_index", self.references[P.case_id(1)])
        self.assertEqual(len(self.references), 9024)

    def test_receipt_enriched_identity_accepted(self):
        self.assertEqual(P.validate_rows([self.receipt()], run_record(), "b" * 64, "daria", self.references), {1})

    def test_five_physical_hashes_independently_rejected(self):
        for name in ("payload", "transmitted", "replayed", "noise", "received"):
            row = self.receipt()
            row["input_identity"][name + "_sha256"] = "f" * 64
            with self.subTest(name=name), self.assertRaises(ValueError):
                P.validate_rows([row], run_record(), "b" * 64, "daria", self.references)

    def test_score_schedule_and_registration_changes_rejected(self):
        changes = [("case_index", True), ("receiver", "iris"), ("run_sha256", "f" * 64),
                   ("iterations_run", 49), ("payload_errors", True), ("payload_errors", 99999),
                   ("payload_bits", 1), ("strict_accepted", False), ("false_accept", True),
                   ("lossless_readback", False), ("state_bytes", 0)]
        for key, value in changes:
            row = self.receipt()
            row[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                P.validate_rows([row], run_record(), "b" * 64, "daria", self.references)

    def test_cross_owner_receipt_and_duplicate_rejected(self):
        for rows in ([self.receipt(1505)], [self.receipt(), self.receipt()]):
            with self.assertRaises(ValueError):
                P.validate_rows(rows, run_record(), "b" * 64, "daria", self.references)


class PublishedPredecessorTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir=HERE)
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.catalog = R.catalog()
        for code in ("R12", "R14"):
            packet = self.catalog[code]
            target = self.root / code
            target.mkdir()
            for name in packet["files"]:
                # Read exact already published small metadata/aggregate blobs;
                # no checkout mutation or numerical objects are involved.
                data = subprocess.check_output(["git", "-C", str(REPO), "show",
                                                self.catalog["publication_commit"] + ":" + packet["relative_path"] + "/" + name])
                (target / name).write_bytes(data)

    def test_exact_existing_published_h2_packets_all4_jobs(self):
        for rate in ("R12", "R14"):
            for receiver in ("daria", "iris"):
                review = R.review(self.root / rate, rate, receiver)
                self.assertTrue(R.validate_record(review))
                self.assertFalse(review["fresh_state_audit"])
                self.assertEqual(review["completed_cases"], 9024)

    def test_changed_count_or_csv_rejected_even_if_still_complete(self):
        for rate in ("R12", "R14"):
            path = self.root / rate / "progress.json"
            original = path.read_bytes()
            path.write_bytes(original + b"\n")
            with self.assertRaises(ValueError):
                R.review(self.root / rate, rate, "daria")

    def test_review_cannot_upgrade_to_fresh_state_audit(self):
        record = R.review(self.root / "R12", "R12", "daria")
        record["fresh_state_audit"] = True
        with self.assertRaises(ValueError):
            R.validate_record(record)

    def test_acer_unknown_checkpoint_not_supported(self):
        with self.assertRaises(ValueError):
            R.review(self.root / "R12", "R99", "iris")

    def ack(self):
        run = run_record()
        proofs = []
        for rate in ("R12", "R14"):
            for receiver in ("daria", "iris"):
                record = R.review(self.root / rate, rate, receiver)
                path = self.root / (rate + "-" + receiver + "-review.json")
                path.write_text(json.dumps(record))
                proofs.append(dict(path=str(path), sha256=P.sha(path), job_id=record["job_id"]))
        return dict(schema_version=1, status="authorized", launch_authorized=True, actual_hostname=P.OWNERS[1],
                    **{key: run[key] for key in ("owner", "shard", "job_ids", "assignment_plan_sha256", "active_queue_sha256")},
                    run_sha256="b" * 64, readiness_sha256="c" * 64, source_commit=run["source_commit"],
                    numerical_lock_path=run["numerical_lock_path"], same_lock_as_predecessors_verified=True,
                    current_worker_count=0, threads=1, authorization_reference="UNIT TEST ONLY - not a real authorization",
                    predecessor_proofs=proofs)

    def test_ack_accepts_only_exact_historical_h2_adapter(self):
        self.assertTrue(P.validate_host_ack(self.ack(), run_record(), "b" * 64, "c" * 64, P.OWNERS[1]))

    def test_ack_rejects_wrong_host_bool_resource_and_lock(self):
        for key, value in (("actual_hostname", P.OWNERS[2]), ("schema_version", True), ("threads", True),
                           ("current_worker_count", False), ("same_lock_as_predecessors_verified", False),
                           ("numerical_lock_path", "C:/arbitrary/new-lock"), ("launch_authorized", False),
                           ("run_sha256", "f" * 64), ("readiness_sha256", "f" * 64), ("source_commit", "f" * 40)):
            record = self.ack()
            record[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                P.validate_host_ack(record, run_record(), "b" * 64, "c" * 64, P.OWNERS[1])


class PreflightImportTests(unittest.TestCase):
    def test_same_run_import_preserves_attempts_and_counts_once(self):
        with tempfile.TemporaryDirectory(dir=HERE) as directory:
            root = Path(directory)
            by_receiver = {}
            for receiver in ("daria", "iris"):
                records = []
                for index in P.preflight_indices(2):
                    identity = P.case_id(index)
                    source = root / ("preflight-" + receiver)
                    for name in ("cases", "completion", "attempts", "states"):
                        (source / name).mkdir(parents=True, exist_ok=True)
                    attempt = dict(case_id=identity, case_index=index, receiver=receiver, run_sha256="b" * 64)
                    (source / "attempts" / (identity + ".toml")).write_text("\n".join(k + " = " + json.dumps(v) for k, v in attempt.items()))
                    (source / "cases" / (identity + ".toml")).write_text("synthetic receipt bytes")
                    (source / "completion" / (identity + ".toml")).write_text("synthetic marker bytes")
                    (source / "states" / (identity + ".jls.xz")).write_bytes(b"synthetic fixture, not a receiver saved state")
                    records.append(dict(case_id=identity, case_index=index, state_path="states/" + identity + ".jls.xz"))
                by_receiver[receiver] = records
            with mock.patch.object(C, "rows", side_effect=lambda base, root, run, run_sha, references, receiver, **kw:
                                   (by_receiver[receiver], set(P.preflight_indices(2)))):
                first = C.import_preflight(None, root, run_record(2), "b" * 64, {})
                second = C.import_preflight(None, root, run_record(2), "b" * 64, {})
            self.assertEqual(first, second)
            self.assertEqual(first["remaining_new_cases_per_receiver"], 4508)
            for receiver in ("daria", "iris"):
                attempts = list((root / receiver / "attempts").glob("*.toml"))
                completions = list((root / receiver / "completion").glob("*.toml"))
                self.assertEqual(len(attempts), 4)
                self.assertEqual(len(attempts) - len(completions), 0)

    def test_required_runtime_closure_includes_dynamic_policy_catalog(self):
        source = (HERE / "shard_controller.py").read_text()
        self.assertIn('HERE / "predecessor_packets.json"', source)
        self.assertIn('"review_predecessors.py", "predecessor_packets.json"', source)
        self.assertIn('*HERE.glob("*.jl")', source)


if __name__ == "__main__":
    unittest.main()
