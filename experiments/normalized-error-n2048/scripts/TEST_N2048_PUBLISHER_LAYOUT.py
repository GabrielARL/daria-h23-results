"""Isolated checks for the canonical N=2048 publication layout; never pushes."""

from __future__ import annotations

import hashlib
import csv
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


SOURCE = Path(__file__).with_name("PUBLISH_N2048_RESULTS.py")
spec = importlib.util.spec_from_file_location("publisher_layout_under_test", SOURCE)
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)


class PublisherLayoutTests(unittest.TestCase):
    def retirement_fixture(self, repo, differing_field=None):
        partial = repo / publisher.EXPERIMENT_PATH / "attempts/active-set-005/results/h1/partial"
        partial.mkdir(parents=True)
        final = repo / "authenticated-final-source"
        final.mkdir()
        fields = ["case_id", "bit_errors", "decoded_bits", "status", "ber_eligible"]
        row = {"case_id": "case-1", "bit_errors": "5", "decoded_bits": "100",
               "status": "decoded_usable", "ber_eligible": "true"}
        for destination in (partial, final):
            value = dict(row)
            if differing_field and destination == final:
                value[differing_field] = "different"
            with (destination / "frames.csv").open("w", newline="", encoding="utf-8") as handle:
                writer = csv.DictWriter(handle, fieldnames=fields)
                writer.writeheader()
                writer.writerow(value)
        (partial / "snapshot.json").write_text("{}")
        snapshot = {"attempt_id": publisher.ATTEMPT_IDS[1],
                    "candidate_sha256": publisher.CANDIDATE_SHA256,
                    "atomic_cases_in_snapshot": 1}
        summary = {"attempt_id": publisher.ATTEMPT_IDS[1],
                   "candidate_sha256": publisher.CANDIDATE_SHA256,
                   "atomic_cases": 1}
        return partial, final, snapshot, summary

    def test_canonical_export_and_repository_self_sync(self):
        with tempfile.TemporaryDirectory(prefix="n2048-publisher-layout-") as directory:
            repo = Path(directory)
            with patch.object(publisher.base, "REPO_ROOT", repo):
                publisher.sync_code()
                root = repo / publisher.EXPERIMENT_PATH
                current = json.loads((root / "current.json").read_text())
                self.assertEqual(current["active_attempt"], "active-set-005")
                manifest = json.loads(
                    (root / "attempts/active-set-005/manifest.json").read_text()
                )
                self.assertEqual(set(manifest["files"]), {
                    "candidate.jl", "run_campaign_worker.jl", "receiver_adapter.jl",
                    "campaign_aggregate.py", "cases.toml", "create_partial_snapshot.py",
                })
                for item in manifest["files"].values():
                    self.assertEqual(
                        hashlib.sha256((root / item["path"]).read_bytes()).hexdigest(),
                        item["sha256"],
                    )
                self.assertEqual(len(list(root.rglob("candidate.jl"))), 1)
                self.assertFalse((repo / "code/n2048").exists())
                self.assertFalse((repo / "results/n2048").exists())
                before = {
                    str(path.relative_to(root)): path.read_bytes()
                    for path in root.rglob("*") if path.is_file()
                }
                with patch.object(publisher, "WORK_ROOT", root / "scripts"):
                    publisher.sync_code()
                after = {
                    str(path.relative_to(root)): path.read_bytes()
                    for path in root.rglob("*") if path.is_file()
                }
                self.assertEqual(before, after)

    def test_commit_refuses_unrelated_staged_files(self):
        result = subprocess.CompletedProcess([], 0, stdout="README.md\0", stderr="")
        with patch.object(publisher.base, "git", return_value=result) as git:
            with self.assertRaisesRegex(publisher.base.PublishError, "unrelated staged"):
                publisher.commit_and_push("test")
            self.assertEqual(git.call_count, 1)

    def test_shared_harness_pins_fail_before_mutation(self):
        with tempfile.TemporaryDirectory(prefix="n2048-publisher-pins-") as directory:
            repo = Path(directory)
            with patch.object(publisher.base, "REPO_ROOT", repo):
                publisher.sync_code()
                root = publisher.experiment_root()
                shared = root / "harness/run_campaign_worker.jl"
                original = shared.read_bytes()
                manifest_path = root / "attempts/optgc-003/manifest.json"
                manifest_path.parent.mkdir(parents=True)
                manifest_path.write_text(json.dumps({"files": {
                    "run_campaign_worker.jl": {
                        "path": "harness/run_campaign_worker.jl",
                        "sha256": hashlib.sha256(original).hexdigest(),
                    },
                }}))
                replacement = repo / "changed-worker.jl"
                replacement.write_bytes(original + b"\n# changed harness\n")
                resolve = publisher.source_file
                def changed_source(deployed, exported):
                    return replacement if deployed == "n2048_harness/run_campaign_worker.jl" else resolve(deployed, exported)
                with patch.object(publisher, "source_file", side_effect=changed_source):
                    with self.assertRaisesRegex(publisher.base.PublishError, "pinned by optgc-003"):
                        publisher.sync_code()
                self.assertEqual(shared.read_bytes(), original)

    def test_commit_stages_only_owned_experiment(self):
        responses = [
            subprocess.CompletedProcess([], 0, stdout="", stderr=""),
            subprocess.CompletedProcess([], 0, stdout="", stderr=""),
            subprocess.CompletedProcess([], 1, stdout="", stderr=""),
            subprocess.CompletedProcess([], 0, stdout="", stderr=""),
            subprocess.CompletedProcess([], 0, stdout="", stderr=""),
            subprocess.CompletedProcess([], 0, stdout="test-commit\n", stderr=""),
        ]
        with patch.object(publisher.base, "git", side_effect=responses) as git:
            self.assertEqual(publisher.commit_and_push("test"), "test-commit")
            self.assertEqual(git.call_args_list[1].args, (
                "add", "-A", "--", "experiments/normalized-error-n2048",
            ))

    def test_matching_partial_retires_only_exact_known_files(self):
        with tempfile.TemporaryDirectory(prefix="n2048-partial-retirement-") as directory:
            repo = Path(directory)
            partial, final, snapshot, summary = self.retirement_fixture(repo)
            preserved = repo / publisher.EXPERIMENT_PATH / "attempts/optgc-003/preserved.txt"
            preserved.parent.mkdir(parents=True)
            preserved.write_text("historical evidence")
            with patch.object(publisher.base, "REPO_ROOT", repo), patch.object(
                publisher, "validate_partial", return_value=(snapshot, "authenticated")
            ):
                targets = publisher.partial_retirement_targets(1, final, summary)
                self.assertTrue(partial.exists())
                publisher.retire_partial(targets)
            self.assertFalse(partial.exists())
            self.assertEqual(preserved.read_text(), "historical evidence")
            self.assertTrue((final / "frames.csv").is_file())

    def test_mismatched_partial_is_preserved(self):
        for field in ("bit_errors", "decoded_bits", "status", "ber_eligible"):
            with self.subTest(field=field), tempfile.TemporaryDirectory(prefix="n2048-partial-mismatch-") as directory:
                repo = Path(directory)
                partial, final, snapshot, summary = self.retirement_fixture(repo, field)
                with patch.object(publisher.base, "REPO_ROOT", repo), patch.object(
                    publisher, "validate_partial", return_value=(snapshot, "authenticated")
                ):
                    with self.assertRaisesRegex(publisher.base.PublishError, "partial case differs"):
                        publisher.partial_retirement_targets(1, final, summary)
                self.assertTrue((partial / "frames.csv").is_file())

    def test_partial_identity_and_unknown_files_block_retirement(self):
        with tempfile.TemporaryDirectory(prefix="n2048-partial-identity-") as directory:
            repo = Path(directory)
            partial, final, snapshot, summary = self.retirement_fixture(repo)
            with patch.object(publisher.base, "REPO_ROOT", repo), patch.object(
                publisher, "validate_partial", return_value=(snapshot, "authenticated")
            ):
                with self.assertRaisesRegex(publisher.base.PublishError, "attempt_id differ"):
                    publisher.partial_retirement_targets(1, final, {**summary, "attempt_id": "other"})
                with self.assertRaisesRegex(publisher.base.PublishError, "candidate_sha256 differ"):
                    publisher.partial_retirement_targets(1, final, {**summary, "candidate_sha256": "other"})
                (partial / "unknown.txt").write_text("retain")
                with self.assertRaisesRegex(publisher.base.PublishError, "unexpected artifact"):
                    publisher.partial_retirement_targets(1, final, summary)
            self.assertTrue((partial / "unknown.txt").is_file())

    def test_partial_change_after_validation_preserves_all_files(self):
        with tempfile.TemporaryDirectory(prefix="n2048-partial-race-") as directory:
            repo = Path(directory)
            partial, final, snapshot, summary = self.retirement_fixture(repo)
            with patch.object(publisher.base, "REPO_ROOT", repo), patch.object(
                publisher, "validate_partial", return_value=(snapshot, "authenticated")
            ):
                targets = publisher.partial_retirement_targets(1, final, summary)
                (partial / "snapshot.json").write_text('{"changed":true}')
                with self.assertRaisesRegex(publisher.base.PublishError, "changed before retirement"):
                    publisher.retire_partial(targets)
            self.assertTrue((partial / "frames.csv").is_file())
            self.assertTrue((partial / "snapshot.json").is_file())


if __name__ == "__main__":
    unittest.main(verbosity=2)
