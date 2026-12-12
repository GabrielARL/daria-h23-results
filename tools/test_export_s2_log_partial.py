"""Generated-byte tests for partial publication; no numerical solver is used."""
import copy
import csv
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("export_s2_log_partial", Path(__file__).with_name("export_s2_log_partial.py"))
EXPORT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EXPORT)


def toml(document):
    lines = []
    def table(value, prefix=()):
        if prefix:
            lines.append("[" + ".".join(json.dumps(key) for key in prefix) + "]")
        for key, item in value.items():
            if not isinstance(item, dict):
                lines.append(f"{json.dumps(key)} = {json.dumps(item)}")
        for key, item in value.items():
            if isinstance(item, dict):
                table(item, prefix + (key,))
    table(document)
    return ("\n".join(lines) + "\n").encode()


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.root = self.base / "run"
        self.root.mkdir()
        self.destination = self.base / "snapshot"
        self.runner = self.base / "source/experiments/runner"
        self.runner.mkdir(parents=True)
        self.source = self.runner / "stub.jl"
        self.source.write_bytes(b"generated source only\n")
        self.sha = hashlib.sha256(self.source.read_bytes()).hexdigest()
        (self.root / "source_snapshot").mkdir()
        (self.root / "source_snapshot/stub").write_bytes(self.source.read_bytes())
        self.commit = "a" * 40
        self.ids = [f"{p}-snr{s:02d}-red{c}-h1-f{f:02d}"
                    for p in ("p025", "p05", "p15") for c in range(1, 5)
                    for s in range(0, 31, 2) for f in range(1, 48)]
        self.run = dict(hydrophone=1, source_commit=self.commit, case_ids=self.ids,
                        total_cases=9024, attempt_id="DARIA-S2LOG-FULLCURVES-20261211-001",
                        iterations=50, early_stop_on_accepted=False, hostname="synthetic",
                        timing_boundary="synthetic no timing claim",
                        sources={"stub": dict(path=str(self.source), snapshot="source_snapshot/stub", sha256=self.sha)})
        self.identity = dict(hydrophone=1, source_commit=self.commit, total_cases=9024)
        self.plan = self.identity | dict(runner_dir=str(self.runner), source_sha256={"stub.jl": self.sha})
        self.status = self.identity | dict(completed_cases=1)
        self.progress = self.identity | dict(completed_cases=1)
        for name in ("anchor.toml", "first_case_independent_audit.toml"):
            (self.root / name).write_bytes(b'status = "synthetic"\n')
        (self.root / "worker.log").write_bytes(b"generated log\n")
        (self.root / "controller_launch.json").write_text("{}\n")
        for directory in ("cases", "case_completion", "states"):
            (self.root / directory).mkdir()
        self.write_metadata()
        self.receipt = self.new_receipt()
        self.write_receipt()

    def write_metadata(self):
        (self.root / "run.toml").write_bytes(toml(self.run))
        (self.root / "controller_plan.json").write_text(json.dumps(self.plan))
        (self.root / "status.json").write_text(json.dumps(self.status))
        (self.root / "progress.toml").write_bytes(toml(self.progress))

    def new_receipt(self):
        identifier = self.ids[0]
        state = b"synthetic Julia-state stand-in; never deserialized\x00\x01"
        (self.root / f"states/{identifier}.jls").write_bytes(state)
        coordinate = dict(beta=.8, rho=3., channel_anchor_weight=4., channel_smoothness_weight=.2,
                          expected_variance_weight=1.)
        config = dict(formula="2log1p(E/2)", weight_formula="2/(2+E)", iterations=50,
                      early_stop_on_accepted=False, coordinate=coordinate,
                      channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10)
        identity = dict(case_id=identifier, pilot_id="p025", snr_db=0, capture=1,
                        hydrophone=1, frame=1, configuration="n1024-p025",
                        reference_match=True, payload_bits=100)
        return dict(case_id=identifier, source_commit=self.commit,
                    run_sha256=EXPORT.file_digest(self.root / "run.toml"),
                    attempt_id=self.run["attempt_id"], status="complete", numerical_status="passed",
                    iterations_run=50, state_persisted_before_payload_scoring=True,
                    configuration=config, state_path=f"states/{identifier}.jls",
                    state_sha256=hashlib.sha256(state).hexdigest(), input_identity=identity,
                    payload_errors=2, payload_bits=100, crc_valid=False, syndrome=1,
                    known_bits_valid=True, strict_accepted=False, false_accept=False,
                    origin="new_frozen_s2log_solve", timing_eligible=True,
                    complete_decode_seconds=.5, complete_allocated_bytes=123,
                    input_sha256="b" * 64, word_sha256="c" * 64)

    def write_receipt(self):
        self.receipt["run_sha256"] = EXPORT.file_digest(self.root / "run.toml")
        identifier = self.receipt["case_id"]
        data = toml(self.receipt)
        (self.root / f"cases/{identifier}.toml").write_bytes(data)
        marker = dict(case_id=identifier, run_sha256=self.receipt["run_sha256"],
                      receipt_sha256=hashlib.sha256(data).hexdigest(), state_sha256=self.receipt["state_sha256"])
        (self.root / f"case_completion/{identifier}.toml").write_bytes(toml(marker))

    def export(self):
        with patch.object(EXPORT.subprocess, "check_output", return_value=self.commit + "\n"), \
             patch.object(EXPORT.subprocess, "run") as git_diff, patch("sys.stdout", new=io.StringIO()):
            EXPORT.export(self.root, self.destination)
        git_diff.assert_called_once()
        return json.loads((self.destination / "snapshot.json").read_text())

    def test_valid_fixed_prefix_archive_and_all_cells(self):
        result = self.export()
        self.assertEqual((result["completed_cases"], result["total_cases"]), (1, 9024))
        self.assertEqual((result["payload_errors"], result["payload_bits"]), (2, 100))
        self.assertFalse(result["large_states_included"])
        self.assertFalse(result["state_deserialization_or_rescoring_in_export"])
        with tarfile.open(self.destination / "receipts.tar.gz") as archive:
            self.assertEqual(set(archive.getnames()), {f"cases/{self.ids[0]}.toml", f"case_completion/{self.ids[0]}.toml"})
        with (self.destination / "cells.csv").open() as stream:
            cells = list(csv.DictReader(stream))
        self.assertEqual(len(cells), 192)
        self.assertEqual(sum(row["status"] == "partial" for row in cells), 1)
        self.assertEqual(sum(row["status"] == "not_run" for row in cells), 191)
        self.assertEqual(cells[0]["ber_observed"], "0.02")
        manifest = json.loads((self.destination / "SHA256.json").read_text())
        self.assertEqual(manifest["archive_members"], 2)
        self.assertEqual(len(manifest["files"]), 13)
        for name, sha in manifest["files"].items():
            self.assertEqual(EXPORT.file_digest(self.destination / name), sha)

    def test_h2_export_allows_missing_h1_only_metadata(self):
        (self.root / "anchor.toml").unlink()
        (self.root / "first_case_independent_audit.toml").unlink()
        result = self.export()
        self.assertEqual(result["completed_cases"], 1)
        self.assertFalse((self.destination / "anchor.toml").exists())
        self.assertFalse((self.destination / "first_case_independent_audit.toml").exists())

    def test_corrupt_marker_rejected(self):
        (self.root / f"case_completion/{self.ids[0]}.toml").write_bytes(toml(dict(
            case_id=self.ids[0], run_sha256=self.receipt["run_sha256"], receipt_sha256="0" * 64,
            state_sha256=self.receipt["state_sha256"])))
        with self.assertRaisesRegex(ValueError, "Completion hash mismatch"):
            self.export()

    def test_corrupt_state_rejected(self):
        (self.root / self.receipt["state_path"]).write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Saved state hash mismatch"):
            self.export()

    def test_foreign_identity_rejected(self):
        self.receipt["source_commit"] = "d" * 40
        self.write_receipt()
        with self.assertRaisesRegex(ValueError, "Case registration mismatch"):
            self.export()

    def test_configuration_drift_rejected(self):
        self.receipt["configuration"]["coordinate"]["rho"] = 99.
        self.write_receipt()
        with self.assertRaisesRegex(ValueError, "Frozen configuration differs"):
            self.export()

    def test_wrong_strict_flag_rejected(self):
        self.receipt["strict_accepted"] = True
        self.write_receipt()
        with self.assertRaisesRegex(ValueError, "Acceptance mismatch"):
            self.export()

    def test_nonprefix_or_missing_marker_rejected(self):
        (self.root / f"case_completion/{self.ids[0]}.toml").unlink()
        with self.assertRaises(FileNotFoundError):
            self.export()

    def test_failed_execution_partial_is_published_with_failure_receipt(self):
        (self.root / "failure.toml").write_text(
            f'status = "failed"\nhydrophone = 1\nsource_commit = "{self.commit}"\n'
            'error = "synthetic worker failure"\n')
        result = self.export()
        self.assertTrue(result["failure_receipt_present_at_export"])
        self.assertTrue((self.destination / "failure.toml").exists())

    def test_failed_execution_cannot_be_published_as_complete(self):
        (self.root / "failure.toml").write_text(
            f'status = "failed"\nhydrophone = 1\nsource_commit = "{self.commit}"\n')
        with self.assertRaisesRegex(ValueError, "cannot be published as complete"):
            EXPORT.export(self.root, self.destination, complete=True)

    def test_existing_destination_never_overwritten(self):
        self.destination.mkdir()
        (self.destination / "keep").write_bytes(b"preserved")
        with self.assertRaisesRegex(ValueError, "Destination already exists"):
            self.export()
        self.assertEqual((self.destination / "keep").read_bytes(), b"preserved")

    def test_imported_lineage_and_timing_exclusion(self):
        original = dict(receipt_sha256="e" * 64, state_sha256="f" * 64)
        self.run["reference"] = {"cases": {self.ids[0]: original}}
        self.write_metadata()
        self.receipt.update(origin="authenticated_original_log_import", timing_eligible=False,
                            original_receipt_sha256=original["receipt_sha256"],
                            original_state_sha256=original["state_sha256"])
        self.write_receipt()
        result = self.export()
        self.assertEqual((result["imported_cases"], result["new_solve_cases"]), (1, 0))
        with (self.destination / "frames.csv").open() as stream:
            self.assertEqual(next(csv.DictReader(stream))["timing_eligible"], "False")

    def test_imported_wrong_lineage_rejected(self):
        self.run["reference"] = {"cases": {self.ids[0]: dict(receipt_sha256="e" * 64, state_sha256="f" * 64)}}
        self.write_metadata()
        self.receipt.update(origin="authenticated_original_log_import", timing_eligible=False,
                            original_receipt_sha256="0" * 64, original_state_sha256="f" * 64)
        self.write_receipt()
        with self.assertRaisesRegex(ValueError, "Import lineage mismatch"):
            self.export()

    def test_status_progress_lag_uses_smaller_fixed_boundary(self):
        self.status["completed_cases"] = 2
        self.progress["completed_cases"] = 1
        self.write_metadata()
        result = self.export()
        self.assertEqual(result["completed_cases"], 1)
        self.assertEqual(result["last_case"], self.ids[0])
        self.assertEqual(json.loads((self.destination / "status.json").read_text())["completed_cases"], 2)

    def terminal_fixture(self):
        identity = self.identity | dict(status="complete", completed_cases=9024,
                                       run_sha256=EXPORT.file_digest(self.root / "run.toml"))
        summary = identity | dict(imported_cases=12)
        summary_bytes = toml(summary)
        completion = identity | dict(completed_utc="2026-12-11T20:19:35.744",
                                     summary_sha256=hashlib.sha256(summary_bytes).hexdigest())
        completion_bytes = toml(completion)
        files = {"run.toml": (self.root / "run.toml").read_bytes(),
                 "summary.toml": summary_bytes, "completion.toml": completion_bytes}
        status = self.identity | dict(status="complete", completed_cases=9024, worker_exit_code=0,
                                     completion_sha256=hashlib.sha256(completion_bytes).hexdigest(),
                                     worker_completion=completion)
        progress = self.identity | dict(status="complete", completed_cases=9024)
        return files, status, progress

    def test_complete_metadata_hash_bindings_and_terminal_identity(self):
        files, status, progress = self.terminal_fixture()
        completion, summary = EXPORT.verify_complete_metadata(files, self.run, status, progress)
        self.assertEqual(completion["completed_utc"], "2026-12-11T20:19:35.744")
        self.assertEqual(summary["imported_cases"], 12)
        for field, value in (("status", "running"), ("worker_exit_code", 1),
                             ("completion_sha256", "0" * 64), ("completed_cases", 9023)):
            invalid = status | {field: value}
            with self.assertRaises(ValueError):
                EXPORT.verify_complete_metadata(files, self.run, invalid, progress)
        with self.assertRaisesRegex(ValueError, "summary hash mismatch"):
            EXPORT.verify_complete_metadata(files | {"summary.toml": b'status = "changed"\n'}, self.run, status, progress)
        changed = copy.deepcopy(completion)
        changed["source_commit"] = "b" * 40
        changed_bytes = toml(changed)
        changed_files = files | {"completion.toml": changed_bytes}
        changed_status = status | dict(completion_sha256=hashlib.sha256(changed_bytes).hexdigest(), worker_completion=changed)
        with self.assertRaisesRegex(ValueError, "Foreign or incomplete"):
            EXPORT.verify_complete_metadata(changed_files, self.run, changed_status, progress)
        with self.assertRaises(ValueError):
            EXPORT.verify_complete_metadata(files, self.run, status, progress | {"status": "running"})

    def full_rows(self):
        rows = []
        for index, identifier in enumerate(self.ids):
            pilot, snr, capture, hydrophone, frame = identifier.split("-")
            rows.append(dict(case_id=identifier, pilot_id=pilot, capture=int(capture[3:]),
                             snr_db=int(snr[3:]), payload_errors=2, payload_bits=100,
                             strict_accepted=False, false_accept=False,
                             origin="authenticated_original_log_import" if index < 12 else "new_frozen_s2log_solve",
                             receipt_sha256=hashlib.sha256(identifier.encode()).hexdigest()))
        summary = dict(imported_cases=12,
                       totals=dict(cases=9024, payload_errors=18048, payload_bits=902400,
                                   exact_payloads=0, strict_successes=0, false_accepts=0),
                       case_receipt_sha256={row["case_id"]: row["receipt_sha256"] for row in rows})
        return rows, summary

    def test_complete_totals_origins_and_192_cell_coverage(self):
        rows, summary = self.full_rows()
        EXPORT.verify_full_receipt_totals(rows, summary, self.ids)
        self.assertEqual(len(rows) - summary["imported_cases"], 9012)
        for key in summary["totals"]:
            changed = copy.deepcopy(summary)
            changed["totals"][key] += 1
            with self.assertRaisesRegex(ValueError, "Summary totals differ"):
                EXPORT.verify_full_receipt_totals(rows, changed, self.ids)
        with self.assertRaisesRegex(ValueError, "imported count"):
            EXPORT.verify_full_receipt_totals(rows, summary | {"imported_cases": 13}, self.ids)
        changed = copy.deepcopy(summary)
        changed["case_receipt_sha256"][self.ids[0]] = "0" * 64
        with self.assertRaisesRegex(ValueError, "receipt hash map"):
            EXPORT.verify_full_receipt_totals(rows, changed, self.ids)
        with self.assertRaisesRegex(ValueError, "population differs"):
            EXPORT.verify_full_receipt_totals(rows[:-1], summary, self.ids)
        changed_rows = copy.deepcopy(rows)
        changed_rows[0]["capture"] = 99
        with self.assertRaisesRegex(ValueError, "cell coverage"):
            EXPORT.verify_full_receipt_totals(changed_rows, summary, self.ids)

    def test_complete_ber_has_48_rows_and_all_four_captures(self):
        rows, _ = self.full_rows()
        self.destination.mkdir()
        EXPORT.write_full_ber(self.destination, rows, 1)
        with (self.destination / "ber_vs_snr.csv").open() as stream:
            curve = list(csv.DictReader(stream))
        self.assertEqual(len(curve), 48)
        self.assertEqual({row["completed_frames"] for row in curve}, {"188"})
        self.assertEqual({row["captures"] for row in curve}, {"4"})
        self.assertEqual({row["frames_per_capture"] for row in curve}, {"47"})
        self.assertEqual({row["payload_errors"] for row in curve}, {"376"})
        self.assertEqual({row["payload_bits"] for row in curve}, {"18800"})
        self.assertEqual({row["ber_observed"] for row in curve}, {"0.02"})
        self.assertEqual(sum(int(row["payload_errors"]) for row in curve), 18048)


if __name__ == "__main__":
    unittest.main()
