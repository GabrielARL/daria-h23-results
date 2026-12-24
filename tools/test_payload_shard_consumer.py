import copy
from pathlib import Path
import tempfile
import unittest
import zipfile

import payload_shard_consumer as S

QUEUE = Path(__file__).resolve().parents[1] / "experiments/payload-pilot-fill-3hosts-20261224-001"
class ConsumerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory(prefix="shard-witness-test-")
        cls.addClassCleanup(temporary.cleanup)
        cls.capsule = Path(temporary.name)
        with zipfile.ZipFile(QUEUE / "source_capsule.zip") as archive:
            for name in archive.namelist():
                if name == "witness/gate/result.toml" or name.startswith("witness/cases/"):
                    archive.extract(name, cls.capsule)

    def test_published_owner_scope(self):
        assignment, _ = S.assignment(QUEUE)
        self.assertEqual(assignment["receiver_evaluations"], 9018)

    def test_acer_assignment_is_sealed_and_distinct(self):
        assignment, _ = S.assignment(QUEUE, "acer")
        self.assertEqual(assignment["owner"], "DESKTOP-S3CP09N")
        self.assertNotEqual(assignment["case_plan_sha256"], "852df771f98e183ddb95f55a9c0964fb8b27be61ee2e18092bd1358c2ef76b54")

    def test_authentic_parent_scores_and_all_six_hashes(self):
        rows = S.toml(self.capsule / "witness/gate/result.toml")["cases"]
        self.assertEqual(len(rows), 14)
        S.compare_witness_rows(rows, self.capsule)

    def test_input_mismatch_is_a_hold(self):
        rows = copy.deepcopy(S.toml(self.capsule / "witness/gate/result.toml")["cases"])
        rows[0]["input_hashes"]["corrected_sha256"] = "0"*64
        with self.assertRaisesRegex(ValueError, "Cross-host input mismatch"):
            S.compare_witness_rows(rows, self.capsule)

    def test_score_mismatch_is_a_hold(self):
        rows = copy.deepcopy(S.toml(self.capsule / "witness/gate/result.toml")["cases"])
        rows[0]["receiver_scores"]["partial_fft"]["payload_errors"] += 1
        with self.assertRaisesRegex(ValueError, "receiver score mismatch"):
            S.compare_witness_rows(rows, self.capsule)


if __name__ == "__main__":
    unittest.main()
