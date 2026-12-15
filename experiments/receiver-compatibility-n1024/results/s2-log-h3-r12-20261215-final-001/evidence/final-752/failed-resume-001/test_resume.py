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

    def test_stop_archival_moves_only_exact_reviewed_file_and_keeps_neighbors(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output, control = root / 'output', root / 'control'
            output.mkdir(); control.mkdir()
            stop = output / 'STOP'
            content = b'Exact reviewed receiver stop\n'
            stop.write_bytes(content)
            digest = hashlib.sha256(content).hexdigest()
            neighbors = [output / 'results.jls', output / 'STOP.other', control / 'STOP']
            for path in neighbors:
                path.write_bytes(b'preserve')
            with patch.object(Q, 'OUTPUT', output), patch.object(Q, 'CONTROL', control), \
                    patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=digest)):
                self.assertEqual(Q.archive_stop({}), digest)
            self.assertFalse(stop.exists())
            self.assertEqual((control / 'archived-output-STOP').read_bytes(), content)
            self.assertTrue(all(path.read_bytes() == b'preserve' for path in neighbors))

    def test_stop_archival_rejects_changed_missing_or_symlink_target(self):
        for mode in ('missing', 'changed', 'symlink'):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                output, control = root / 'output', root / 'control'
                output.mkdir(); control.mkdir()
                source = output / 'STOP'
                target = root / 'preserved-stop'
                target.write_bytes(b'original')
                if mode == 'changed':
                    source.write_bytes(b'changed')
                elif mode == 'symlink':
                    source.symlink_to(target)
                with patch.object(Q, 'OUTPUT', output), patch.object(Q, 'CONTROL', control), \
                        patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=hashlib.sha256(b'original').hexdigest())):
                    with self.assertRaisesRegex(Q.IntegrityError, 'Only the reviewed receiver STOP'):
                        Q.archive_stop({})
                self.assertFalse((control / 'archived-output-STOP').exists())
                self.assertEqual(target.read_bytes(), b'original')

    def test_stop_archive_destination_is_never_overwritten_or_followed(self):
        for mode in ('file', 'symlink'):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                output, control = root / 'output', root / 'control'
                output.mkdir(); control.mkdir()
                source, destination = output / 'STOP', control / 'archived-output-STOP'
                source.write_bytes(b'original')
                target = root / 'existing'
                target.write_bytes(b'preserve')
                if mode == 'file':
                    destination.write_bytes(b'preserve')
                else:
                    destination.symlink_to(target)
                with patch.object(Q, 'OUTPUT', output), patch.object(Q, 'CONTROL', control), \
                        patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=hashlib.sha256(b'original').hexdigest())):
                    with self.assertRaisesRegex(Q.IntegrityError, 'fresh on the same filesystem'):
                        Q.archive_stop({})
                self.assertEqual(source.read_bytes(), b'original')
                self.assertEqual(target.read_bytes(), b'preserve')

    def test_stop_archive_requires_same_filesystem_without_unlinking(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output, control = root / 'output', root / 'control'
            output.mkdir(); control.mkdir()
            source = output / 'STOP'
            source.write_bytes(b'original')
            original_stat = Path.stat
            def different_device(path, *args, **kwargs):
                result = original_stat(path, *args, **kwargs)
                return types.SimpleNamespace(st_dev=result.st_dev + 1) if path == control else result
            with patch.object(Q, 'OUTPUT', output), patch.object(Q, 'CONTROL', control), \
                    patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=hashlib.sha256(b'original').hexdigest())), \
                    patch.object(Path, 'stat', different_device), patch.object(Q.os, 'rename', side_effect=AssertionError('No cross-filesystem move')):
                with self.assertRaisesRegex(Q.IntegrityError, 'same filesystem'):
                    Q.archive_stop({})
            self.assertEqual(source.read_bytes(), b'original')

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

    def test_execute_guard_cannot_archive_stop_when_readiness_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            config = self.config(Path(directory))
            command = ['frozen-wrapper', '314']
            launch = dict(config_sha256=config['_config_sha256'], command=command, initial_cases=438, max_new_cases=314)
            q = types.SimpleNamespace(owns_route=lambda: None)
            for state in ('waiting_route', 'waiting_h1'):
                with patch.object(Q, 'prior', return_value=q), patch.object(Q, 'read_json', return_value=launch), \
                        patch.object(Q, 'wrapper_command', return_value=command), \
                        patch.object(Q, 'preflight', return_value=dict(state=state)), \
                        patch.object(Q, 'archive_stop', side_effect=AssertionError('Never consume STOP without readiness')):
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

    def test_stop_after_actual_archive_creates_new_stop_without_mutating_archived_original(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            control, output = root / 'control', root / 'output'
            control.mkdir(); output.mkdir()
            original = b'preserve historical stop exactly\n'
            original_sha = hashlib.sha256(original).hexdigest()
            (output / 'STOP').write_bytes(original)
            handlers = {}
            def register(number, handler):
                previous = handlers.get(number)
                handlers[number] = handler
                return previous
            with patch.object(Q, 'CONTROL', control), patch.object(Q, 'OUTPUT', output), \
                    patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=original_sha)), \
                    patch.object(Q, 'atomic_json', side_effect=toy_atomic), patch.object(Q.signal, 'signal', side_effect=register):
                with Q.stop_guard() as request:
                    request['child_started'] = True
                    self.assertEqual(Q.archive_stop({}), original_sha)
                    self.assertFalse((output / 'STOP').exists())
                    handlers[Q.signal.SIGTERM](Q.signal.SIGTERM, None)
                    self.assertTrue(request['stop'])
            self.assertEqual((control / 'archived-output-STOP').read_bytes(), original)
            self.assertEqual(Q.sha(control / 'archived-output-STOP'), original_sha)
            self.assertTrue((output / 'STOP').read_text().startswith('Resume signal '))
            self.assertNotEqual((output / 'STOP').read_bytes(), original)
            self.assertTrue((control / 'STOP').is_file())
            self.assertTrue((control / 'cancelled.json').is_file())

    def test_stop_rename_durably_syncs_source_and_destination_directories(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            control, output = root / 'control', root / 'output'
            control.mkdir(); output.mkdir()
            original = b'reviewed stop\n'
            (output / 'STOP').write_bytes(original)
            real_open, real_fsync = Q.os.open, Q.os.fsync
            with patch.object(Q, 'CONTROL', control), patch.object(Q, 'OUTPUT', output), \
                    patch.object(Q, 'read_json', return_value=dict(original_output_stop_sha256=hashlib.sha256(original).hexdigest())), \
                    patch.object(Q.os, 'open', wraps=real_open) as opened, patch.object(Q.os, 'fsync', wraps=real_fsync) as synced:
                Q.archive_stop({})
            self.assertEqual([call.args[0] for call in opened.call_args_list], [control, output])
            self.assertEqual(synced.call_count, 2)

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


if __name__ == '__main__':
    unittest.main()
