"""Metadata/static checks only: no Julia, decoding, physical generation or writes."""
import hashlib
import json
from pathlib import Path
import re
import tomllib
import unittest

ROOT = Path(__file__).resolve().parent
INPUT = ROOT.parent / 'n1024-r12-h2-input-recovery-20261215-001'
FIVE = ('payload_sha256', 'transmitted_sha256', 'replayed_sha256', 'noise_sha256', 'received_sha256')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def spec(id):
    m = re.fullmatch(r'p15-snr([0-9]{2})-red4-h2-f([0-9]{2})', id)
    if not m:
        raise ValueError('Outside admitted H2 physical inputs')
    snr, frame = map(int, m.groups())
    if snr not in range(0, 31, 2) or frame not in range(1, 48):
        raise ValueError('Outside admitted H2 physical input grid')
    index = 8273 + snr // 2 * 47 + frame - 1
    return index, index <= 8987


class H2InputMetadataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (ROOT / 'input_bundle_h2.jl').read_text()
        cls.completion = tomllib.loads((INPUT / 'inputs/completion.toml').read_text())
        cls.reference = tomllib.loads((INPUT / 'inputs/reference.toml').read_text())
        cls.recovered = tomllib.loads((INPUT / 'evidence/recovered-reference.toml').read_text())
        cls.validation = json.loads((INPUT / 'input-validation.json').read_text())

    def test_authoritative_metadata_pins(self):
        expected = {
            'inputs/completion.toml': 'dc65c28037ca8e0fd861890d37a9be5f0adf08ec572f7189aa9a08164fd3ec50',
            'inputs/reference.toml': '26ebe0ec216b24d9b15e31ce1747b253a98e31fe18ea12932c70af2c3705ee8f',
            'inputs/source-provenance.toml': 'f16d29189f0f64690c843457f249dc05e596d634e7b746c95a4853ffec5a1468',
            'input-validation.json': 'afe033ff4e4ac759328925e9e4c0214caf1cc63f103d4f85eb70d61fccab4530',
            'evidence/recovered-reference.toml': '49b2774e8625008d73ac3d207ecc3c48494bdd9bf1e157c0cf0c1daa68f7384a',
        }
        for path, expected_sha in expected.items():
            self.assertEqual(digest(INPUT / path), expected_sha)
            self.assertIn(expected_sha, self.source)

    def test_shared_module_and_interfaces(self):
        self.assertIn('module CanonicalH2Inputs', self.source)
        self.assertIn('using ..CompatibleN1024Fixtures', self.source)
        self.assertIn('export binding, source_paths, materialize', self.source)
        for signature in ('function binding(bundle_root)', 'function source_paths(bundle_root)',
                          'function materialize(runtime,id,bundle_root,reference_record)'):
            self.assertIn(signature, self.source)

    def test_full_registered_physical_scope(self):
        cases = self.reference['cases']
        ids = [f'p15-snr{s:02d}-red4-h2-f{f:02d}' for s in range(0, 31, 2) for f in range(1, 48)]
        self.assertEqual(self.reference['metadata'], self.completion['metadata'])
        self.assertEqual(self.reference['metadata']['case_ids'], ids)
        self.assertEqual(set(cases), set(ids))
        self.assertEqual(len(cases), 752)
        self.assertEqual(len(self.recovered['cases']), 715)

    def test_case_boundaries_are_correct(self):
        self.assertEqual(spec('p15-snr00-red4-h2-f01'), (8273, True))
        self.assertEqual(spec('p15-snr30-red4-h2-f10'), (8987, True))
        self.assertEqual(spec('p15-snr30-red4-h2-f11'), (8988, False))
        self.assertEqual(spec('p15-snr30-red4-h2-f47'), (9024, False))

    def test_foreign_or_malformed_cases_rejected(self):
        for id in ('p15-snr00-red4-h3-f01', 'p15-snr00-red3-h2-f01', 'p05-snr00-red4-h2-f01',
                   'p15-snr01-red4-h2-f01', 'p15-snr32-red4-h2-f01', 'p15-snr00-red4-h2-f00',
                   'p15-snr00-red4-h2-f48', '../p15-snr00-red4-h2-f01'):
            with self.subTest(id=id), self.assertRaises(ValueError):
                spec(id)

    def test_all_historical_and_new_flags(self):
        old = new = 0
        for id, expected in self.reference['cases'].items():
            _, recovered = spec(id)
            self.assertEqual(expected['recovered_preexisting_identity'], recovered)
            self.assertEqual(expected['newly_registered_case'], not recovered)
            self.assertEqual(expected['input_origin'], 'recovered_preexisting_h2_identity' if recovered
                             else 'newly_registered_previously_unrun_h2_input')
            old += recovered
            new += not recovered
        self.assertEqual((old, new), (715, 37))

    def test_original_715_expected_fields_exact(self):
        keys = FIVE + ('snapshot', 'payload_seed', 'noise_seed', 'payload_bits', 'configuration')
        for id, old in self.recovered['cases'].items():
            current = self.reference['cases'][id]
            self.assertTrue(all(current[k] == old[k] for k in keys), id)
            self.assertEqual(old['source_configuration_sha256'],
                             '0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2')

    def test_no_fake_request_manifest(self):
        self.assertNotIn('canonical-input-request.toml', self.source)
        self.assertNotIn('request_sha256', self.source)
        self.assertNotIn('REQUEST_SHA', self.source)

    def test_validation_receipt_content(self):
        self.assertEqual(self.validation['status'], 'passed')
        self.assertEqual((self.validation['cases'], self.validation['recovered_preexisting_cases_exact'],
                          self.validation['newly_registered_cases']), (752, 715, 37))
        self.assertEqual(self.validation['production_receiver_solves'], 0)
        self.assertFalse(self.validation['historical_equivalence_claimed_for_new37'])
        # Mirror only canonical scalar serialization, not a second JSON parser.
        lines = [line.strip().removesuffix(',') for line in (INPUT / 'input-validation.json').read_text().splitlines()]
        for key, value in (('status', 'passed'), ('N', 1024), ('rate', '1/2'), ('hydrophone', 2),
                           ('cases', 752), ('recovered_preexisting_cases_exact', 715), ('newly_registered_cases', 37),
                           ('production_receiver_solves', 0), ('all_case_metadata_and_object_hashes_verified', True)):
            self.assertEqual(lines.count(json.dumps(key) + ': ' + json.dumps(value)), 1)

    def test_configuration_migration_not_byte_equivalence(self):
        a = tomllib.loads((INPUT / 'evidence/original/canonical-schema1-n1024-r05-p15.toml').read_text())
        b = tomllib.loads((INPUT / 'evidence/original/original-schema2-n1024-r05-p15.toml').read_text())
        migrated = dict(a)
        migrated['modem'] = dict(a['modem'])
        for key in ('joint_steps', 'joint_step_size', 'joint_max_backtracks', 'joint_logit_clip', 'joint_parity_weight'):
            migrated['modem'].pop(key)
        migrated['modem']['jade_ici_half_width'] = migrated['modem'].pop('joint_ici_half_width')
        migrated['receiver_schema_version'] = 2
        self.assertEqual(migrated, b)
        self.assertIn('current==raw || current==recorded', self.source)
        self.assertIn('configuration_raw_toml_equal', self.source)

    def test_original_receipts_and_new_no_fake_binding(self):
        for id in ('p15-snr00-red4-h2-f01', 'p15-snr30-red4-h2-f10', 'p15-snr30-red4-h2-f11', 'p15-snr30-red4-h2-f47'):
            record = tomllib.loads((INPUT / 'inputs/cases' / (id + '.toml')).read_text())
            _, recovered = spec(id)
            self.assertEqual('original_receipt_sha256' in record, recovered)
            self.assertEqual('original_marker_sha256' in record, recovered)

    def test_source_object_admission_guards(self):
        for token in ('info["path"]=="objects/"*digest*".bin"', 'bytes2hex(sha256(bytes))==digest',
                      'info["dtype"]==(stage=="payload" ? "UInt8" : "ComplexF64")',
                      'Base.ENDIAN_BOM==0x04030201', 'all(isfinite,values)',
                      'arrays["received"]==arrays["replayed"]+arrays["noise"]',
                      'Runtime pin file changed after module load'):
            self.assertIn(token, self.source)

    def test_no_physical_regeneration_or_decoder_in_loader(self):
        for forbidden in ('MersenneTwister', 'randn(', 'apply_capture', 'channel_input', '.modulate(',
                          'score_word(', 'decode!(', 'run_receiver', 'serialize(', 'write('):
            self.assertNotIn(forbidden, self.source)
        self.assertIn('runtime.paper.lfm.acquire', self.source)
        self.assertIn('Acquisition mutated saved H2 received samples', self.source)

    def test_corrected_waveform_diagnostic_is_separate(self):
        self.assertIn('"corrected_waveform_is_receiver_specific"=>true', self.source)
        self.assertIn('"original_daria_corrected_match"', self.source)
        self.assertNotIn('"corrected_sha256"', self.source.split('const MATCH_FIELDS=', 1)[1].split('const CACHE=', 1)[0])

    def test_loader_does_not_schedule_receiver_jobs(self):
        for forbidden in ('preserved_completed_cases', 'case_start"=>8988', 'required_prefix_cases',
                          'systemd-run', 'flock(', 'max_new_cases'):
            self.assertNotIn(forbidden, self.source)


if __name__ == '__main__':
    unittest.main()
