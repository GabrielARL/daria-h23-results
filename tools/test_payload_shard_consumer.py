import copy
import importlib.util
from pathlib import Path
import tempfile
import unittest

import payload_shard_consumer as S

QUEUE = Path(__file__).resolve().parents[1] / "experiments/payload-pilot-fill-3hosts-20261224-001"
CAPSULE = Path("C:/payload-host") if S.sys.platform == "win32" else Path("/mnt/c/payload-host")


class ConsumerTests(unittest.TestCase):
    def test_published_owner_scope(self):
        self.assertEqual(S.assignment(QUEUE)["receiver_evaluations"], 9018)

    def test_authentic_parent_scores_and_all_six_hashes(self):
        rows = S.toml(CAPSULE / "witness/gate/result.toml")["cases"]
        self.assertEqual(len(rows), 14)
        S.compare_witness_rows(rows, CAPSULE)

    def test_input_mismatch_is_a_hold(self):
        rows = copy.deepcopy(S.toml(CAPSULE / "witness/gate/result.toml")["cases"])
        rows[0]["input_hashes"]["corrected_sha256"] = "0"*64
        with self.assertRaisesRegex(ValueError, "Cross-host input mismatch"):
            S.compare_witness_rows(rows, CAPSULE)

    def test_score_mismatch_is_a_hold(self):
        rows = copy.deepcopy(S.toml(CAPSULE / "witness/gate/result.toml")["cases"])
        rows[0]["receiver_scores"]["partial_fft"]["payload_errors"] += 1
        with self.assertRaisesRegex(ValueError, "receiver score mismatch"):
            S.compare_witness_rows(rows, CAPSULE)


if __name__ == "__main__":
    unittest.main()
