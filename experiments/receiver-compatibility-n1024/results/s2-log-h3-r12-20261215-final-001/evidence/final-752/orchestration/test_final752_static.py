#!/usr/bin/env python3.11
"""Static scope/provenance checks only; no runtime imports or receiver execution."""
import hashlib
from pathlib import Path
import re
import tomllib
import unittest

HERE = Path(__file__).resolve().parent
WRAPPER = (HERE / 'run_final752.jl').read_text()
LOADER = (HERE / 'input_bundle_final752.jl').read_text()
QUEUE = (HERE / 'queue_final752.py').read_text()
SOURCE = '6840bb2a8076d50f799940da3f5107b42b555b0c'
CONFIG = dict(p025='9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42',
              p05='1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3',
              p15='47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960')

class StaticTests(unittest.TestCase):
    def test_exact_final_interval_and_no_completed_prefix(self):
        self.assertIn('const CASE_START = 8273', WRAPPER)
        self.assertIn('const CASE_END = 9024', WRAPPER)
        self.assertIn('FIRST, LAST, TOTAL, PREFLIGHT = 8273, 9024, 752, 2', QUEUE)
        self.assertIn('@test TOTAL==752', WRAPPER)
        self.assertIn('p15-snr00-red4-h3-f01', WRAPPER)
        self.assertIn('p15-snr30-red4-h3-f47', WRAPPER)

    def test_frozen_scientific_core_and_schedule(self):
        self.assertIn(SOURCE, WRAPPER)
        self.assertIn(SOURCE, QUEUE)
        self.assertIn('iterations=50,early_stop_on_accepted=false', WRAPPER)
        self.assertIn("configuration.get('formula') == '2log1p(E/2)'", QUEUE)
        self.assertIn("configuration.get('weight_formula') == '2/(2+E)'", QUEUE)
        self.assertIn('s2_log_campaign.jl', WRAPPER)

    def test_original_canonical_config_bytes_are_retained(self):
        for pilot, digest in CONFIG.items():
            path = HERE / 'support/configs' / ('n1024-r05-' + pilot + '.toml')
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), digest)
            self.assertIn(digest, WRAPPER)
            self.assertIn(digest, LOADER)

    def test_prospective_registration_has_no_archived_equivalence_claim(self):
        self.assertIn('meta["newly_registered"] && !meta["historical_reference"]', WRAPPER)
        self.assertIn('"historical_reference_equivalence_claimed"=>false', WRAPPER)
        self.assertIn('"historical_reference_equivalence_claimed"=>false', LOADER)
        self.assertIn('historical_reference_equivalence_claimed=False', QUEUE)

    def test_loader_is_new_scope_and_has_no_unverified_reconstruction(self):
        self.assertIn('length(done["case_ids"])==752', LOADER)
        self.assertIn('spec.pilot=="p15" && spec.capture==4', LOADER)
        self.assertNotIn('6001-8272', LOADER)
        self.assertNotIn('reconstruct_rate12', WRAPPER + LOADER)
        self.assertIn('G.B.materialize', WRAPPER)
        self.assertIn('function authenticated_fixture(runtime::NamedTuple', WRAPPER)

    def test_all_five_arrays_rehashed_and_received_samples_not_changed(self):
        self.assertIn('("payload","transmitted","replayed","noise","received")', LOADER)
        self.assertIn('bytes2hex(sha256(bytes))==digest', LOADER)
        self.assertIn('length(arrays["transmitted"])==9600', LOADER)
        self.assertIn('Acquisition mutated canonical received samples', LOADER)
        self.assertIn('expected["received_sha256"]', LOADER)

    def test_full_state_roundtrip_precedes_payload_scoring(self):
        self.assertIn('@eval C function write_state(path::String,value::NamedTuple)', WRAPPER)
        self.assertIn('restored=open(deserialize,path)', WRAPPER)
        self.assertIn('scientific_equal(value,restored)', WRAPPER)
        self.assertIn('@eval F function score_word', WRAPPER)
        self.assertIn('Payload scoring requires this case', WRAPPER)
        self.assertIn('state_readback_sha256', WRAPPER)
        self.assertIn('state_roundtrip_verified_before_payload_scoring', QUEUE)

    def test_preflight_is_two_then_750_without_recomputing_two(self):
        self.assertIn('EXECUTION_LIMIT[]==2 && EXECUTION_INITIAL_COUNT[]==0', WRAPPER)
        self.assertIn('EXECUTION_LIMIT[]==TOTAL-2 && EXECUTION_INITIAL_COUNT[]==2', WRAPPER)
        self.assertIn('full_audit[\'cases\'].get(i) == proof', QUEUE)
        self.assertIn('Two preflight states/receipts changed', QUEUE)
        self.assertIn("if (root / 'launch.json').exists():", QUEUE)
        self.assertIn('held_consumed_launch', QUEUE)

    def test_locks_resources_and_saved_metrics_gate_production(self):
        self.assertIn('/tmp/jadejcade-r3-exclusive.lock', WRAPPER)
        self.assertIn("'--no-fork'", QUEUE)
        self.assertIn('RESERVE = 10*1024^3', WRAPPER)
        self.assertIn('PER_STATE = 4_500_000', WRAPPER)
        self.assertIn('preflight-peak-rss-kib.txt', QUEUE)
        self.assertIn('peak < 3500 * 1024**2', QUEUE)
        self.assertIn("'JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS'", QUEUE)

    def test_prefix_remains_separate_and_native_range_not_full_population(self):
        self.assertIn('verified_8272_prefix_preserved', QUEUE)
        self.assertIn('local_2272_full_state_hashes_verified=True', QUEUE)
        self.assertIn('bound_artifacts', QUEUE)
        self.assertIn("run.get('population_complete') is False", QUEUE)
        self.assertIn('combined_h3_cases=9024, pending_cases=0', QUEUE)
        self.assertIn('aggregate_population_complete=True', QUEUE)

    def test_producer_validator_and_pins_are_scientific_source_dependencies(self):
        for name in ('runtime-pins.toml','produce_inputs.jl','input_plan.toml',
                     'preservation-proof.json','input-validation.json'):
            self.assertIn(name, WRAPPER)
            self.assertIn(name, QUEUE)
        self.assertIn('input_validation_sha256', QUEUE)
        self.assertIn("all(validation.get(k) == v for k, v in expected.items())", QUEUE)

if __name__ == '__main__':
    unittest.main()
