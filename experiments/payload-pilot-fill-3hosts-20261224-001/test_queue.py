#!/usr/bin/env python3
"""Pure offline queue tests; no physical data, receivers, services or Git."""
import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile
import io

spec = importlib.util.spec_from_file_location('three_host_pilot_queue', Path(__file__).with_name('queue.py'))
Q = importlib.util.module_from_spec(spec)
spec.loader.exec_module(Q)


def fixture():
    configs, plan = [], []
    for config in sorted(Q.expected_configurations()):
        n = int(config.split('-')[0][1:]); rate = '1/2' if '-r05-' in config else '1/4'
        pilot = config.split('-')[-1]
        configs.append(dict(configuration=config, N=n, rate=rate, pilot=pilot,
                            payload_bits=100, configuration_sha256='a' * 64))
        for h in (1, 2, 3):
            for red in (1, 2, 3, 4):
                for frame in range(1, 48):
                    for snr in (10, 20, 30):
                        denominator = 2 if rate == '1/2' else 4
                        plan.append(dict(case_id=f'n{n}-r{denominator}-{pilot}-snr{snr:02d}-red{red}-h{h}-f{frame:02d}',
                            configuration=config, pilot=pilot, hydrophone=h, red=red, snr_db=snr,
                            frame=frame, N=n, rate=rate, bp_iteration_limit=8, payload_bits=100))
    raw = Q.toml_bytes(plan)
    registration = dict(schema_version=2, run_id=Q.PARENT_RUN,
        scope='payload_pilot_fill_fresh_complete_points', admitted_evidence_policy='fresh_complete_point',
        input_cases=23688, receiver_decodes=47376, held_receiver_decodes=5687,
        queue_planned_receiver_decodes=53063, decoder_iterations=8,
        case_plan_sha256=Q.sha(raw), configurations=configs)
    lines = [f'{key} = {json.dumps(value)}' for key, value in registration.items() if key != 'configurations']
    for c in configs:
        lines.extend(['', '[[configurations]]'] + [f'{key} = {json.dumps(value)}' for key, value in c.items()])
    reg = ('\n'.join(lines) + '\n').encode()
    # Six full configurations plus one gate case in each remaining configuration.
    done = plan[:6 * 1692] + [plan[i * 1692] for i in range(6, 14)]
    artifacts = {name: 'b' * 64 for name in ('input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml')}
    records = [dict(case_id=r['case_id'], case=r, complete_sha256='c' * 64,
                    artifacts=artifacts, receiver_scores=[dict(receiver=x, payload_bits=r['payload_bits'],
                        payload_errors=0, exact_payload=True, saved_state_readback_exact=True,
                        decoder_iterations=8) for x in Q.RECEIVERS]) for r in done]
    completed_raw = Q.json_bytes(dict(schema_version=1, cases=records))
    checkpoint = dict(schema_version=1, status='paused_clean_boundary',
        parent_registration_sha256=Q.sha(reg), parent_case_plan_sha256=Q.sha(raw),
        complete_input_cases=len(done), remaining_input_cases=len(plan) - len(done), held_receiver_decodes=5687,
        checkpoint_cases_sha256=Q.sha(completed_raw),
        unfinished_attempts=[], incomplete_case_ids=[], worker_processes_running=False,
        numerical_lock_released=True)
    return plan, {r['case_id'] for r in done}, {
        'parent_case_plan.toml': raw, 'parent_registration.toml': reg,
        'checkpoint.json': Q.json_bytes(checkpoint),
        'checkpoint_cases.json': completed_raw}


class QueueTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.plan, cls.done, cls.blobs = fixture()
        # Only the synthetic fixture has different hashes; production constants
        # stay literal immutable pins and no runtime override is exposed.
        pins = patch.multiple(Q, PARENT_REGISTRATION_SHA=Q.sha(cls.blobs['parent_registration.toml']),
                              PARENT_CASE_PLAN_SHA=Q.sha(cls.blobs['parent_case_plan.toml']))
        pins.start(); cls.addClassCleanup(pins.stop)

    def boundary(self, directory, changes=None):
        p = Path(directory); (p / 'evidence').mkdir()
        for name, raw in (changes or self.blobs).items():
            (p / 'evidence' / name).write_bytes(raw)
        return p

    def test_exact_equal_remainder_with_geometry_and_snr_balance(self):
        assigned, details = Q.split_cases(self.plan, self.done)
        self.assertEqual([len(assigned[slug]) for slug, _ in Q.HOSTS], [4510, 4509, 4509])
        self.assertEqual(sum(map(len, assigned.values())), 13528)
        self.assertEqual(details['preserved_full_three_snr_bundles'], 4504)
        Q.validate_partition(self.plan, self.done, assigned)
        for config in Q.expected_configurations():
            values = [sum(r['configuration'] == config for r in assigned[slug]) for slug, _ in Q.HOSTS]
            self.assertLessEqual(max(values) - min(values), 3)

    def test_split_is_deterministic_and_parent_scientific_records_unchanged(self):
        before = copy.deepcopy(self.plan)
        first = Q.split_cases(self.plan, self.done)
        self.assertEqual(first, Q.split_cases(self.plan, self.done))
        self.assertEqual(self.plan, before)

    def test_checkpoint_and_parent_hashes_validate(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d)
            plan, done, _, _ = Q.load_boundary(root)
            self.assertEqual(plan, self.plan); self.assertEqual(done, self.done)

    def test_dirty_running_or_locked_boundary_rejected(self):
        for key, value in [('status', 'running'), ('worker_processes_running', True),
                           ('numerical_lock_released', False), ('unfinished_attempts', ['attempt']),
                           ('incomplete_case_ids', ['case']), ('held_receiver_decodes', 0),
                           ('remaining_input_cases', 1), ('parent_registration_sha256', '0' * 64)]:
            with self.subTest(key=key), tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
                blobs = dict(self.blobs); cp = json.loads(blobs['checkpoint.json']); cp[key] = value
                blobs['checkpoint.json'] = Q.json_bytes(cp)
                with self.assertRaises(ValueError): Q.load_boundary(self.boundary(d, blobs))

    def test_duplicate_changed_or_unpaired_completed_case_rejected(self):
        for change in ('duplicate', 'science', 'unpaired', 'artifact', 'score'):
            with self.subTest(change=change), tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
                blobs = dict(self.blobs); records = json.loads(blobs['checkpoint_cases.json'])
                if change == 'duplicate': records['cases'].append(records['cases'][0])
                elif change == 'science': records['cases'][0]['case']['payload_bits'] += 1
                elif change == 'unpaired': records['cases'][0]['receiver_scores'].pop()
                elif change == 'artifact': records['cases'][0]['artifacts']['state.jls'] = 'bad'
                else: records['cases'][0]['receiver_scores'][0]['saved_state_readback_exact'] = False
                blobs['checkpoint_cases.json'] = Q.json_bytes(records)
                checkpoint = json.loads(blobs['checkpoint.json'])
                checkpoint['checkpoint_cases_sha256'] = Q.sha(blobs['checkpoint_cases.json'])
                blobs['checkpoint.json'] = Q.json_bytes(checkpoint)
                with self.assertRaises(ValueError): Q.load_boundary(self.boundary(d, blobs))

    def test_checkpoint_completed_case_file_hash_rejected(self):
        blobs = dict(self.blobs); blobs['checkpoint_cases.json'] += b'\n'
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            with self.assertRaisesRegex(ValueError, 'clean stopped boundary'):
                Q.load_boundary(self.boundary(d, blobs))

    def test_wrong_parent_plan_hash_rejected(self):
        blobs = dict(self.blobs); blobs['parent_case_plan.toml'] += b'\n'
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            with self.assertRaises(ValueError): Q.load_boundary(self.boundary(d, blobs))

    def test_held_repair_case_cannot_enter_fresh_plan(self):
        row = dict(self.plan[0], configuration='n1024-r05-p12', pilot='p12')
        with self.assertRaisesRegex(ValueError, 'held repairs excluded'):
            Q.validate_case(row, {})

    def test_boolean_integer_science_rejected(self):
        row = dict(self.plan[0], frame=True)
        with self.assertRaisesRegex(ValueError, 'integer type'): Q.validate_case(row, {})

    def test_overlap_done_missing_and_changed_assignments_rejected(self):
        assigned, _ = Q.split_cases(self.plan, self.done)
        for mode in ('duplicate', 'done', 'missing', 'changed', 'order'):
            changed = copy.deepcopy(assigned)
            if mode == 'duplicate': changed['acer'].append(changed['thinkpad'][0])
            elif mode == 'done': changed['acer'].append(self.plan[0])
            elif mode == 'missing': changed['acer'].pop()
            elif mode == 'changed': changed['thinkpad'][0]['payload_bits'] += 1
            else: changed['thinkpad'].reverse()
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                Q.validate_partition(self.plan, self.done, changed)

    def test_pair_count_and_nonlaunching_flags(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d); files = Q.generated(root); queue = json.loads(files['queue.json'])
            self.assertFalse(queue['runnable']); self.assertFalse(queue['numerical_launch_authorized'])
            self.assertFalse(queue['automatic_launch_authorized']); self.assertFalse(queue['automatic_consumer_installed'])
            self.assertFalse(queue['portable_consumer_implemented']); self.assertFalse(queue['host_acks_verified'])
            self.assertFalse(queue['held_conditional_repairs_admitted']); self.assertEqual(queue['held_receiver_evaluations'], 5687)
            self.assertEqual(queue['remaining_receiver_evaluations'], 27056)
            for slug, owner in Q.HOSTS:
                r = json.loads(files[f'hosts/{slug}/assignment.json'])
                self.assertEqual(r['owner'], owner); self.assertEqual(r['receiver_evaluations'], 2 * r['input_cases'])
                self.assertFalse(r['host_ack_verified']); self.assertTrue(r['both_receivers_per_input_indivisible'])
                self.assertEqual(Q.tomllib.loads(files[f'hosts/{slug}/cases.toml'].decode())['cases'],
                                 Q.split_cases(self.plan, self.done)[0][slug])

    def test_build_once_and_complete_seal_verification(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d); Q.build(root)
            with self.assertRaisesRegex(ValueError, 'overwrite'): Q.build(root)
            (root / 'README.md').write_text('compact queue only\n')
            Q.seal(root); self.assertEqual(Q.verify(root)['remaining_input_cases'], 13528)
            (root / 'README.md').write_text('changed\n')
            with self.assertRaisesRegex(ValueError, 'seal differs'): Q.verify(root)

    def test_tampered_assignment_rejected_even_after_inventory_reseal(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d); Q.build(root)
            target = root / 'hosts/acer/cases.toml'; target.write_bytes(target.read_bytes() + b'\n')
            with self.assertRaisesRegex(ValueError, 'noncanonical'): Q.seal(root)

    def test_missing_unexpected_or_physical_file_rejected(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d); Q.build(root); Q.seal(root)
            (root / 'unsealed.txt').write_text('extra')
            with self.assertRaises(ValueError): Q.verify(root)
            (root / 'physical.jls').write_bytes(b'not physical, still forbidden')
            with self.assertRaisesRegex(ValueError, 'Noncompact'): Q.inventory(root)

    def test_symlink_and_parent_escape_rejected(self):
        with tempfile.TemporaryDirectory(prefix='.test-', dir=Path(__file__).parent) as d:
            root = self.boundary(d)
            (root / 'linked.json').symlink_to(root / 'evidence/checkpoint.json')
            with self.assertRaisesRegex(ValueError, 'symlink'): Q.inventory(root)
            with self.assertRaisesRegex(ValueError, 'Unsafe'): Q.local_bytes(root, '../queue.py')

    def test_source_zip_rejects_physical_escape_duplicate_and_symlink_members(self):
        for mode in ('physical', 'escape', 'duplicate', 'symlink'):
            raw = io.BytesIO()
            with zipfile.ZipFile(raw, 'w') as archive:
                if mode == 'physical': archive.writestr('state.jls', b'no')
                elif mode == 'escape': archive.writestr('../source.py', b'no')
                elif mode == 'duplicate':
                    archive.writestr('source.py', b'a'); archive.writestr('source.py', b'b')
                else:
                    info = zipfile.ZipInfo('link'); info.external_attr = 0o120777 << 16
                    archive.writestr(info, b'target')
            with self.subTest(mode=mode), self.assertRaisesRegex(ValueError, 'Unsafe'):
                Q.check_zip(raw.getvalue())

    def test_ack_and_cache_files_are_outside_frozen_queue_seal(self):
        self.assertTrue(Q.excluded(Path('host-acks/thinkpad.json')))
        self.assertTrue(Q.excluded(Path('__pycache__/queue.pyc')))
        self.assertFalse(Q.excluded(Path('test_queue.py')))


if __name__ == '__main__':
    unittest.main()
