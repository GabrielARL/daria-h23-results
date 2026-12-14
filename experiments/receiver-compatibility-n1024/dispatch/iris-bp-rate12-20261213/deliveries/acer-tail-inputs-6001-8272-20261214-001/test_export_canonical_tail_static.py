#!/usr/bin/env python3
"""Non-numerical static gates; Julia --self-test exercises executable guards."""
import hashlib
from pathlib import Path
import re
import tomllib
import unittest

HERE = Path(__file__).resolve().parent
NEW = HERE / 'export_canonical_tail.jl'
OLD = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-h3-r05-canonical-inputs-20261213-001-tools/export_canonical_inputs.jl')
REQUEST = Path('/home/gabiel/Documents/GitHub/daria-h23-results-iris-r12-publish-20261213/experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-6001-8272/canonical-input-request.toml')
REQUEST_SHA = 'cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f'


class ExportStaticTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.new = NEW.read_text()
        cls.old = OLD.read_text()
        cls.req = tomllib.loads(REQUEST.read_text())

    def test_request_pin_and_exact_population(self):
        self.assertEqual(hashlib.sha256(REQUEST.read_bytes()).hexdigest(), REQUEST_SHA)
        self.assertIn(f'const REQUEST_SHA = "{REQUEST_SHA}"', self.new)
        ids = [f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}' for p in ('p025', 'p05', 'p15')
               for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)][6000:8272]
        self.assertEqual(self.req['case_ids'], ids)
        self.assertEqual(len(ids), len(set(ids)))
        self.assertEqual(len(ids), 2272)
        self.assertEqual(set(ids), set(self.req['cases']))

    def test_canonical_source_pins_unchanged(self):
        for name in ('RUNNER_SHA', 'ARCHIVE_SHA', 'ORIGINAL_SHA', 'SOURCE_COMMIT'):
            pattern = rf'const {name} = "([a-z0-9]+)"'
            self.assertEqual(re.search(pattern, self.new).group(1), re.search(pattern, self.old).group(1))

    def test_sparse_canonical_evidence_is_explicitly_pinned(self):
        self.assertIn('evidence_root=P.Frozen.canonical_red4_h3_root()', self.new)
        self.assertIn('evidence_head="e3b2406a8f37543041f04b412051a0a6978167cf"', self.new)
        self.assertIn('pinned(path,getproperty(job,Symbol(name)))', self.new)
        self.assertIn('add(path,"canonical-evidence/"*pilot*"/"*name)', self.new)
        self.assertIn('P.Frozen.HISTORICAL_LINUX_SOURCE_SHA256', self.new)
        self.assertIn('Historical canonical source blob changed', self.new)
        self.assertLess(self.new.index('for (label,path,head,allow_untracked) in roots'),
                        self.new.index('evidence_root=P.Frozen.canonical_red4_h3_root()'))
        self.assertEqual(set(re.findall(r'"(manifest|config|frames|completion)"=>"[^\"]+"', self.new)),
                         {'manifest', 'config', 'frames', 'completion'})

    def test_runtime_source_and_baseline_evidence_policy(self):
        self.assertIn('excluded_report_json=label=="sonique" && extension==".json" && startswith(name,"research/jade/reports/")', self.new)
        self.assertIn('extension in (".jl",".toml",".json") && !excluded_report_json', self.new)
        self.assertIn('"source_inventory_policy"=>Dict(', self.new)
        self.assertIn('baseline_root=P.Frozen.baseline_root()', self.new)
        self.assertIn('baseline_head="860e09bef381aef6cd7a76b804c363f818874ad4"', self.new)
        self.assertIn('baseline_hashes=P.Frozen.EXPECTED_RED4_H3_BASELINE_SHA256', self.new)
        self.assertIn('pinned(path,baseline_hashes[pilot]);add(path,"baseline-evidence/"*pilot*"/frames.csv")', self.new)
        roots = self.new.split('    roots = [', 1)[1].split('    git_roots = Any[]', 1)[0]
        self.assertNotIn('("baseline",', roots)

    def test_payload_channel_noise_construction_identical(self):
        start = '        if !haskey(clean_cache,frame)'
        end = '        objects=Dict('
        before = self.old.split(start, 1)[1].split(end, 1)[0]
        after = self.new.split(start, 1)[1].split(end, 1)[0]
        self.assertEqual(after, before)

    def test_no_receiver_solve_call(self):
        for forbidden in ('backend.solve', '.decode(', '.process(', 'process_frame(',
                          'score_payload(', 'receiver_solve(', 'optimize_receiver('):
            self.assertNotIn(forbidden, self.new)
        self.assertIn('"production_receiver_solves"=>0', self.new)
        self.assertIn('"no_receiver_solve"=>true', self.new)

    def test_actual_geometry_not_old_fixed_dimension(self):
        part = self.new.split('function validate_blob(', 1)[1].split('function existing(', 1)[0]
        self.assertNotIn('9986', part)
        self.assertNotIn('SIGNAL_ESTIMATE_ELEMENTS', part)
        self.assertIn('n=info["elements"]', part)
        self.assertIn('info["shape"]==[n]', part)
        self.assertIn('m["arrays"]["replayed"]["shape"]==m["arrays"]["noise"]["shape"]==m["arrays"]["received"]["shape"]', self.new)

    def test_dynamic_objects_and_no_old_campaign_dependency(self):
        self.assertNotIn('13128', self.new)
        self.assertNotIn('QUARTER_RUN_SHA', self.new)
        self.assertNotIn('quarter_future_state_estimate', self.new)
        self.assertIn('haskey(estimates,digest)', self.new)
        self.assertIn('const RESERVE = 10 * 1024^3', self.new)

    def test_preflight_covers_new_scope(self):
        match = re.search(r'const PREFLIGHT = \(([^\n]+)\)', self.new)
        ids = re.findall(r'"([^"]+)"', match.group(1))
        self.assertEqual(len(ids), 3)
        self.assertTrue(set(ids) <= set(self.req['case_ids']))
        self.assertEqual(ids, ['p05-snr30-red4-h3-f32', 'p15-snr00-red1-h3-f01', 'p15-snr30-red3-h3-f47'])

    def test_immutable_registration_failure_and_no_overwrite(self):
        for guard in ('Preserved failure needs explicit review', 'Registration changed',
                      'Unapproved orphan object', 'Unresolved partial write', 'Refusing overwrite:',
                      'Terminal object/metadata audit differs', 'Wrong fixed tail request'):
            self.assertIn(guard, self.new)
        self.assertIn('need(!ispath(o.control) && !islink(o.control)', self.new)


if __name__ == '__main__':
    unittest.main()
