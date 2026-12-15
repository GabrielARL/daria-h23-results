"""Metadata/static tests only; these tests never execute the input producer."""
import copy
import hashlib
import importlib.util
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('h2_independent_validator_under_test', HERE / 'h2_verify_inputs.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class H2InputTests(unittest.TestCase):
    def identity(self):
        value = dict(configuration='n1024-r05-p15', configuration_sha256=m.CANONICAL_CONFIG,
                     snapshot=1, payload_seed=400005, noise_seed=10402005, payload_bits=3554)
        value.update({name + '_sha256': str(index) * 64 for index, name in enumerate(m.FIVE, 1)})
        return value

    def recovered(self):
        result = self.identity()
        result.pop('configuration_sha256')
        result.update(source_configuration_sha256=m.RUNTIME_CONFIG,
                      original_receipt_sha256='a' * 64, original_marker_sha256='b' * 64)
        return result

    def test_exact_population_and_715_37_boundary(self):
        ids = m.population()
        self.assertEqual(len(ids), 752)
        self.assertEqual(len(set(ids)), 752)
        self.assertEqual(ids[0], 'p15-snr00-red4-h2-f01')
        self.assertEqual(ids[714], 'p15-snr30-red4-h2-f10')
        self.assertEqual(ids[715], 'p15-snr30-red4-h2-f11')
        self.assertEqual(ids[-1], 'p15-snr30-red4-h2-f47')
        self.assertEqual(sum(m.origin(i) == 'recovered_preexisting_h2_identity' for i in range(1, 753)), 715)
        self.assertEqual(sum(m.origin(i) == 'newly_registered_previously_unrun_h2_input' for i in range(1, 753)), 37)

    def test_exact_eight_old_h2_overlap_canaries(self):
        ids = m.overlaps()
        self.assertEqual(len(ids), len(set(ids)))
        self.assertEqual(len(ids), 8)
        self.assertTrue(all('-h2-' in case for case in ids))
        self.assertEqual({case.split('-')[0] for case in ids}, {'p05', 'p15'})

    def test_recovered_identity_accepts_distinct_original_config_bytes(self):
        m.compare(self.identity(), self.recovered(), recovered=True)
        self.assertNotEqual(m.CANONICAL_CONFIG, m.RUNTIME_CONFIG)

    def test_every_original_physical_or_logical_field_mismatch_is_rejected(self):
        for field in m.MATCH:
            with self.subTest(field=field):
                expected = self.recovered()
                expected[field] = 'CHANGED'
                with self.assertRaisesRegex(ValueError, 'identity differs'):
                    m.compare(self.identity(), expected, recovered=True)

    def test_missing_original_receipt_or_marker_is_rejected(self):
        for field in ('original_receipt_sha256', 'original_marker_sha256'):
            with self.subTest(field=field):
                expected = self.recovered()
                expected.pop(field)
                with self.assertRaisesRegex(ValueError, 'bindings absent'):
                    m.compare(self.identity(), expected, recovered=True)

    def test_recovered_runtime_config_may_not_be_fabricated_from_canonical(self):
        expected = self.recovered()
        expected['source_configuration_sha256'] = m.CANONICAL_CONFIG
        with self.assertRaisesRegex(ValueError, 'runtime configuration differs'):
            m.compare(self.identity(), expected, recovered=True)

    def test_old_canonical_reference_still_requires_exact_canonical_config(self):
        expected = self.identity()
        expected['configuration_sha256'] = m.RUNTIME_CONFIG
        with self.assertRaisesRegex(ValueError, 'Canonical configuration bytes differ'):
            m.compare(self.identity(), expected)

    def test_existing_configuration_schema_migration_is_exact_and_bounded(self):
        canonical = dict(receiver_schema_version=1, modem=dict(nc=1024, np=512, joint_steps=50,
            joint_step_size=0.2, joint_max_backtracks=16, joint_logit_clip=20, joint_parity_weight=0.2,
            joint_ici_half_width=1), campaign=dict(seed=4, payload_bits=3554))
        runtime = copy.deepcopy(canonical)
        runtime['receiver_schema_version'] = 2
        for key in ('joint_steps', 'joint_step_size', 'joint_max_backtracks', 'joint_logit_clip', 'joint_parity_weight'):
            runtime['modem'].pop(key)
        runtime['modem']['jade_ici_half_width'] = runtime['modem'].pop('joint_ici_half_width')
        m.check_config_migration(canonical, runtime)
        runtime['modem']['nc'] = 2048
        with self.assertRaisesRegex(ValueError, 'exceed'):
            m.check_config_migration(canonical, runtime)

    def test_two_hydrophone_only_replacements_are_reversible(self):
        original = b'receiver=3,name="red_$capture"\nnoise_seed=4+10000000+100000capture+3000+frame\n'
        expected = b'receiver=2,name="red_$capture"\nnoise_seed=4+10000000+100000capture+2000+frame\n'
        self.assertEqual(m.original_adapter(original), hashlib.sha256(expected).hexdigest())
        for changed in (original + original, original.replace(b'receiver=3', b'receiver=1')):
            with self.assertRaisesRegex(ValueError, 'exactly bounded'):
                m.original_adapter(changed)

    def test_all_715_must_match_before_first_physical_array_is_written(self):
        text = (HERE / 'h2_produce_inputs.jl').read_text()
        self.assertLess(text.index('for (index,id) in enumerate(sequence[1:715])'), text.index('F.write_blob('))
        self.assertLess(text.index('check_record(actual,prior,id;recovered=true)'), text.index('F.write_blob('))
        self.assertIn('for frame in 1:47', text)
        self.assertIn('for id in overlap_ids()', text)
        self.assertIn('F.numerical_lock', text)
        self.assertIn('source_guard(base', text)
        self.assertIn('Base.include_string(holder,adapted,path)', text)
        self.assertIn('task_local_storage(:SOURCE_PATH,path)', text)
        self.assertIn('finally', text)

    def test_no_receiver_solve_or_automatic_fallback_in_producer(self):
        text = (HERE / 'h2_produce_inputs.jl').read_text()
        for forbidden in ('demodulate(', 'decode(', 'solve(', 'rm(', 'Base.invokelatest(F.main', 'F.generate('):
            self.assertNotIn(forbidden, text)
        self.assertIn('"retry_automatic"=>false', text)
        self.assertIn('"all_cases_new"=>false', text)
        self.assertIn('"recovered_existing_cases"=>715', text)
        self.assertIn('"newly_registered_cases"=>37', text)

    def test_validator_uses_original_independent_blob_and_algebra_checks(self):
        text = (HERE / 'h2_verify_inputs.py').read_text()
        self.assertIn('m.ObjectReader(root)', text)
        self.assertIn('m.check_construction(arrays, record, baseline, case)', text)
        self.assertIn('compare(identity, prior, recovered=True)', text)
        self.assertIn('configuration_bytes_claimed_identical=False', text)
        self.assertNotIn('subprocess.Popen', text)
        self.assertNotIn('generate(', text)

    def test_final_validator_binds_registration_inventory_and_recorded_snapshot(self):
        text = (HERE / 'h2_verify_inputs.py').read_text()
        self.assertIn("('generation-registration.toml', 'generation_registration_sha256')", text)
        self.assertIn("identity['snapshot'] == prior_zero['snapshot']", text)
        self.assertIn('actual_files == expected_files', text)


if __name__ == '__main__':
    unittest.main()
