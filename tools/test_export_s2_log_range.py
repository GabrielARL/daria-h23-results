"""Generated-byte range-publication tests. No numerical solver or payload scorer."""
import copy
import csv
import hashlib
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

import export_s2_log_range as EXPORT
from test_export_s2_log_partial import toml


class RangeExportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.root, self.destination = self.base / "execution", self.base / "snapshot"
        self.root.mkdir()
        for name in ("cases", "case_completion", "states", "source_snapshot"):
            (self.root / name).mkdir()
        self.runner = self.base / "frozen/experiments/runner"
        self.runner.mkdir(parents=True)
        self.original = self.base / "original"
        self.original.mkdir()
        (self.original / "cases").mkdir(); (self.original / "states").mkdir()
        self.commit = "a" * 40
        self.ids = EXPORT.canonical_population(3)
        self.selected = self.ids[6000:6002]
        self.identity = dict(hydrophone=3, source_commit=self.commit, total_cases=2, case_start=6001,
                            case_end=6002, population_total_cases=9024, scope="case_range", population_complete=False,
                            canonical_population_sha256=EXPORT.digest(("\n".join(self.ids) + "\n").encode()))
        self.sources = {}
        for name in ("s2_log_campaign.jl", "s2_log_controller.py", "run_julia.sh"):
            path = self.runner / name
            path.write_bytes(("generated source " + name).encode())
            self.add_source(name, path)
        self.source_shas = {name: self.sources[name]["sha256"] for name in self.sources}
        reference = self.base / "reference.csv"
        ref_fields = ("case_id", "configuration", "pilot_id", "capture", "hydrophone", "snr_db", "frame",
                      "snapshot", "payload_seed", "noise_seed", "payload_bits", "capture_sha256", "payload_sha256",
                      "transmitted_sha256", "replayed_sha256", "noise_sha256", "received_sha256", "corrected_sha256")
        self.ref_rows = {}
        with reference.open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=ref_fields); writer.writeheader()
            for identifier in self.ids:
                p, snr, capture, _, frame = identifier.split("-")
                row = dict(case_id=identifier, configuration=f"n1024-{p}", pilot_id=p, capture=int(capture[3:]),
                           hydrophone=3, snr_db=int(snr[3:]), frame=int(frame[1:]), snapshot=1, payload_seed=1,
                           noise_seed=2, payload_bits=EXPORT.PAYLOAD_BITS[p])
                row.update({field: "b" * 64 for field in ref_fields if field.endswith("_sha256")})
                writer.writerow(row); self.ref_rows[identifier] = row
        self.add_source("reference-scaffold/reference", reference)
        self.config = dict(formula="2log1p(E/2)", weight_formula="2/(2+E)", iterations=50,
                           early_stop_on_accepted=False, fit_scale=1., fixed_derivative_matching_constant=2.,
                           loss_identity="log_expected_residual_energy_derivative_matched",
                           pseudo_huber_delta="not present or used; explicit fixed logarithmic loss configuration",
                           channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10,
                           coordinate=dict(beta=.8, rho=3., channel_anchor_weight=4., channel_smoothness_weight=.2,
                                           expected_variance_weight=1.), prior_gain_real=[.1] * 4,
                           prior_gain_imag=[.2] * 4, prior_precision=[1.] * 4,
                           prior_sha256=EXPORT.prior_digest([.1] * 4, [.2] * 4, [1.] * 4))
        self.receipts = []
        for index, identifier in enumerate(self.selected, 6001):
            state = b"synthetic portable state, not deserialized " + identifier.encode()
            (self.root / f"states/{identifier}.jls").write_bytes(state)
            identity = self.ref_rows[identifier] | dict(reference_match=True, reference_power=1., noise_power=1e-3,
                                                      graph_sha256="c" * 64)
            self.receipts.append(dict(case_id=identifier, population_case_index=index, source_commit=self.commit,
                attempt_id=EXPORT.ATTEMPT, status="complete", numerical_status="passed", iterations_run=50,
                state_persisted_before_payload_scoring=True, configuration=copy.deepcopy(self.config),
                input_identity=identity, state_path=f"states/{identifier}.jls", state_sha256=EXPORT.digest(state),
                input_sha256="d" * 64, word_sha256="e" * 64, payload_errors=2, payload_bits=2024,
                crc_valid=False, syndrome=1, known_bits_valid=True, strict_accepted=False, false_accept=False,
                origin="new_frozen_s2log_solve", timing_eligible=True, complete_decode_seconds=.3,
                complete_allocated_bytes=123))
        imported = self.receipts[1]
        identifier = imported["case_id"]
        original_state = self.original / f"states/{identifier}.jls"
        original_state.write_bytes(b"original synthetic state")
        self.add_source("reference/state/" + identifier, original_state)
        original_receipt = dict(case_id=identifier, input_sha256=imported["input_sha256"],
                                input_identity=imported["input_identity"], candidate_configuration=imported["configuration"],
                                candidate=dict(state_path=f"states/{identifier}.jls", state_sha256=EXPORT.file_digest(original_state),
                                               word_sha256=imported["word_sha256"]))
        original_path = self.original / f"cases/{identifier}.toml"
        original_path.write_bytes(toml(original_receipt))
        self.add_source("reference/receipt/" + identifier, original_path)
        self.original_receipt = original_receipt
        imported.update(origin="authenticated_original_log_import", timing_eligible=False,
                        complete_decode_seconds=0., complete_allocated_bytes=0,
                        original_receipt_sha256=EXPORT.file_digest(original_path),
                        original_state_sha256=EXPORT.file_digest(original_state))
        self.original_summary = dict(paired_case_differences=[dict(case_id=identifier, log={
            k: imported[k] for k in ("payload_errors", "payload_bits", "syndrome", "crc_valid", "known_bits_valid",
                                    "word_sha256")})])
        self.original_summary["paired_case_differences"][0]["log"]["state_sha256"] = imported["original_state_sha256"]
        # The legacy test helper intentionally handles dictionaries only, not
        # TOML arrays of tables. Emit this single generated score table explicitly.
        summary_bytes = ("[[paired_case_differences]]\ncase_id = " + json.dumps(identifier)
                         + "\n[paired_case_differences.log]\n").encode()
        summary_bytes += toml(self.original_summary["paired_case_differences"][0]["log"])
        (self.original / "summary.toml").write_bytes(summary_bytes)
        self.run = self.identity | dict(attempt_id=EXPORT.ATTEMPT, case_ids=self.selected, iterations=50,
            numerical_threads=1, early_stop_on_accepted=False, sources=self.sources, hostname="synthetic",
            timing_boundary="synthetic; no speed claim", reference=dict(root=str(self.original),
                pins={"summary.toml": EXPORT.file_digest(self.original / "summary.toml")}, cases={identifier: dict(
                receipt_sha256=imported["original_receipt_sha256"], state_sha256=imported["original_state_sha256"])}))
        self.plan = self.identity | dict(output=str(self.root), runner_dir=str(self.runner), source_sha256=self.source_shas)
        self.status_extra = {}
        self.progress_extra = {}
        self.summary_extra = {}
        self.completion_extra = {}
        (self.root / "worker.log").write_bytes(b"synthetic successful worker log\n")
        self.write_all()

    def add_source(self, label, path):
        sha = EXPORT.file_digest(path)
        snapshot = "source_snapshot/" + sha
        (self.root / snapshot).write_bytes(path.read_bytes())
        self.sources[label] = dict(path=str(path), sha256=sha, snapshot=snapshot)

    def write_all(self):
        (self.root / "run.toml").write_bytes(toml(self.run))
        run_sha = EXPORT.file_digest(self.root / "run.toml")
        hashes = {}
        for receipt in self.receipts:
            receipt["run_sha256"] = run_sha
            identifier = receipt["case_id"]
            data = toml(receipt)
            (self.root / f"cases/{identifier}.toml").write_bytes(data)
            hashes[identifier] = EXPORT.digest(data)
            marker = {k: receipt[k] for k in ("case_id", "population_case_index", "run_sha256", "state_sha256")}
            marker["receipt_sha256"] = hashes[identifier]
            (self.root / f"case_completion/{identifier}.toml").write_bytes(toml(marker))
        self.progress = self.identity | dict(status="complete", completed_cases=2, imported_cases=1) | self.progress_extra
        self.summary = self.identity | dict(status="complete", completed_cases=2, run_sha256=run_sha,
            imported_cases=1, case_receipt_sha256=hashes, totals=dict(cases=2, payload_errors=4, payload_bits=4048,
            exact_payloads=0, strict_successes=0, false_accepts=0)) | self.summary_extra
        summary_bytes = toml(self.summary)
        self.completion = self.identity | dict(status="complete", completed_cases=2, run_sha256=run_sha,
            completed_utc="2026-12-12T06:00:00", summary_sha256=EXPORT.digest(summary_bytes)) | self.completion_extra
        completion_bytes = toml(self.completion)
        self.status = self.identity | dict(status="complete", completed_cases=2, worker_exit_code=0,
            completion_sha256=EXPORT.digest(completion_bytes), worker_completion=self.completion,
            worker_progress=self.progress) | self.status_extra
        for name, doc in (("controller_plan.json", self.plan), ("controller_launch.json", self.status), ("status.json", self.status)):
            (self.root / name).write_text(json.dumps(doc))
        (self.root / "progress.toml").write_bytes(toml(self.progress))
        (self.root / "summary.toml").write_bytes(summary_bytes)
        (self.root / "completion.toml").write_bytes(completion_bytes)

    def export(self):
        with patch.object(EXPORT.subprocess, "check_output", return_value=self.commit + "\n"), \
             patch.object(EXPORT.subprocess, "run") as git_diff, patch("sys.stdout", new=io.StringIO()):
            result = EXPORT.export(self.root, self.destination)
        git_diff.assert_called_once()
        return result

    def test_valid_terminal_subrange_portable_nonstate_archives_and_192_cells(self):
        result = self.export()
        self.assertEqual((result["completed_cases"], result["total_cases"], result["population_total_cases"]), (2, 2, 9024))
        self.assertTrue(result["range_complete"]); self.assertIs(result["population_complete"], False)
        self.assertEqual((result["new_solve_cases"], result["imported_cases"]), (1, 1))
        self.assertFalse((self.destination / "ber_vs_snr.csv").exists())
        self.assertEqual(len(result["excluded_raw_reference_states"]), 1)
        manifest = json.loads((self.destination / "SHA256.json").read_text())
        for name, sha in manifest["files"].items():
            self.assertEqual(EXPORT.file_digest(self.destination / name), sha)
        for name, entries in manifest["archives"].items():
            with tarfile.open(self.destination / name) as archive:
                self.assertEqual(set(archive.getnames()), set(entries))
                for member in archive:
                    self.assertEqual(EXPORT.digest(archive.extractfile(member).read()), entries[member.name])
                    self.assertFalse(member.name.endswith(".jls"))
        omitted_sha = next(iter(result["excluded_raw_reference_states"].values()))
        self.assertNotIn("source_snapshot/" + omitted_sha, manifest["archives"]["source_snapshot.tar.gz"])
        with (self.destination / "frames.csv").open() as stream:
            self.assertEqual([r["population_case_index"] for r in csv.DictReader(stream)], ["6001", "6002"])
        with (self.destination / "cells.csv").open() as stream:
            cells = list(csv.DictReader(stream))
        self.assertEqual(len(cells), 192)
        self.assertEqual(sum(r["status"] == "partial" for r in cells), 1)
        self.assertEqual(sum(r["status"] == "not_in_range" for r in cells), 191)
        self.assertEqual(sum(int(r["completed_frames"]) for r in cells), 2)

    def test_range_identity_drift_rejected_in_every_document(self):
        for name in ("run.toml", "controller_plan.json", "status.json", "progress.toml", "summary.toml", "completion.toml", "controller_launch.json"):
            with self.subTest(name=name):
                original = (self.root / name).read_bytes()
                doc = json.loads(original) if name.endswith("json") else __import__("tomllib").loads(original.decode())
                doc["case_start"] = 6000
                (self.root / name).write_bytes(json.dumps(doc).encode() if name.endswith("json") else toml(doc))
                with self.assertRaises(ValueError): self.export()
                (self.root / name).write_bytes(original)

    def test_population_complete_not_allowed(self):
        self.run["population_complete"] = True; self.write_all()
        with self.assertRaisesRegex(ValueError, "range identity"): self.export()

    def test_wrong_canonical_registration_rejected(self):
        self.run["case_ids"] = list(reversed(self.selected)); self.write_all()
        with self.assertRaisesRegex(ValueError, "population or attempt"): self.export()

    def test_wrong_population_hash_rejected(self):
        self.run["canonical_population_sha256"] = "0" * 64; self.write_all()
        with self.assertRaisesRegex(ValueError, "range identity"): self.export()

    def test_terminal_exit_or_incomplete_rejected(self):
        for changes in ({"worker_exit_code": 1}, {"status": "running"}, {"completed_cases": 1}):
            with self.subTest(changes=changes):
                self.status_extra = changes; self.write_all()
                with self.assertRaises(ValueError): self.export()

    def test_terminal_summary_hash_rejected(self):
        (self.root / "summary.toml").write_bytes(b"tampered=true\n")
        with self.assertRaises((ValueError, KeyError)): self.export()

    def test_terminal_totals_and_receipt_map_rejected(self):
        for changes in ({"totals": self.summary["totals"] | {"payload_errors": 3}}, {"case_receipt_sha256": {}}):
            with self.subTest(changes=changes):
                self.summary_extra = changes; self.write_all()
                with self.assertRaisesRegex(ValueError, "totals differ|hash map differs"): self.export()

    def test_wrong_canonical_case_index_rejected(self):
        self.receipts[0]["population_case_index"] = 1; self.write_all()
        with self.assertRaisesRegex(ValueError, "Canonical case index"): self.export()

    def test_corrupt_marker_rejected(self):
        (self.root / f"case_completion/{self.selected[0]}.toml").write_bytes(toml(dict(case_id="foreign")))
        with self.assertRaisesRegex(ValueError, "Canonical case index"): self.export()

    def test_corrupt_state_rejected(self):
        (self.root / self.receipts[0]["state_path"]).write_bytes(b"tampered")
        with self.assertRaisesRegex(ValueError, "Saved state hash mismatch"): self.export()

    def test_foreign_receipt_source_rejected(self):
        self.receipts[0]["source_commit"] = "f" * 40; self.write_all()
        with self.assertRaisesRegex(ValueError, "receipt/marker/run"): self.export()

    def test_fixed_configuration_and_prior_hash_rejected(self):
        self.receipts[0]["configuration"]["coordinate"]["rho"] = 4; self.write_all()
        with self.assertRaisesRegex(ValueError, "Frozen configuration"): self.export()
        self.receipts[0]["configuration"] = copy.deepcopy(self.config)
        self.receipts[0]["configuration"]["prior_gain_real"][0] = 9; self.write_all()
        with self.assertRaisesRegex(ValueError, "Prior hash"): self.export()

    def test_authenticated_waveform_identity_not_only_axes_rejected(self):
        self.receipts[0]["input_identity"]["received_sha256"] = "f" * 64; self.write_all()
        with self.assertRaisesRegex(ValueError, "reference mismatch: received_sha256"): self.export()

    def test_noise_normalization_rejected(self):
        self.receipts[0]["input_identity"]["noise_power"] = .1; self.write_all()
        with self.assertRaisesRegex(ValueError, "Noise normalization"): self.export()

    def test_invalid_payload_count_and_flags_rejected(self):
        for changes in ({"payload_errors": -1}, {"payload_bits": 99}, {"strict_accepted": True}):
            with self.subTest(changes=changes):
                original = copy.deepcopy(self.receipts[0]); self.receipts[0].update(changes); self.write_all()
                with self.assertRaises(ValueError): self.export()
                self.receipts[0] = original

    def test_import_lineage_timing_and_identity_rejected(self):
        for changes in ({"original_receipt_sha256": "0" * 64}, {"timing_eligible": True},
                        {"complete_decode_seconds": 1}, {"input_sha256": "f" * 64}):
            with self.subTest(changes=changes):
                original = copy.deepcopy(self.receipts[1]); self.receipts[1].update(changes); self.write_all()
                with self.assertRaises(ValueError): self.export()
                self.receipts[1] = original

    def test_imported_score_matches_pinned_original_summary(self):
        self.receipts[1]["payload_errors"] = 3
        self.write_all()
        with self.assertRaisesRegex(ValueError, "pinned-summary score"): self.export()

    def test_frozen_and_live_sources_rejected(self):
        entry = self.sources["s2_log_campaign.jl"]
        for path in (Path(entry["path"]), self.root / entry["snapshot"]):
            with self.subTest(path=path):
                original = path.read_bytes(); path.write_bytes(b"tampered")
                with self.assertRaisesRegex(ValueError, "Live/frozen source"): self.export()
                path.write_bytes(original)

    def test_foreign_extra_or_missing_cases_rejected(self):
        extra = self.root / "cases/foreign.toml"; extra.write_bytes(b"foreign=true")
        with self.assertRaisesRegex(ValueError, "directory coverage"): self.export()
        extra.unlink()
        (self.root / f"case_completion/{self.selected[0]}.toml").unlink()
        with self.assertRaisesRegex(ValueError, "directory coverage"): self.export()

    def test_failure_and_existing_destination_rejected(self):
        failure = self.root / "failure.toml"; failure.write_bytes(b"failed=true")
        with self.assertRaisesRegex(ValueError, "failure receipt"): self.export()
        failure.unlink(); self.destination.mkdir(); (self.destination / "keep").write_bytes(b"preserved")
        with self.assertRaisesRegex(ValueError, "Destination already exists"): self.export()
        self.assertEqual((self.destination / "keep").read_bytes(), b"preserved")

    def test_source_path_traversal_rejected(self):
        self.sources["s2_log_campaign.jl"]["snapshot"] = "../outside"; self.write_all()
        with self.assertRaisesRegex(ValueError, "source snapshot path"): self.export()

    def test_full_population_rejected_by_range_interface(self):
        self.run.update(case_start=1, case_end=9024); self.write_all()
        with self.assertRaisesRegex(ValueError, "proper canonical subrange"): self.export()

    def test_source_commit_changed_rejected(self):
        with patch.object(EXPORT.subprocess, "check_output", return_value="f" * 40 + "\n"):
            with self.assertRaisesRegex(ValueError, "runner commit"): EXPORT.export(self.root, self.destination)


if __name__ == "__main__":
    unittest.main()
