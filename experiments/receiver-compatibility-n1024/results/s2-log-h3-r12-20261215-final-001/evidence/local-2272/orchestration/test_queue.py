#!/usr/bin/env python3.11
"""Mocked queue tests; no runtime, campaign, receiver, or numerical lock."""
from contextlib import contextmanager
import importlib.util
from pathlib import Path
import tempfile
import types
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('h3_takeover_queue', Path(__file__).with_name('queue.py'))
Q = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(Q)


@contextmanager
def mock_stop(_config):
    yield dict(stop=False, child_started=False)


class QueueTests(unittest.TestCase):
    def config(self, root):
        return dict(queue_root=str(root), output=str(root / 'output'), wrapper_path=str(root / 'wrapper.jl'),
                    queue_id='mocked-only', authorization='mocked tests only', source_commit=Q.SOURCE,
                    _config_path=str(root / 'config.json'), _config_sha256='c' * 64,
                    script_sha256='s' * 64, test_sha256='t' * 64, source_pins={})

    def test_selected_interval_excludes_both_completed_prefix_and_missing_references(self):
        ids = Q.selected_ids()
        self.assertEqual(len(ids), len(set(ids)))
        self.assertEqual(len(ids), 2272)
        self.assertEqual(ids[0], 'p05-snr30-red4-h3-f32')
        self.assertEqual(ids[-1], 'p15-snr30-red3-h3-f47')
        self.assertNotIn('p15-snr00-red4-h3-f01', ids)
        self.assertEqual(Q.PREFLIGHT + (Q.TOTAL - Q.PREFLIGHT), 2272)

    def test_budget_preserves_10gib_and_complete_case_allocation(self):
        with tempfile.TemporaryDirectory() as directory:
            config = self.config(Path(directory))
            required = Q.RESERVE + Q.HEADROOM + Q.TOTAL * Q.CASE_BYTES
            for free, ready in ((required - 1, False), (required, True), (required + 1, True)):
                with patch.object(Q.os, 'statvfs', return_value=types.SimpleNamespace(f_bavail=free, f_frsize=1)):
                    self.assertEqual(Q.disk_budget(config)['disk_ready'], ready)

    def test_h1_active_waits_without_reading_terminal(self):
        with patch.object(Q, 'service_properties', return_value=dict(LoadState='loaded', ActiveState='active')), \
                patch.object(Q, 'read_json', side_effect=AssertionError('No active state audit')):
            self.assertEqual(Q.h1_gate()['state'], 'waiting_h1')

    def test_measured_preflight_resources_bound_production(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config = self.config(root)
            (root / 'output' / 'states').mkdir(parents=True)
            (root / 'preflight-peak-rss-kib.txt').write_text('1000\n')
            for case_id in Q.selected_ids()[:2]:
                (root / 'output' / 'states' / (case_id + '.jls')).write_bytes(b'state')
            with patch.object(Q, 'disk_budget', return_value=dict(disk_ready=True)):
                self.assertEqual(Q.preflight_resources(config)['peak_rss_bytes'], 1024000)
                with patch.object(Q, 'CASE_BYTES', 4):
                    with self.assertRaisesRegex(Q.IntegrityError, 'per-case disk budget'):
                        Q.preflight_resources(config)
            with patch.object(Q, 'disk_budget', return_value=dict(disk_ready=False)):
                with self.assertRaisesRegex(Q.IntegrityError, 'insufficient disk'):
                    Q.preflight_resources(config)
            (root / 'preflight-peak-rss-kib.txt').write_text(str(3500 * 1024))
            with self.assertRaisesRegex(Q.IntegrityError, 'peak memory'):
                Q.preflight_resources(config)

    def test_failed_h1_does_not_handoff(self):
        with patch.object(Q, 'service_properties', return_value=dict(LoadState='loaded', ActiveState='failed')):
            with self.assertRaisesRegex(Q.IntegrityError, 'hold for review'):
                Q.h1_gate()

    def test_h1_stop_artifact_blocks_takeover(self):
        with patch.object(Q, 'service_properties', return_value=dict(LoadState='not-found', ActiveState='inactive')), \
                patch.object(Path, 'exists', lambda p: p.name == 'STOP'):
            with self.assertRaisesRegex(Q.IntegrityError, 'stop/failure'):
                Q.h1_gate()

    def test_missing_h1_terminal_is_not_success(self):
        with patch.object(Q, 'service_properties', return_value=dict(LoadState='not-found', ActiveState='inactive')), \
                patch.object(Path, 'exists', return_value=False), patch.object(Q, 'lock_available', return_value=True), \
                patch.object(Path, 'is_file', return_value=False):
            with self.assertRaisesRegex(Q.IntegrityError, 'no authenticated complete terminal'):
                Q.h1_gate()

    def test_disk_shortfall_prevents_checkpoint_materialization(self):
        with tempfile.TemporaryDirectory() as directory:
            config = self.config(Path(directory))
            with patch.object(Q, 'source_guard'), patch.object(Q, 'h1_gate', return_value=dict(state='eligible')), \
                    patch.object(Q, 'disk_budget', return_value=dict(disk_ready=False)), \
                    patch.object(Q, 'reference', side_effect=AssertionError('No launch')):
                self.assertEqual(Q.preflight(config)['state'], 'waiting_disk')

    def test_nonempty_output_is_not_silently_imported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'old-case').touch()
            with self.assertRaisesRegex(Q.IntegrityError, 'not empty'):
                Q.fresh_output(dict(output=str(root)))

    def test_stage_commands_use_same_range_and_source(self):
        config = self.config(Path('/mocked-only'))
        first, second = Q.wrapper_command(config, 2), Q.wrapper_command(config, 2270)
        self.assertEqual(first[:-1], second[:-1])
        self.assertEqual(first[-1], '2')
        self.assertEqual(second[-1], '2270')
        self.assertEqual(first[-6:-2], ['--case-start', '6001', '--case-end', '8272'])
        self.assertIn(Q.SOURCE, first)
        with self.assertRaises(Q.IntegrityError):
            Q.wrapper_command(config, 2272)

    def test_consumed_launch_cannot_run_again(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            Q.atomic_json(root / 'launch.json', dict(consumed=True))
            with patch.object(Q, 'stop_guard', mock_stop), \
                    patch.object(Q, 'run_stage', side_effect=AssertionError('No retries')):
                self.assertEqual(Q.run_once(self.config(root))['state'], 'held_consumed_launch')

    def test_completed_terminal_is_returned_without_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            Q.atomic_json(root / 'launch.json', dict(consumed=True))
            Q.atomic_json(root / 'terminal.json', dict(state='complete', config_sha256='c' * 64))
            with patch.object(Q, 'stop_guard', mock_stop), \
                    patch.object(Q, 'run_stage', side_effect=AssertionError('No retries')):
                self.assertEqual(Q.run_once(self.config(root))['state'], 'complete')

    def test_preserved_failure_does_not_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            Q.atomic_json(root / 'failure.json', dict(state='failed'))
            with patch.object(Q, 'stop_guard', mock_stop), \
                    patch.object(Q, 'run_stage', side_effect=AssertionError('No retries')):
                self.assertEqual(Q.run_once(self.config(root))['state'], 'held_failure')

    def test_preflight_failure_preserves_one_shot_and_does_not_start_production(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(Q, 'stop_guard', mock_stop), \
                    patch.object(Q, 'preflight', return_value=dict(state='eligible', h1_terminal_sha256='h1-sha')), \
                    patch.object(Q, 'run_stage', side_effect=Q.IntegrityError('preflight failed')) as stage:
                with self.assertRaisesRegex(Q.IntegrityError, 'preflight failed'):
                    Q.run_once(self.config(root))
                self.assertEqual(stage.call_count, 1)
                self.assertTrue((root / 'launch.json').exists())
                self.assertTrue((root / 'failure.json').exists())

    def test_production_is_exactly_2270_and_binds_frozen_preflight_receipt(self):
        config = self.config(Path('/mocked-only'))
        launch = dict(stage='production', config_sha256='c' * 64, source_commit=Q.SOURCE,
                      command=Q.wrapper_command(config, 2270), max_new_cases=2270, initial_cases=2)
        Q.verify_launch(config, 'production', launch)
        for key, value in (('initial_cases', 0), ('max_new_cases', 2272), ('source_commit', 'wrong'), ('stage', 'preflight')):
            with self.assertRaises(Q.IntegrityError):
                Q.verify_launch(config, 'production', launch | {key: value})

    def test_relative_paths_cannot_escape_output(self):
        with tempfile.TemporaryDirectory() as directory:
            for bad in ('../elsewhere', '/etc/passwd', 'states/../../elsewhere'):
                with self.assertRaises(Q.IntegrityError):
                    Q.safe_child(directory, bad)

    def test_lossless_readback_must_be_bound_to_exact_saved_state_before_scoring(self):
        receipt = dict(saved_state_readback_verified=True, state_sha256='state-sha',
                       state_readback_sha256='state-sha',
                       input_identity=dict(state_roundtrip_verified_before_payload_scoring=True))
        Q.verify_readback(receipt, 'state-sha')
        for key, value in (('saved_state_readback_verified', False), ('state_readback_sha256', 'changed'),
                           ('state_sha256', 'changed'), ('input_identity', {})):
            with self.assertRaisesRegex(Q.IntegrityError, 'readback before payload scoring'):
                Q.verify_readback(receipt | {key: value}, 'state-sha')
        with self.assertRaises(Q.IntegrityError):
            Q.verify_readback(receipt, 'different-file-sha')

    def test_prefix_proof_is_exactly_6000_and_new_range_never_promotes_last752(self):
        proof = dict(status='published_prefix_and_canonical_identity_verified', cases=6000,
                     case_start=1, case_end=6000, hydrophone=3, rate='1/2',
                     canonical_five_hashes_match_all_6000=True, complete_case_registration_preserved=True,
                     existing_cases_rerun=0, expected_new_case_start=6001, expected_new_case_end=8272,
                     independent_reference_sha256=Q.REFERENCE_SHA, publisher_saved_states_hashed=6000,
                     saved_states_rehashed_locally_this_check=False)
        config = dict(predecessor_prefix_proof_path=str(Q.HERE / 'predecessor-prefix-proof.json'),
                      predecessor_prefix_proof_sha256=Q.PREFIX_PROOF_SHA)
        with patch.object(Q, 'sha', return_value=Q.PREFIX_PROOF_SHA), patch.object(Q, 'read_json', return_value=proof):
            self.assertEqual(Q.prefix_proof(config)['cases'], 6000)
        for changes in (dict(expected_new_case_end=9024), dict(cases=9024),
                        dict(canonical_five_hashes_match_all_6000=False)):
            with patch.object(Q, 'sha', return_value=Q.PREFIX_PROOF_SHA), \
                    patch.object(Q, 'read_json', return_value=proof | changes):
                with self.assertRaisesRegex(Q.IntegrityError, 'scope/identity'):
                    Q.prefix_proof(config)

    def test_atomic_receipts_do_not_overwrite_or_follow_symlinks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            Q.atomic_json(root / 'receipt', dict(status='passed'))
            with self.assertRaises(Q.IntegrityError):
                Q.atomic_json(root / 'receipt', dict(status='changed'))
            (root / 'link').symlink_to(root / 'receipt')
            with self.assertRaises(Q.IntegrityError):
                Q.sha(root / 'link')


if __name__ == '__main__':
    unittest.main()
