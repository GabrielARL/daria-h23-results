#!/usr/bin/env python3.11
"""Isolated continuation tests: no receiver, live source guard, or campaign writes."""
from contextlib import contextmanager
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import types
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('h3_final752_resume_review', Path(__file__).with_name('resume.py'))
Q = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(Q)


@contextmanager
def no_locks():
    yield


@contextmanager
def no_stop():
    yield dict(stop=False)


def toy_atomic(path, document, *, replace=False):
    """Write only within a per-test TemporaryDirectory; preserve one-shot receipts."""
    path = Path(path)
    if path.is_symlink() or (path.exists() and not replace):
        raise Q.IntegrityError('Unsafe or previously consumed toy receipt')
    with path.open('w' if replace else 'x') as stream:
        json.dump(document, stream)


class ResumeTests(unittest.TestCase):
    def config(self, root):
        return dict(schema_version=1, authorization=Q.AUTHORIZATION, source_commit=Q.SOURCE,
                    initial_cases=Q.INITIAL, max_new_cases=Q.MAX_NEW, output=str(root / 'output'),
                    queue_root=str(root / 'control'), source_pins={},
                    _config_path=str(root / 'config.json'), _config_sha256='c' * 64,
                    script_sha256='s' * 64, test_sha256='t' * 64)

    def ids(self):
        return [f'p15-snr{snr:02d}-red4-h3-f{frame:02d}' for snr in range(0, 31, 2)
                for frame in range(1, 48)]

    def baseline(self):
        return dict(status='verified_paused438', initial_cases=438, remaining_cases=314,
                    run_sha256=Q.RUN_SHA, preserved_prefix_cases=8272, full_state_hashes_verified=True,
                    original_output_stop_sha256='o' * 64, original_control_stop_sha256='z' * 64,
                    original_cancelled_sha256='x' * 64,
                    audit=dict(progress_sha256='p' * 64, cases={case: dict(receipt_sha256='r' * 64,
                        marker_sha256='m' * 64, state_sha256='s' * 64) for case in self.ids()[:438]}))

    def source_fixture(self, root):
        config = self.config(root)
        baseline = self.baseline()
        authorization = dict(schema_version=1, authorization=Q.AUTHORIZATION, source_commit=Q.SOURCE,
            initial_cases=438, max_new_cases=314, total_cases=752, output=str(root / 'output'),
            baseline_path=str(root / 'control' / 'baseline.json'), baseline_sha256='b' * 64,
            resume_wrapper_sha256='w' * 64)
        def digest(path):
            path = Path(path)
            if path == Path(config['_config_path']):
                return config['_config_sha256']
            if path == Path(Q.__file__):
                return config['script_sha256']
            return {'test_resume.py': config['test_sha256'], 'baseline.json': 'b' * 64,
                    'resume_final752.jl': 'w' * 64, 'cancelled.json': 'x' * 64,
                    'STOP': 'z' * 64}.get(path.name, 'a' * 64)
        return config, baseline, authorization, digest

    def test_exact_existing_and_new_boundary(self):
        self.assertEqual((Q.INITIAL, Q.TOTAL, Q.MAX_NEW, Q.PREFIX), (438, 752, 314, 8272))
        self.assertEqual(Q.INITIAL + Q.MAX_NEW, Q.TOTAL)
        self.assertEqual(Q.PREFIX + Q.TOTAL, 9024)
        self.assertEqual(len(self.ids()), 752)
        self.assertEqual(self.ids()[437], 'p15-snr18-red4-h3-f15')
        self.assertEqual(self.ids()[438], 'p15-snr18-red4-h3-f16')
        self.assertEqual(self.ids()[-1], 'p15-snr30-red4-h3-f47')

    def test_budget_retains_10gib_and_4point5mb_per_new_case(self):
        self.assertEqual(Q.RESERVE, 10 * 1024 ** 3)
        self.assertEqual(Q.CASE_BYTES, 4_500_000)
        self.assertEqual(Q.HEADROOM, 100 * 1024 ** 2)
        for remaining in (0, 1, 313, 314):
            needed = Q.RESERVE + Q.HEADROOM + remaining * Q.CASE_BYTES
            for available, ready in ((needed - 1, False), (needed, True), (needed + 1, True)):
                with patch.object(Q.os, 'statvfs', return_value=types.SimpleNamespace(f_bavail=available, f_frsize=1)):
                    budget = Q.disk_budget({}, remaining)
                self.assertEqual(budget['disk_ready'], ready)
                self.assertEqual(budget['required_bytes'], needed)
                self.assertEqual(budget['remaining_new_cases'], remaining)

    def test_budget_cannot_be_expanded_or_coerced(self):
        for remaining in (-1, 315, 752, 314.0, True, '314'):
            with self.assertRaisesRegex(Q.IntegrityError, 'remaining case budget'):
                Q.disk_budget({}, remaining)

    def test_source_hash_tampering_fails_before_original_guard(self):
        with tempfile.TemporaryDirectory() as directory:
            config = self.config(Path(directory))
            for bad_path in (config['_config_path'], Q.__file__, str(Q.HERE / 'test_resume.py')):
                def digest(path):
                    if str(path) == str(bad_path):
                        return 'changed'
                    return config['_config_sha256'] if str(path) == config['_config_path'] else config['script_sha256']
                with patch.object(Q, 'sha', side_effect=digest), \
                        patch.object(Q, 'prior', side_effect=AssertionError('Must not load a changed controller')):
                    with self.assertRaises(Q.IntegrityError):
                        Q.source_guard(config)

    def test_every_source_and_runtime_pin_is_immutable(self):
        with tempfile.TemporaryDirectory() as directory:
            config, baseline, authorization, digest = self.source_fixture(Path(directory))
            paths = [str(Path(directory) / name) for name in ('producer.jl', 'runtime-pins.toml', 'input_plan.toml')]
            config['source_pins'] = {path: 'a' * 64 for path in paths}
            q = types.SimpleNamespace(source_guard=lambda old: None)
            for changed in paths:
                with patch.object(Q, 'sha', side_effect=lambda path, changed=changed: 'changed' if str(path) == changed else digest(path)), \
                        patch.object(Q, 'prior', return_value=q), patch.object(Q, 'old_config', return_value={}), \
                        patch.object(Q, 'read_json', return_value=baseline), patch.object(Q, 'read_toml', return_value=authorization):
                    with self.assertRaisesRegex(Q.IntegrityError, 'Pinned resume evidence changed'):
                        Q.source_guard(config)

    def test_original_scientific_and_runtime_guard_is_not_bypassed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config, baseline, authorization, digest = self.source_fixture(root)
            q = types.SimpleNamespace(source_guard=lambda old: None)
            with patch.object(Q, 'HERE', root), patch.object(Q, 'CONTROL', root / 'control'), \
                    patch.object(Q, 'OUTPUT', root / 'output'), patch.object(Q, 'sha', side_effect=digest), \
                    patch.object(Q, 'prior', return_value=q), patch.object(Q, 'old_config', return_value={'frozen': True}), \
                    patch.object(Q, 'read_json', return_value=baseline), patch.object(Q, 'read_toml', return_value=authorization), \
                    patch.object(Q, 'repair_guard'), patch.object(Q, 'failed_attempt_guard'), \
                    patch.object(q, 'source_guard', side_effect=Q.IntegrityError('Frozen runtime/source changed')) as guard:
                with self.assertRaisesRegex(Q.IntegrityError, 'Frozen runtime/source changed'):
                    Q.source_guard(config)
                guard.assert_called_once_with({'frozen': True})

    def test_existing438_receipt_marker_state_hashes_are_all_rechecked(self):
        baseline = self.baseline()
        q = types.SimpleNamespace(selected_ids=self.ids)
        seen = []
        def digest(path):
            path = Path(path)
            seen.append(path)
            return {'cases': 'r' * 64, 'case_completion': 'm' * 64, 'states': 's' * 64}[path.parent.name]
        with patch.object(Q, 'read_json', return_value=baseline), patch.object(Q, 'prior', return_value=q), \
                patch.object(Q, 'sha', side_effect=digest):
            self.assertEqual(Q.preserved_inventory({}), baseline['audit']['cases'])
        self.assertEqual(len(seen), 438 * 3)
        self.assertEqual({p.name for p in seen if p.parent.name == 'states'}, {case + '.jls' for case in self.ids()[:438]})

    def test_preserved_inventory_rejects_wrong_count_or_nonprefix(self):
        for change in ('missing', 'foreign'):
            baseline = self.baseline()
            first = next(iter(baseline['audit']['cases']))
            entry = baseline['audit']['cases'].pop(first)
            if change == 'foreign':
                baseline['audit']['cases']['foreign-id'] = entry
            with patch.object(Q, 'read_json', return_value=baseline), \
                    patch.object(Q, 'prior', return_value=types.SimpleNamespace(selected_ids=self.ids)), \
                    patch.object(Q, 'sha', side_effect=AssertionError('Bad prefix must not be trusted')):
                with self.assertRaisesRegex(Q.IntegrityError, 'exactly first438'):
                    Q.preserved_inventory({})

    def test_preserved_inventory_rejects_every_changed_artifact_class(self):
        baseline = self.baseline()
        for changed_class in ('cases', 'case_completion', 'states'):
            def digest(path):
                parent = Path(path).parent.name
                return 'changed' if parent == changed_class else {'cases': 'r' * 64, 'case_completion': 'm' * 64, 'states': 's' * 64}[parent]
            with patch.object(Q, 'read_json', return_value=baseline), \
                    patch.object(Q, 'prior', return_value=types.SimpleNamespace(selected_ids=self.ids)), \
                    patch.object(Q, 'sha', side_effect=digest):
                with self.assertRaisesRegex(Q.IntegrityError, 'Preserved checkpoint changed'):
                    Q.preserved_inventory({})

    def test_final_audit_must_preserve_prior438_identities_exactly(self):
        baseline = self.baseline()
        with patch.object(Q, 'read_json', return_value=baseline), \
                patch.object(Q, 'prior', return_value=types.SimpleNamespace(selected_ids=self.ids)):
            Q.preserved_inventory({}, baseline['audit'])
            for key in ('receipt_sha256', 'marker_sha256', 'state_sha256'):
                changed = {'cases': {case: dict(entry) for case, entry in baseline['audit']['cases'].items()}}
                changed['cases'][self.ids()[437]][key] = 'changed'
                with self.assertRaisesRegex(Q.IntegrityError, 'changed during continuation'):
                    Q.preserved_inventory({}, changed)

    def test_wrapper_command_cannot_expand_count_range_or_receiver(self):
        q = types.SimpleNamespace(RUNNER=Path('/mock/frozen-runner'))
        with patch.object(Q, 'prior', return_value=q):
            command = Q.wrapper_command({})
        self.assertEqual(command[-2:], ['--max-new-cases', '314'])
        self.assertIn(Q.SOURCE, command)
        self.assertEqual(command[command.index('--case-start') + 1], '8273')
        self.assertEqual(command[command.index('--case-end') + 1], '9024')
        self.assertEqual(command[command.index('--hydrophone') + 1], '3')
        self.assertEqual(command[command.index('--rate') + 1], '1/2')
        self.assertEqual(command[2], str(Q.HERE / 'resume_final752.jl'))

    def test_consumed_launch_without_terminal_cannot_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'launch.json').write_text('{}')
            with patch.object(Q, 'CONTROL', root), patch.object(Q, 'locks', no_locks), patch.object(Q, 'stop_guard', no_stop), \
                    patch.object(Q.subprocess, 'run', side_effect=AssertionError('No retry')):
                with self.assertRaisesRegex(Q.IntegrityError, 'Consumed continuation launch; no automatic retry'):
                    Q.run_once(self.config(root))

    def test_terminal_receipt_returns_without_launch_and_rejects_foreign_config(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'launch.json').write_text('{}')
            for digest in ('c' * 64, 'foreign'):
                terminal = dict(state='complete', config_sha256=digest)
                (root / 'terminal.json').write_text(json.dumps(terminal))
                with patch.object(Q, 'CONTROL', root), patch.object(Q, 'locks', no_locks), patch.object(Q, 'stop_guard', no_stop), \
                        patch.object(Q.subprocess, 'run', side_effect=AssertionError('No retry')):
                    if digest == 'c' * 64:
                        self.assertEqual(Q.run_once(self.config(root)), terminal)
                    else:
                        with self.assertRaisesRegex(Q.IntegrityError, 'Foreign terminal receipt'):
                            Q.run_once(self.config(root))

    def test_failed_worker_consumes_launch_and_is_never_retried(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config = self.config(root)
            with patch.object(Q, 'CONTROL', root), patch.object(Q, 'locks', no_locks), patch.object(Q, 'stop_guard', no_stop), \
                    patch.object(Q, 'preflight', return_value=dict(state='eligible', baseline_sha256='b' * 64)), \
                    patch.object(Q, 'wrapper_command', return_value=['frozen-wrapper', '314']), \
                    patch.object(Q, 'sha', return_value='a' * 64), \
                    patch.object(Q, 'atomic_json', side_effect=toy_atomic), \
                    patch.object(Q.subprocess, 'run', return_value=types.SimpleNamespace(returncode=75)) as run:
                with self.assertRaisesRegex(Q.IntegrityError, 'no automatic retry'):
                    Q.run_once(config)
                self.assertTrue((root / 'launch.json').is_file())
                self.assertTrue((root / 'failure.json').is_file())
                with self.assertRaisesRegex(Q.IntegrityError, 'Consumed continuation launch'):
                    Q.run_once(config)
                self.assertEqual(run.call_count, 1)

    def test_disk_shortfall_prevents_checkpoint_read_and_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            q = types.SimpleNamespace(h1_gate=lambda **kw: dict(state='eligible'))
            with patch.object(Q, 'CONTROL', root), patch.object(Q, 'source_guard'), patch.object(Q, 'prior_idle'), \
                    patch.object(Q, 'prior', return_value=q), patch.object(Q, 'disk_budget', return_value=dict(disk_ready=False)), \
                    patch.object(Q, 'checkpoint_audit', side_effect=AssertionError('Do not hash or launch without budget')):
                with self.assertRaisesRegex(Q.IntegrityError, 'Insufficient space'):
                    Q.preflight(self.config(root))

    def test_waiting_route_or_h1_does_not_hash_checkpoints_or_consume_launch(self):
        for state in ('waiting_route', 'waiting_h1'):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                gate = dict(state=state, reason='mocked only')
                q = types.SimpleNamespace(h1_gate=lambda **kw: gate)
                with patch.object(Q, 'CONTROL', root), patch.object(Q, 'source_guard'), patch.object(Q, 'prior_idle'), \
                        patch.object(Q, 'prior', return_value=q), \
                        patch.object(Q, 'checkpoint_audit', side_effect=AssertionError('No checkpoint work while waiting')):
                    self.assertEqual(Q.preflight(self.config(root)), gate)
                with patch.object(Q, 'CONTROL', root), patch.object(Q, 'locks', no_locks), patch.object(Q, 'stop_guard', no_stop), \
                        patch.object(Q, 'preflight', return_value=gate), patch.object(Q, 'atomic_json', side_effect=toy_atomic), \
                        patch.object(Q.subprocess, 'run', side_effect=AssertionError('No worker while waiting')):
                    self.assertEqual(Q.run_once(self.config(root)), gate)
                self.assertFalse((root / 'launch.json').exists())
                self.assertFalse((root / 'failure.json').exists())
                self.assertEqual(json.loads((root / 'status.json').read_text())['state'], state)

    def test_execute_guard_cannot_reopen_output_when_readiness_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            config = self.config(Path(directory))
            command = ['frozen-wrapper', '314']
            launch = dict(config_sha256=config['_config_sha256'], command=command, initial_cases=438, max_new_cases=314)
            q = types.SimpleNamespace(owns_route=lambda: None)
            for state in ('waiting_route', 'waiting_h1'):
                with patch.object(Q, 'prior', return_value=q), patch.object(Q, 'read_json', return_value=launch), \
                        patch.object(Q, 'wrapper_command', return_value=command), \
                        patch.object(Q, 'preflight', return_value=dict(state=state)), \
                        patch.object(Q, 'verify_archived_stop', side_effect=AssertionError('Never consume STOP without readiness')):
                    with self.assertRaises(Q.IntegrityError):
                        Q.execute_guard(config)

    def test_failure_toml_blocks_a_new_launch_without_being_removed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'failure.toml').write_bytes(b'status="failed"\n')
            q = types.SimpleNamespace(h1_gate=lambda **kw: dict(state='eligible'))
            with patch.object(Q, 'CONTROL', root), patch.object(Q, 'source_guard'), patch.object(Q, 'prior_idle'), \
                    patch.object(Q, 'prior', return_value=q), \
                    patch.object(Q, 'disk_budget', side_effect=AssertionError('Failure must block before budgeting')):
                with self.assertRaisesRegex(Q.IntegrityError, 'failure/stop'):
                    Q.preflight(self.config(root))
            self.assertEqual((root / 'failure.toml').read_bytes(), b'status="failed"\n')

    def test_stop_while_waiting_does_not_change_preserved_output_stop(self):
        for child_started in (False, True):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                control, output = root / 'control', root / 'output'
                control.mkdir(); output.mkdir()
                old_stop = output / 'STOP'
                old_stop.write_bytes(b'preserve historical stop\n')
                handlers = {}
                def register(number, handler):
                    previous = handlers.get(number)
                    handlers[number] = handler
                    return previous
                with patch.object(Q, 'CONTROL', control), patch.object(Q, 'OUTPUT', output), \
                        patch.object(Q, 'atomic_json', side_effect=toy_atomic), patch.object(Q.signal, 'signal', side_effect=register):
                    with Q.stop_guard() as request:
                        request['child_started'] = child_started
                        handlers[Q.signal.SIGTERM](Q.signal.SIGTERM, None)
                        self.assertTrue(request['stop'])
                self.assertTrue((control / 'STOP').is_file())
                self.assertTrue((control / 'cancelled.json').is_file())
                # Merely spawning the guarded child does not release the receiver.
                # A signal in the pre-archive window must preserve the original hash.
                self.assertEqual(old_stop.read_bytes(), b'preserve historical stop\n')
                self.assertFalse((control / 'archived-output-STOP').exists())

    def test_checkpoint_boundary_cannot_audit_a_different_number(self):
        q = types.SimpleNamespace(source_guard=lambda config: None)
        with patch.object(Q, 'prior', return_value=q), patch.object(Q, 'old_config', return_value={}):
            for count, completed in ((437, False), (439, False), (752, False), (438, True), (753, True), (True, False)):
                with self.assertRaises(Q.IntegrityError):
                    Q.checkpoint_audit(count, completed=completed)

    def test_existing438_state_readback_and_physical_identities_stay_in_audit(self):
        source = Path(Q.__file__).read_text()
        required = ('q.verify_readback(receipt, state_sha)', "marker.get('receipt_sha256') == receipt_sha",
                    "actual.get('canonical_five_hashes_agree') is True", "actual.get('reference_match') is True",
                    "actual.get('prospective_new_inputs') is True", "receipt.get('iterations_run') == 50",
                    "configuration.get('formula') == '2log1p(E/2)'", "configuration.get('weight_formula') == '2/(2+E)'",
                    'q.source_guard(config)', 'sha(entry[\'path\']) == entry[\'sha256\']')
        self.assertTrue(all(fragment in source for fragment in required))


    def repair_fixture(self, root):
        gitdir = root / 'permanent.git'
        common = root / 'permanent-common.git'
        gitdir.mkdir(); common.mkdir()
        proof = dict(schema_version=1, status='passed', source_commit=Q.SOURCE,
            original_worktree=str(root / 'frozen'), original_commit_verified=True,
            tracked_files_verified=True, permanent_metadata=True, source_files_modified=False)
        path = root / 'metadata-repair-proof.json'
        path.write_text(json.dumps(proof))
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        config = dict(metadata_repair_proof_path=str(path), metadata_repair_proof_sha256=digest,
                      source_pins={str(path): digest})
        replies = dict(HEAD=Q.SOURCE, **{'--absolute-git-dir':str(gitdir), '--git-common-dir':str(common)})
        calls = []
        def run(command, **kwargs):
            calls.append(command)
            key = command[-1]
            output = replies.get(key, '')
            return types.SimpleNamespace(stdout=output)
        return path, config, proof, replies, calls, run

    def test_repair_requires_real_head_and_clean_tracked_files_before_launch(self):
        # Place toy metadata under permanent /home-backed directory via TemporaryDirectory(dir=HERE).
        # No actual Git operations occur: only the injected subprocess is used.
        with tempfile.TemporaryDirectory(dir=Q.HERE) as directory:
            root = Path(directory)
            path, config, proof, replies, calls, run = self.repair_fixture(root)
            with patch.object(Q, 'REPAIR_PROOF', path), patch.object(Q, 'FROZEN_WORKTREE', root / 'frozen'), \
                    patch.object(Q.subprocess, 'run', side_effect=run):
                self.assertEqual(Q.repair_guard(config), config['metadata_repair_proof_sha256'])
            self.assertEqual([command[5:] for command in calls],
                [['rev-parse','HEAD'],['rev-parse','--absolute-git-dir'],
                 ['rev-parse','--git-common-dir'],['diff','--name-only','HEAD','--']])

    def test_repair_rejects_wrong_head_temporary_metadata_dirty_tree_and_unpinned_proof(self):
        for failure in ('head', 'temporary', 'dirty', 'unpin', 'proof'):
            with tempfile.TemporaryDirectory(dir=Q.HERE) as directory:
                root = Path(directory)
                path, config, proof, replies, calls, run = self.repair_fixture(root)
                if failure == 'head':
                    replies['HEAD'] = 'changed'
                if failure == 'temporary':
                    replies['--absolute-git-dir'] = '/tmp'
                if failure == 'unpin':
                    config['source_pins'] = {}
                if failure == 'proof':
                    proof['source_files_modified'] = True
                    path.write_text(json.dumps(proof))
                    config['metadata_repair_proof_sha256'] = Q.sha(path)
                    config['source_pins'][str(path)] = Q.sha(path)
                def changed_run(command, **kwargs):
                    if failure == 'dirty' and command[-1] == '--':
                        return types.SimpleNamespace(stdout='tracked.jl')
                    return run(command, **kwargs)
                with patch.object(Q, 'REPAIR_PROOF', path), patch.object(Q, 'FROZEN_WORKTREE', root / 'frozen'), \
                        patch.object(Q.subprocess, 'run', side_effect=changed_run):
                    with self.assertRaises(Q.IntegrityError):
                        Q.repair_guard(config)

    def test_missing_git_metadata_fails_in_preflight_without_consuming_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config = self.config(root)
            with patch.object(Q, 'CONTROL', root), patch.object(Q, 'locks', no_locks), patch.object(Q, 'stop_guard', no_stop), \
                    patch.object(Q, 'preflight', side_effect=Q.IntegrityError('Repaired Git HEAD differs')), \
                    patch.object(Q, 'atomic_json', side_effect=toy_atomic), \
                    patch.object(Q.subprocess, 'run', side_effect=AssertionError('No launch after failed Git guard')):
                with self.assertRaisesRegex(Q.IntegrityError, 'Repaired Git'):
                    Q.run_once(config)
            self.assertFalse((root / 'launch.json').exists())
            self.assertTrue((root / 'failure.json').is_file())

    def test_failed001_entire_chain_is_pinned_and_checked_read_only(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            seen = []
            with patch.object(Q, 'FAILED', root), patch.object(Q, 'sha', side_effect=lambda path: seen.append(Path(path)) or 'changed'):
                with self.assertRaisesRegex(Q.IntegrityError, 'Failed001 preserved evidence changed'):
                    Q.failed_attempt_guard()
            self.assertEqual(seen, [root / 'resume.py'])
            self.assertEqual(len(Q.FAILED_PINS), 11)
            for key in ('control/baseline.json','control/guard-passed.json','control/launch.json',
                        'control/failure.json','control/failure.toml','control/worker.log','control/archived-output-STOP'):
                self.assertIn(key, Q.FAILED_PINS)

    def test_previously_archived_stop_is_only_read_never_recreated_or_deleted(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            failed, output, control = root / 'failed', root / 'output', root / 'control'
            (failed / 'control').mkdir(parents=True); output.mkdir(); control.mkdir()
            archive = failed / 'control/archived-output-STOP'
            archive.write_bytes(b'preserve original STOP\n')
            digest = Q.sha(archive)
            baseline = dict(original_output_stop_sha256=digest)
            pins = {'control/archived-output-STOP': digest}
            with patch.object(Q, 'FAILED', failed), patch.object(Q, 'OUTPUT', output), patch.object(Q, 'CONTROL', control), \
                    patch.object(Q, 'FAILED_PINS', pins), patch.object(Q, 'read_json', return_value=baseline):
                self.assertEqual(Q.verify_archived_stop({}), digest)
                self.assertFalse((control / 'archived-output-STOP').exists())
                self.assertFalse((output / 'STOP').exists())
                self.assertEqual(archive.read_bytes(), b'preserve original STOP\n')
                (output / 'STOP').write_bytes(b'new stop must block')
                with self.assertRaisesRegex(Q.IntegrityError, 'new output STOP'):
                    Q.verify_archived_stop({})
                self.assertEqual((output / 'STOP').read_bytes(), b'new stop must block')
                self.assertEqual(archive.read_bytes(), b'preserve original STOP\n')

    def test_new_stop_after_guard_does_not_mutate_failed001_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            control, output = root / 'control', root / 'output'
            control.mkdir(); output.mkdir()
            (control / 'guard-passed.json').write_text('{}')
            handlers = {}
            def register(number, handler):
                previous = handlers.get(number)
                handlers[number] = handler
                return previous
            with patch.object(Q, 'CONTROL', control), patch.object(Q, 'OUTPUT', output), \
                    patch.object(Q, 'atomic_json', side_effect=toy_atomic), patch.object(Q.signal, 'signal', side_effect=register):
                with Q.stop_guard() as request:
                    request['child_started'] = True
                    handlers[Q.signal.SIGTERM](Q.signal.SIGTERM, None)
            self.assertTrue((output / 'STOP').is_file())
            self.assertTrue((control / 'STOP').is_file())
            self.assertFalse((control / 'archived-output-STOP').exists())

    def test_repair_and_failed_cause_are_bound_before_original_source_guard(self):
        source = Path(Q.__file__).read_text()
        body = source[source.index('def source_guard(config):'):source.index('def load_config(')]
        self.assertLess(body.index('repair_guard(config)'), body.index('q.source_guard(old)'))
        self.assertLess(body.index('failed_attempt_guard()'), body.index('q.source_guard(old)'))
        self.assertIn("failed_attempt_baseline_sha256=FAILED_PINS['control/baseline.json']", source)
        self.assertNotIn('os.rename(', source)
        self.assertNotIn('os.unlink(', source)
        self.assertNotIn('def archive_stop(', source)

if __name__ == '__main__':
    unittest.main()

