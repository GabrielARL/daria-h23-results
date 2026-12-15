"""Static/provenance tests only: no Julia receiver, arrays, or generation."""
import hashlib
import pathlib
import re
import tomllib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent
SOURCE = (ROOT / "produce_inputs.jl").read_text()
PLAN = tomllib.loads((ROOT / "input_plan.toml").read_text())


class InputProducerTests(unittest.TestCase):
    def test_exact_scope(self):
        self.assertEqual((PLAN["case_start"], PLAN["case_end"], PLAN["case_count"]), (8273, 9024, 752))
        self.assertEqual(PLAN["snr_db"], list(range(0, 31, 2)))
        self.assertEqual((PLAN["pilot"], PLAN["capture"], PLAN["hydrophone"]), ("p15", 4, 3))

    def test_new_not_historical(self):
        self.assertFalse(PLAN["historical_reference"])
        self.assertEqual(PLAN["production_receiver_solves"], 0)
        self.assertIn('"newly_registered"=>true,"historical_reference"=>false', SOURCE)

    def test_reference_pins(self):
        for name, digest in PLAN["pins"].items():
            path = pathlib.Path(PLAN["paths"][name])
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), digest)

    def test_exact_canonical_runner(self):
        path = pathlib.Path(PLAN["paths"]["source"]) / "scripts/run_paper_curve_completion.jl"
        self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), PLAN["runner_sha256"])
        self.assertEqual(PLAN["source_commit"], "e3a994d5dcfdb78ba5eba14876b0e65b17f80735")

    def test_all_original_source_files_still_present(self):
        original = tomllib.loads(pathlib.Path(PLAN["paths"]["old_source_provenance"]).read_text())
        self.assertGreater(len(original["source_files"]), 3000)
        self.assertTrue(all(pathlib.Path(row["path"]).is_file() for row in original["source_files"]))

    def test_overlaps_cover_both_configurations_and_snr_ends(self):
        self.assertEqual(len(PLAN["overlap_case_ids"]), 8)
        for pilot, capture in (("p05", 4), ("p15", 3)):
            for snr in (0, 30):
                for frame in (1, 47):
                    self.assertIn(f"{pilot}-snr{snr:02d}-red{capture}-h3-f{frame:02d}", PLAN["overlap_case_ids"])

    def test_not_using_consumer_as_producer(self):
        self.assertNotIn("reconstruct_rate12", SOURCE)
        self.assertNotIn("CompatibleN1024Fixtures", SOURCE)
        self.assertIn('P.receiver_state("n1024-r05-"*pilot', SOURCE)
        self.assertIn("support.apply_capture(measured,channel_input;snapshot=schedule.starts[frame])", SOURCE)

    def test_no_receiver_solves_or_scoring(self):
        self.assertNotRegex(SOURCE, r"\b(decode|score_word|solve!|campaign)\s*\(")

    def test_seed_and_noise_policy(self):
        self.assertIn("payload_seed=4+100000capture+frame", SOURCE)
        self.assertIn("noise_seed=4+10000000+100000capture+3000+frame", SOURCE)
        self.assertIn("noise_power=clean.reference_power/10.0^(Float64(snr)/10.0)", SOURCE)
        self.assertIn("noise=sqrt(noise_power).*clean.unit_noise", SOURCE)

    def test_h1_only_transmitter_side(self):
        section = SOURCE[SOURCE.index("for frame in 1:47"):SOURCE.index("records=Dict")]
        self.assertIn('expected["payload_sha256"]', section)
        self.assertIn('expected["transmitted_sha256"]', section)
        for key in ("replayed_sha256", "noise_sha256", "received_sha256"):
            self.assertNotIn(key, section)

    def test_pre_generation_registration_and_gates(self):
        self.assertLess(SOURCE.index('"generation-registration.toml"'), SOURCE.index("Base.include(holder"))
        self.assertIn("numerical_lock()", SOURCE)
        self.assertEqual(PLAN["reserve_bytes"], 10 * 1024**3)
        self.assertGreaterEqual(PLAN["remaining_receiver_budget_bytes"], 752 * 4_500_000)
        self.assertIn("Refusing overwrite/partial output", SOURCE)

    def test_full_752_id_enumeration(self):
        ids = [f"p15-snr{s:02d}-red4-h3-f{f:02d}" for s in range(0, 31, 2) for f in range(1, 48)]
        self.assertEqual(len(set(ids)), 752)
        old = tomllib.loads(pathlib.Path(PLAN["paths"]["h3_reference"]).read_text())["cases"]
        self.assertEqual(len(old), 8272)
        self.assertFalse(set(ids) & old.keys())


if __name__ == "__main__":
    unittest.main()
