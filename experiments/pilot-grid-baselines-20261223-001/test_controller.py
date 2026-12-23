"""Policy tests only: no receiver, Julia process, physical recording, or Git write."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('pilot_baseline_controller', Path(__file__).with_name('controller.py'))
C = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(C)


def complete(root, case, run='a' * 64):
    directory = Path(root) / 'cases' / case['case_id']
    directory.mkdir(parents=True)
    configuration = Path(root) / 'frozen/configs' / (case['configuration'] + '.toml')
    if not configuration.exists():
        C.write_new(configuration, b'mock configuration')
    C.write_new(directory / 'state.jls', b'mock saved state; not Julia serialization')
    inp = dict(case, schema_version=1, run_sha256=run,
               capture_sha256=C.CAPTURE_HASHES[case['red'] - 1], configuration_sha256=C.sha(configuration),
               **{key: 'c' * 64 for key in ('graph_sha256', 'payload_sha256', 'transmitted_sha256',
                  'replayed_sha256', 'noise_sha256', 'received_sha256', 'corrected_sha256')})
    C.write_new(directory / 'input.toml', C.toml_bytes(inp))
    for receiver in C.RECEIVERS:
        row = dict(case, schema_version=1, status='complete', numerical_status='passed', run_sha256=run, receiver=receiver,
                   input_sha256=C.sha(directory / 'input.toml'), state_sha256=C.sha(directory / 'state.jls'),
                   payload_errors=0, syndrome=0, known_bits_valid=True, strict_accepted=True,
                   solve_seconds=0.0, decode_seconds=0.01, saved_state_readback_exact=True,
                   exact_payload=True, decoder_iterations=8)
        C.write_new(directory / (receiver + '.toml'), C.toml_bytes(row))
    artifacts = {name: C.sha(directory / name) for name in
                 ('input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml')}
    fields = dict(schema_version=1, status='complete', run_sha256=run, case_id=case['case_id'])
    data = C.toml_bytes(fields) + b'\n[artifacts]\n' + ''.join(
        f'{C.scalar(name)} = {C.scalar(digest)}\n' for name, digest in artifacts.items()).encode()
    C.write_new(directory / 'complete.toml', data)
    return directory


def reseal(directory):
    marker = C.toml(directory / 'complete.toml')
    for name in marker['artifacts']:
        marker['artifacts'][name] = C.sha(directory / name)
    artifacts = marker.pop('artifacts')
    data = C.toml_bytes(marker) + b'\n[artifacts]\n' + ''.join(
        f'{C.scalar(name)} = {C.scalar(digest)}\n' for name, digest in artifacts.items()).encode()
    (directory / 'complete.toml').write_bytes(data)


class PolicyTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='pilot-baseline-test-')
        self.root = Path(self.temporary.name)
        self.case = C.all_cases()[0]

    def tearDown(self):
        self.temporary.cleanup()

    def test_exact_scope_unique_and_grouping(self):
        cases = C.all_cases()
        self.assertEqual(len(cases), 10152)
        self.assertEqual(len({c['case_id'] for c in cases}), 10152)
        self.assertEqual({c['pilot'] for c in cases}, set(C.PILOTS))
        self.assertEqual({c['hydrophone'] for c in cases}, {1, 2, 3})
        self.assertEqual({c['red'] for c in cases}, {1, 2, 3, 4})
        self.assertEqual({c['snr_db'] for c in cases}, {10, 20, 30})
        self.assertEqual({c['frame'] for c in cases}, set(range(1, 48)))
        self.assertEqual(len({(c['pilot'], c['hydrophone']) for c in cases[:564]}), 1)
        self.assertEqual([c['snr_db'] for c in cases[:3]], [10, 20, 30])

    def test_toml_round_trip(self):
        obj = dict(name='unicode α and "quotes"', enabled=False,
                   rows=[dict(a=2, b='line\nnew', c=True)])
        self.assertEqual(C.tomllib.loads(C.toml_bytes(obj).decode()), obj)

    def test_new_evidence_never_overwritten(self):
        p = self.root / 'evidence'
        C.write_new(p, b'original')
        with self.assertRaises(FileExistsError):
            C.write_new(p, b'changed')
        self.assertEqual(p.read_bytes(), b'original')

    def test_symlink_rejected(self):
        p = self.root / 'original'
        p.write_bytes(b'original')
        link = self.root / 'alias'
        link.symlink_to(p)
        with self.assertRaisesRegex(ValueError, 'symlinked'):
            C.sha(link)

    def test_project_filter_keeps_source_not_old_results(self):
        source = self.root / 'source'
        source.mkdir()
        for name in ('fixtures.jl', 'Project.toml', 'Manifest.toml'):
            (source / name).write_text('mock')
        (source / 'sources').mkdir()
        (source / 'sources' / 'runtime.jl').write_text('source')
        (source / 'results').mkdir()
        (source / 'results' / 'old-state.jls').write_text('old evidence')
        C.copy_project(source, self.root / 'frozen')
        self.assertTrue((self.root / 'frozen/sources/runtime.jl').is_file())
        self.assertFalse((self.root / 'frozen/results').exists())

    def test_valid_completion(self):
        complete(self.root, self.case)
        self.assertEqual(len(C.completed_case(self.root, self.case, 'a' * 64)), 2)

    def test_missing_completion_refuses_partial_directory(self):
        (self.root / 'cases' / self.case['case_id']).mkdir(parents=True)
        with self.assertRaisesRegex(ValueError, 'Missing'):
            C.completed_case(self.root, self.case, 'a' * 64)

    def test_mutated_state_refuses_resume(self):
        directory = complete(self.root, self.case)
        (directory / 'state.jls').write_bytes(b'altered')
        with self.assertRaisesRegex(ValueError, 'hash differs'):
            C.completed_case(self.root, self.case, 'a' * 64)

    def test_foreign_run_refuses_resume(self):
        complete(self.root, self.case)
        with self.assertRaisesRegex(ValueError, 'identity differs'):
            C.completed_case(self.root, self.case, 'b' * 64)

    def test_wrong_geometry_refuses_even_resealed_marker(self):
        directory = complete(self.root, self.case)
        path = directory / 'standard_ofdm.toml'
        row = C.toml(path)
        row['hydrophone'] = 2
        path.write_bytes(C.toml_bytes(row))
        reseal(directory)
        with self.assertRaisesRegex(ValueError, 'coordinate differs'):
            C.completed_case(self.root, self.case, 'a' * 64)

    def test_false_readback_refuses(self):
        directory = complete(self.root, self.case)
        path = directory / 'standard_ofdm.toml'
        row = C.toml(path)
        row['saved_state_readback_exact'] = False
        path.write_bytes(C.toml_bytes(row))
        reseal(directory)
        with self.assertRaisesRegex(ValueError, 'readback'):
            C.completed_case(self.root, self.case, 'a' * 64)

    def test_native_acceptance_not_redefined(self):
        directory = complete(self.root, self.case)
        path = directory / 'standard_ofdm.toml'
        row = C.toml(path)
        row['strict_accepted'] = False  # Native CRC may reject despite zero syndrome.
        path.write_bytes(C.toml_bytes(row))
        reseal(directory)
        self.assertFalse(C.completed_case(self.root, self.case, 'a' * 64)[0]['strict_accepted'])

    def test_source_growth_and_mutation_detected(self):
        p = self.root / 'source.jl'
        p.write_text('original')
        records = C.inventory(self.root)
        p.write_text('changed')
        with self.assertRaisesRegex(ValueError, 'changed'):
            C.check_entries(records)

    def test_disk_reserve(self):
        with patch.object(C.shutil, 'disk_usage', return_value=type('Disk', (), {'free': C.RESERVE - 1})()):
            with self.assertRaisesRegex(ValueError, '10 GiB'):
                C.check_space(self.root)

    def test_lock_inherited_same_inode_and_exclusive(self):
        p = self.root / 'lock'
        p.write_bytes(b'preserve me')
        before = p.stat()
        with C.numerical_lock(p, (before.st_dev, before.st_ino)) as fd:
            self.assertTrue(os.get_inheritable(fd))
            code = 'import fcntl,os,sys; fd=int(sys.argv[1]); fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB); print(os.fstat(fd).st_ino)'
            output = subprocess.check_output([C.sys.executable, '-c', code, str(fd)], pass_fds=(fd,), text=True)
            self.assertEqual(int(output), before.st_ino)
            fd2 = os.open(p, os.O_RDWR)
            try:
                with self.assertRaises(BlockingIOError):
                    C.fcntl.flock(fd2, C.fcntl.LOCK_EX | C.fcntl.LOCK_NB)
            finally:
                os.close(fd2)
        self.assertEqual(p.read_bytes(), b'preserve me')
        self.assertEqual(p.stat().st_ino, before.st_ino)

    def test_lock_wrong_inode_refused(self):
        p = self.root / 'lock'
        p.write_bytes(b'unchanged')
        with self.assertRaisesRegex(ValueError, 'inode differs'):
            with C.numerical_lock(p, (0, 0)):
                self.fail('wrong lock acquired')

    def test_git_identity_binds_committed_implementation(self):
        implementation = self.root / 'experiments/new-implementation'
        implementation.mkdir(parents=True)
        (implementation / 'controller.py').write_bytes(b'committed implementation')
        grid = self.root / 'tools/run_pilot_grid_campaign.jl'
        grid.parent.mkdir()
        grid.write_bytes(b'original grid')
        digest = C.sha(grid)
        def read_git(command, text=False):
            if command[-2:] == ['rev-parse', 'HEAD']:
                return 'a' * 40 + '\n'
            return b'original grid' if command[-1].endswith('tools/run_pilot_grid_campaign.jl') else b'committed implementation'
        with patch.object(C, 'HERE', implementation), patch.object(C, 'ORIGINAL_GRID_SHA256', digest), \
             patch.object(C.subprocess, 'check_output', side_effect=read_git):
            commit, path = C.git_identity()
            self.assertEqual((commit, path), ('a' * 40, grid))
            (implementation / 'controller.py').write_bytes(b'uncommitted edit')
            with self.assertRaisesRegex(ValueError, 'differs from its committed'):
                C.git_identity()

    def test_git_identity_requires_full_commit(self):
        with patch.object(C.subprocess, 'check_output', return_value='abc123\n'):
            with self.assertRaisesRegex(ValueError, 'full Git source commit'):
                C.git_identity()

    def test_worker_failure_records_no_retry(self):
        r = dict(_sha256='a' * 64, julia='/nonexistent/mock-julia', project_root=str(self.root),
                 implementation_root=str(self.root), source_files=[])
        with patch.object(C, 'check_space'), patch.object(C.subprocess, 'run',
                return_value=subprocess.CompletedProcess([], 1)):
            with self.assertRaisesRegex(ValueError, 'Worker failed'):
                C.run_batch(self.root, r, [self.case], 1, 'preflight')
        self.assertTrue(next((self.root / 'attempts').glob('*/failure.json')).is_file())
        self.assertFalse(list((self.root / 'attempts').glob('*/finished.json')))
        with self.assertRaisesRegex(ValueError, 'Unfinished attempt'):
            C.validate_attempts(self.root, 'a' * 64)

    def test_successful_batch_attempt_and_single_count(self):
        r = dict(_sha256='a' * 64, julia='/mock-julia', project_root=str(self.root),
                 implementation_root=str(self.root), source_files=[])
        def fake(*args, **kwargs):
            self.assertEqual(kwargs['env']['JULIA_NUM_THREADS'], '1')
            self.assertEqual(kwargs['pass_fds'], (1,))
            complete(self.root, self.case)
            return subprocess.CompletedProcess([], 0)
        with patch.object(C, 'check_space'), patch.object(C.subprocess, 'run', side_effect=fake):
            done = C.run_batch(self.root, r, [self.case], 1, 'preflight')
        C.validate_attempts(self.root, 'a' * 64)
        self.assertEqual(len(done), 1)
        status = C.status(self.root, r, 'preflight_passed', done)
        self.assertEqual((status['completed_inputs'], status['completed_decodes']), (1, 2))


if __name__ == '__main__':
    unittest.main()
