"""Policy tests only: no receiver, Julia process, physical recording, or Git write."""
import importlib.util
from contextlib import nullcontext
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


class ContinuationTests(unittest.TestCase):
    """Small authentic file closures exercise import policy without numerical jobs."""

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='pilot-continuation-test-')
        self.root = Path(self.temporary.name)
        self.cases = C.all_cases()[:3]
        self.plan_patch = patch.object(C, 'all_cases', return_value=self.cases)
        self.plan_patch.start()
        self.addCleanup(self.plan_patch.stop)
        self.addCleanup(self.temporary.cleanup)
        data = self.root / 'data'
        data.mkdir()
        self.captures = []
        for red in range(1, 5):
            path = data / f'red_{red}.mat'
            path.write_bytes(f'nonphysical test recording {red}'.encode())
            self.captures.append(dict(capture=red, path=str(path), sha256=C.sha(path), bytes=path.stat().st_size))
        capture_patch = patch.object(C, 'CAPTURE_HASHES', tuple(x['sha256'] for x in self.captures))
        capture_patch.start()
        self.addCleanup(capture_patch.stop)
        self.old = self.root / 'origin'
        self.new = self.root / 'continuation'
        self.origin = self.make_registration(self.old)

    def make_registration(self, root, imports=None, acquisition='native'):
        frozen = root / 'frozen'
        for label in ('project', 'package', 'configs', 'implementation'):
            (frozen / label).mkdir(parents=True)
        for label in ('project', 'package', 'implementation'):
            (frozen / label / 'source.jl').write_bytes(('mock ' + label).encode())
        for pilot in C.PILOTS:
            (frozen / 'configs' / f'n1024-{pilot}.toml').write_bytes(b'mock configuration')
        r = dict(schema_version=1, N=1024, rate='1/4', decoder_iterations=8,
                 input_cases=10152, receiver_decodes=20304, output_root=str(root),
                 lock_path=str(C.LOCK), lock_device=C.LOCK_ID[0], lock_inode=C.LOCK_ID[1], threads=1,
                 minimum_free_disk_bytes=C.RESERVE, automatic_retry=False, source_commit='a'*40,
                 original_grid_source_sha256=C.ORIGINAL_GRID_SHA256, capture_files=self.captures)
        if acquisition != 'native':
            for filename in (C.SPEED01_FILE, C.SPEED01_GATE_FILE):
                (frozen / 'implementation' / filename).write_bytes(('mock ' + filename).encode())
            r.update(acquisition_mode='speed01', acquisition_file=str(frozen / 'implementation' / C.SPEED01_FILE),
                     acquisition_sha256=C.sha(frozen / 'implementation' / C.SPEED01_FILE),
                     gate_script_file=str(frozen / 'implementation' / C.SPEED01_GATE_FILE),
                     gate_script_sha256=C.sha(frozen / 'implementation' / C.SPEED01_GATE_FILE))
        if imports is not None:
            manifest = root / 'import-manifest.json'
            C.save_new(manifest, imports)
            r.update(import_manifest_file=str(manifest), import_manifest_sha256=C.sha(manifest))
        r['source_files'] = C.inventory(frozen)
        C.write_new(root / 'registration.toml', C.toml_bytes(r))
        C.write_new(root / 'case-plan.toml', C.toml_bytes(dict(cases=self.cases)))
        C.save_new(root / 'preparation.json', dict(registration_sha256=C.sha(root / 'registration.toml'),
                   case_plan_sha256=C.sha(root / 'case-plan.toml')))
        return C.registration(root)

    def imported_run(self, acquisition='native'):
        directory = complete(self.old, self.cases[0], self.origin['_sha256'])
        manifest = C.build_import_manifest(self.old, self.new)
        return self.make_registration(self.new, manifest, acquisition), directory

    def test_import_retains_original_run_and_artifacts(self):
        r, directory = self.imported_run()
        before = {p.name: p.read_bytes() for p in directory.iterdir()}
        rows = C.collect_completed(self.new, r)[self.cases[0]['case_id']]
        self.assertEqual(rows[0]['run_sha256'], self.origin['_sha256'])
        self.assertEqual(rows[0]['origin_run_sha256'], self.origin['_sha256'])
        self.assertEqual(rows[0]['imported_into_registration_sha256'], r['_sha256'])
        self.assertFalse((self.new / 'cases').exists())
        self.assertEqual(before, {p.name: p.read_bytes() for p in directory.iterdir()})

    def test_partial_origin_case_excluded_and_recomputed_only_in_new_root(self):
        complete(self.old, self.cases[0], self.origin['_sha256'])
        partial = self.old / 'cases' / self.cases[1]['case_id']
        partial.mkdir()
        (partial / 'input.toml').write_bytes(b'preserve incomplete input')
        attempts = self.old / 'attempts' / '000001-campaign'
        attempts.mkdir(parents=True)
        (attempts / 'started.json').write_bytes(b'preserve unfinished attempt')
        manifest = C.build_import_manifest(self.old, self.new)
        self.assertEqual(manifest['imported_case_count'], 1)
        self.assertEqual(manifest['excluded_incomplete_case_ids'], [self.cases[1]['case_id']])
        r = self.make_registration(self.new, manifest)
        self.assertEqual(len(C.collect_completed(self.new, r)), 1)
        complete(self.new, self.cases[1], r['_sha256'])
        C.validate_attempts(self.new, r['_sha256'])  # Old unfinished attempt is not rewritten or adopted.
        status = C.status(self.new, r, 'verified_not_running')
        self.assertEqual((status['completed_inputs'], status['imported_inputs'], status['new_inputs']), (2, 1, 1))
        self.assertEqual((partial / 'input.toml').read_bytes(), b'preserve incomplete input')
        self.assertTrue((attempts / 'started.json').exists())

    def test_imported_state_tamper_rejected_even_with_resealed_origin_marker(self):
        r, directory = self.imported_run()
        (directory / 'state.jls').write_bytes(b'altered origin state')
        reseal(directory)
        with self.assertRaisesRegex(ValueError, 'completion marker changed'):
            C.collect_completed(self.new, r)

    def test_imported_marker_missing_rejected(self):
        r, directory = self.imported_run()
        (directory / 'complete.toml').unlink()
        with self.assertRaisesRegex(ValueError, 'snapshot changed'):
            C.collect_completed(self.new, r)

    def test_imported_artifact_missing_rejected(self):
        r, directory = self.imported_run()
        (directory / 'state.jls').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing'):
            C.collect_completed(self.new, r)

    def test_import_manifest_tamper_rejected(self):
        r, _ = self.imported_run()
        path = self.new / 'import-manifest.json'
        obj = json.loads(path.read_text())
        obj['imported_case_count'] = 0
        path.write_text(json.dumps(obj))
        with self.assertRaisesRegex(ValueError, 'manifest pin'):
            C.collect_completed(self.new, r)

    def test_origin_source_tamper_rejected(self):
        r, _ = self.imported_run()
        (self.old / 'frozen/project/source.jl').write_bytes(b'changed frozen source')
        with self.assertRaisesRegex(ValueError, 'Frozen source closure'):
            C.collect_completed(self.new, r)

    def test_origin_capture_tamper_rejected(self):
        r, _ = self.imported_run()
        Path(self.captures[0]['path']).write_bytes(b'altered physical input')
        with self.assertRaisesRegex(ValueError, 'Registered file changed'):
            C.collect_completed(self.new, r)

    def test_invalid_complete_marker_never_treated_as_partial(self):
        directory = self.old / 'cases' / self.cases[0]['case_id']
        directory.mkdir(parents=True)
        (directory / 'complete.toml').write_text('schema_version=1\nstatus="complete"\n')
        with self.assertRaisesRegex(ValueError, 'completion identity'):
            C.build_import_manifest(self.old, self.new)

    def test_duplicate_import_entry_rejected_even_when_manifest_pinned(self):
        complete(self.old, self.cases[0], self.origin['_sha256'])
        manifest = C.build_import_manifest(self.old, self.new)
        manifest['cases'].append(dict(manifest['cases'][0]))
        manifest['imported_case_count'] = 2
        with self.assertRaisesRegex(ValueError, 'Duplicate or foreign'):
            self.make_registration(self.new, manifest)

    def test_chained_import_origin_rejected(self):
        r, _ = self.imported_run()
        with self.assertRaisesRegex(ValueError, 'chained continuations'):
            C.build_import_manifest(self.new, self.root / 'third-run')

    def test_origin_preparation_tamper_rejected(self):
        r, _ = self.imported_run()
        path = self.old / 'preparation.json'
        obj = json.loads(path.read_text())
        obj['extra'] = 'unregistered change'
        path.write_text(json.dumps(obj))
        with self.assertRaisesRegex(ValueError, 'registration/preparation identity'):
            C.collect_completed(self.new, r)

    def test_origin_new_completion_refused_after_snapshot(self):
        r, _ = self.imported_run()
        complete(self.old, self.cases[1], self.origin['_sha256'])
        with self.assertRaisesRegex(ValueError, 'snapshot changed'):
            C.collect_completed(self.new, r)

    def test_imported_case_cannot_be_counted_twice(self):
        r, _ = self.imported_run()
        complete(self.new, self.cases[0], r['_sha256'])
        with self.assertRaisesRegex(ValueError, 'also recomputed'):
            C.collect_completed(self.new, r)

    def test_status_rechecks_origins_when_completed_map_supplied(self):
        r, directory = self.imported_run()
        done = C.collect_completed(self.new, r)
        (directory / 'state.jls').write_bytes(b'changed after collection')
        with self.assertRaisesRegex(ValueError, 'hash differs'):
            C.status(self.new, r, 'running', done)

    def test_import_execution_inputs_must_match(self):
        complete(self.old, self.cases[0], self.origin['_sha256'])
        manifest = C.build_import_manifest(self.old, self.new)
        original_inventory = C.inventory
        def changed_inventory(root):
            if Path(root) == self.new / 'frozen':
                (Path(root) / 'configs/n1024-p07.toml').write_bytes(b'different configuration')
            return original_inventory(root)
        with patch.object(C, 'inventory', side_effect=changed_inventory):
            with self.assertRaisesRegex(ValueError, 'execution inputs differ: configs'):
                self.make_registration(self.new, manifest)

    def test_new_local_result_keeps_new_registration(self):
        r, _ = self.imported_run()
        complete(self.new, self.cases[1], r['_sha256'])
        done = C.collect_completed(self.new, r)
        self.assertEqual(done[self.cases[0]['case_id']][0]['run_sha256'], self.origin['_sha256'])
        self.assertEqual(done[self.cases[1]['case_id']][0]['run_sha256'], r['_sha256'])
        self.assertNotIn('origin_run_sha256', done[self.cases[1]['case_id']][0])

    def test_campaign_resume_skips_imported_and_new_complete_cases(self):
        r, _ = self.imported_run()
        complete(self.new, self.cases[1], r['_sha256'])
        C.save_new(self.new / 'preflight.json', dict(status='passed', registration_sha256=r['_sha256'],
                   case_count=1, completed_case_ids=[self.cases[0]['case_id']]))
        calls = []
        def fake_batch(output, registration, cases, fd, phase):
            calls.append([case['case_id'] for case in cases])
            self.assertEqual((fd, phase), (7, 'campaign'))
            for case in cases:
                complete(output, case, registration['_sha256'])
            return {case['case_id']: C.completed_case(output, case, registration['_sha256']) for case in cases}
        args = type('Args', (), dict(output=str(self.new), action='campaign'))()
        with patch.object(C, 'numerical_lock', return_value=nullcontext(7)), \
             patch.object(C, 'run_batch', side_effect=fake_batch):
            C.execute(args)
        self.assertEqual(calls, [[self.cases[2]['case_id']]])
        self.assertEqual(json.loads((self.new / 'status.json').read_text())['completed_inputs'], 3)


class Speed01GateTests(unittest.TestCase):
    def setUp(self):
        self.r = dict(_sha256='a'*64, acquisition_mode='speed01',
                      acquisition_sha256='b'*64, gate_script_sha256='c'*64)
        self.cases = [next(case['case_id'] for case in C.all_cases()
                          if case['pilot'] == pilot and case['hydrophone'] == 1 + i % 3)
                      for i, pilot in enumerate(C.PILOTS)]
        self.report = dict(schema_version=1, status='passed', registration_sha256='a'*64,
                           acquisition_sha256='b'*64, gate_script_sha256='c'*64,
                           source_registration_sha256='d'*64,
                           comparison_case_ids=self.cases, **{key: True for key in C.GATE_CHECKS})

    def gate_artifacts(self, root):
        """Create explicit nonnumerical evidence to exercise hash-link policy."""
        root = Path(root)
        directory = root / 'speed01-gate'
        rows = []
        for case_id in self.cases:
            path = directory / 'cases' / (case_id + '.jls')
            C.write_new(path, ('mock test state; not Julia serialization: ' + case_id).encode())
            rows.append(dict(case_id=case_id, state_sha256=C.sha(path)))
        result = dict(schema_version=1, status='passed', comparison_cases=len(self.cases),
                      comparison_case_ids=self.cases, cases=rows,
                      registration_sha256=self.report['registration_sha256'],
                      source_registration_sha256=self.report['source_registration_sha256'],
                      **{key: True for key in C.GATE_CHECKS})
        scalars = {key: value for key, value in result.items() if not isinstance(value, list)}
        data = C.toml_bytes(scalars) + ('comparison_case_ids = [' + ', '.join(C.scalar(x) for x in self.cases) + ']\n').encode()
        data += C.toml_bytes(dict(cases=rows))
        C.write_new(directory / 'result.toml', data)
        plan = {case['case_id']: case for case in C.all_cases()}
        C.write_new(directory / 'cases.toml', C.toml_bytes(dict(cases=[plan[x] for x in self.cases])))
        started = dict(status='started', automatic_retry=False, registration_sha256='a'*64,
                       source_registration_sha256='d'*64, gate_script_sha256='c'*64,
                       case_list_sha256=C.sha(directory / 'cases.toml'))
        C.save_new(directory / 'started.json', started)
        report = dict(self.report, **result, result_sha256=C.sha(directory / 'result.toml'),
                      case_list_sha256=C.sha(directory / 'cases.toml'), started_sha256=C.sha(directory / 'started.json'))
        C.save_new(directory / 'report.json', report)
        C.save_new(directory / 'terminal.json', dict(status='passed', exit_code=0, automatic_retry=False,
                   report_sha256=C.sha(directory / 'report.json')))
        return report, directory / 'report.json'

    def test_gate_requires_six_pilots_and_three_hydrophones(self):
        C.validate_gate_report(self.report, self.r)
        self.report['comparison_case_ids'] = self.cases[:-1]
        with self.assertRaisesRegex(ValueError, 'six distinct'):
            C.validate_gate_report(self.report, self.r)

    def test_gate_rejects_single_hydrophone(self):
        self.report['comparison_case_ids'] = [next(case['case_id'] for case in C.all_cases()
              if case['pilot'] == pilot and case['hydrophone'] == 1) for pilot in C.PILOTS]
        with self.assertRaisesRegex(ValueError, 'six pilots and three hydrophones'):
            C.validate_gate_report(self.report, self.r)

    def test_gate_rejects_missing_or_false_equality(self):
        for key in C.GATE_CHECKS:
            for replacement in (None, False, 1):
                with self.subTest(key=key, replacement=replacement):
                    report = dict(self.report, **{key: replacement})
                    with self.assertRaisesRegex(ValueError, 'equality check'):
                        C.validate_gate_report(report, self.r)

    def test_gate_rejects_changed_source_and_script_pins(self):
        for key in ('registration_sha256', 'acquisition_sha256', 'gate_script_sha256'):
            with self.subTest(key=key):
                with self.assertRaisesRegex(ValueError, 'source pins'):
                    C.validate_gate_report(dict(self.report, **{key: 'd'*64}), self.r)

    def test_gate_rejects_native_mode_and_missing_acceptance(self):
        with self.assertRaisesRegex(ValueError, 'only for speed01'):
            C.validate_gate_report(self.report, dict(self.r, acquisition_mode='native'))
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as root:
            with self.assertRaisesRegex(ValueError, 'Missing'):
                C.check_gate(root, self.r)
        C.check_gate('/nonexistent/path/not/read/in/native/mode', dict(acquisition_mode='native'))

    def test_gate_acceptance_binds_exact_report_bytes(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            root = Path(temporary)
            report, source = self.gate_artifacts(root)
            args = type('Args', (), dict(output=str(root), report=str(source)))()
            with patch.object(C, 'registration', return_value=self.r):
                C.accept_gate(args)
            C.check_gate(root, self.r)
            report_path = root / 'speed01-gate.json'
            report_path.write_text(json.dumps(report) + '\n')
            with self.assertRaisesRegex(ValueError, 'acceptance pin'):
                C.check_gate(root, self.r)

    def test_gate_binds_origin_registration_when_importing(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            manifest = Path(temporary) / 'import-manifest.json'
            C.save_new(manifest, dict(source_registration_sha256='e'*64))
            r = dict(self.r, import_manifest_file=str(manifest))
            with self.assertRaisesRegex(ValueError, 'origin registration'):
                C.validate_gate_report(self.report, r)
            C.validate_gate_report(dict(self.report, source_registration_sha256='e'*64), r)

    def test_true_flags_without_gate_execution_artifacts_rejected(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            root = Path(temporary)
            source = root / 'flags-only.json'
            C.save_new(source, self.report)
            args = type('Args', (), dict(output=str(root), report=str(source)))()
            with patch.object(C, 'registration', return_value=self.r):
                with self.assertRaisesRegex(ValueError, 'Missing'):
                    C.accept_gate(args)
            self.assertFalse((root / 'gate-acceptance.json').exists())

    def test_gate_linked_artifact_tamper_rejected(self):
        for filename in ('result.toml', 'cases.toml', 'started.json'):
            with self.subTest(filename=filename), tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
                root = Path(temporary)
                report, _ = self.gate_artifacts(root)
                (root / 'speed01-gate' / filename).write_bytes(b'changed gate artifact')
                with self.assertRaisesRegex(ValueError, 'gate artifact pin differs'):
                    C.check_gate_artifacts(root, report)

    def test_gate_failed_or_wrong_report_terminal_rejected(self):
        for change in (dict(status='failed'), dict(exit_code=1), dict(report_sha256='f'*64)):
            with self.subTest(change=change), tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
                root = Path(temporary)
                report, _ = self.gate_artifacts(root)
                terminal = root / 'speed01-gate/terminal.json'
                terminal.write_text(json.dumps(dict(json.loads(terminal.read_text()), **change)))
                with self.assertRaisesRegex(ValueError, 'terminal proof differs'):
                    C.check_gate_artifacts(root, report)

    def test_gate_retained_case_hash_tamper_rejected(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            root = Path(temporary)
            report, _ = self.gate_artifacts(root)
            (root / 'speed01-gate/cases' / (self.cases[0] + '.jls')).write_bytes(b'changed serialized gate state')
            with self.assertRaisesRegex(ValueError, 'case saved-state hash differs'):
                C.check_gate_artifacts(root, report)

    def test_gate_started_source_pin_mismatch_rejected_when_resealed(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            root = Path(temporary)
            report, report_path = self.gate_artifacts(root)
            started = root / 'speed01-gate/started.json'
            started.write_text(json.dumps(dict(json.loads(started.read_text()), registration_sha256='f'*64)))
            report['started_sha256'] = C.sha(started)
            report_path.write_text(json.dumps(report))
            terminal = root / 'speed01-gate/terminal.json'
            terminal.write_text(json.dumps(dict(json.loads(terminal.read_text()), report_sha256=C.sha(report_path))))
            with self.assertRaisesRegex(ValueError, 'execution source pins differ'):
                C.check_gate_artifacts(root, report)

    def test_accepted_gate_rechecks_retained_case_evidence(self):
        with tempfile.TemporaryDirectory(prefix='speed01-gate-test-') as temporary:
            root = Path(temporary)
            _, source = self.gate_artifacts(root)
            args = type('Args', (), dict(output=str(root), report=str(source)))()
            with patch.object(C, 'registration', return_value=self.r):
                C.accept_gate(args)
            (root / 'speed01-gate/cases' / (self.cases[0] + '.jls')).write_bytes(b'post-acceptance tamper')
            with self.assertRaisesRegex(ValueError, 'case saved-state hash differs'):
                C.check_gate(root, self.r)

    def test_parser_exposes_explicit_modes(self):
        args = C.parser().parse_args(['prepare', '--output', 'run', '--project', 'p', '--package', 'p',
                 '--configs', 'p', '--data', 'p', '--julia', 'p', '--import-run', 'origin', '--acquisition', 'speed01'])
        self.assertEqual((args.import_run, args.acquisition), ('origin', 'speed01'))
        gate = C.parser().parse_args(['accept-gate', '--output', 'run', '--report', 'report.json'])
        self.assertEqual(gate.action, 'accept-gate')


if __name__ == '__main__':
    unittest.main()
