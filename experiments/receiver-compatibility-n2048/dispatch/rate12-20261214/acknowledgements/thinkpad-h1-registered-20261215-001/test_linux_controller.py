"""Non-numerical Linux controller/admission regression tests."""
import copy
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('linux_controller_under_test', HERE / 'linux_controller.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class ControllerTests(unittest.TestCase):
    def config(self):
        c = json.loads((HERE / 'receiver-config.template.json').read_text())
        c['_config_sha256'] = 'a' * 64
        return c

    def test_population(self):
        ids = m.population()
        self.assertEqual(len(ids), 9024)
        self.assertEqual(len(set(ids)), 9024)
        self.assertEqual(ids[0], 'p025-snr00-red1-h1-f01')
        self.assertEqual(ids[-1], 'p15-snr30-red4-h1-f47')

    def test_full_payload_denominator(self):
        self.assertEqual(sum(m.PAYLOAD[c.split('-')[0]] for c in m.population()), 46816512)

    def test_explicit_environment_ignores_tmpdir(self):
        c = self.config()
        with patch.dict(os.environ, {'TMPDIR': '/dev/shm', 'DARIA_IRIS_NUMERICAL_LOCK': '/dev/shm/wrong'}):
            env = m.environment(c, 9)
        self.assertEqual(env['DARIA_IRIS_NUMERICAL_LOCK'], '/tmp/jadejcade-r3-exclusive.lock')
        self.assertEqual(env['DARIA_NUMERICAL_LOCK_FD'], '9')
        self.assertEqual(env['DARIA_CONTROLLER_PID'], str(os.getpid()))

    def test_wrong_actual_lock_rejected(self):
        c = self.config()
        c['environment']['DARIA_IRIS_NUMERICAL_LOCK'] = '/dev/shm/wrong'
        with self.assertRaisesRegex(m.IntegrityError, 'Actual worker environment'):
            m.environment(c, 9)

    def test_threads_forced(self):
        c = self.config()
        for name in m.THREADS:
            changed = copy.deepcopy(c)
            changed['environment'][name] = '2'
            with self.subTest(name=name), self.assertRaises(m.IntegrityError):
                m.environment(changed, 9)

    def test_offline_required(self):
        c = self.config()
        c['environment']['JULIA_PKG_OFFLINE'] = 'false'
        with self.assertRaises(m.IntegrityError):
            m.environment(c, 9)

    def test_config_external_sha_required(self):
        with self.assertRaises(m.IntegrityError):
            m.load_config(HERE / 'receiver-config.template.json', '0' * 64)

    def test_config_scope_and_no_iris_autostart(self):
        c = self.config()
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'c.json'
            c['wrapper_path'] = str(p.parent / 'run_receiver.jl')
            for key, value in [('N', 1024), ('hydrophone', 2), ('receiver', 'iris'), ('start_iris_automatically', True), ('preflight_indices', [1, 706]), ('numerical_lock', '/dev/shm/lock')]:
                changed = copy.deepcopy(c)
                changed[key] = value
                p.write_text(json.dumps(changed))
                with self.subTest(key=key), self.assertRaises(m.IntegrityError):
                    m.load_config(p, m.sha(p))

    def test_file_sha(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'blob'
            p.write_bytes(b'exact bytes')
            self.assertEqual(m.sha(p), hashlib.sha256(b'exact bytes').hexdigest())

    def test_exclusive_json_preserves_first(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'proof.json'
            m.write_json(p, {'first': True}, True)
            before = p.read_bytes()
            with self.assertRaises(FileExistsError):
                m.write_json(p, {'second': True}, True)
            self.assertEqual(p.read_bytes(), before)

    def test_route_flock_contention_and_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            route = Path(tmp) / 'route.lock'
            with m.exclusive(route):
                with self.assertRaises(m.BusyLock):
                    with m.exclusive(route):
                        self.fail('Independent descriptor acquired occupied lock')
            with m.exclusive(route):
                pass

    def test_lock_evidence_matches_real_descriptor(self):
        with tempfile.TemporaryDirectory() as tmp:
            route = Path(tmp) / 'route.lock'
            with patch.object(m, 'LOCK', route), m.exclusive(route) as fd:
                proof = m.lock_evidence(fd)
                self.assertEqual(proof['inode'], os.stat(route).st_ino)
                self.assertEqual(proof['controller_pid'], os.getpid())

    def test_wrong_descriptor_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            route = Path(tmp) / 'route.lock'
            other = Path(tmp) / 'other.lock'
            with patch.object(m, 'LOCK', route), m.exclusive(route), m.exclusive(other) as fd:
                with self.assertRaises(m.IntegrityError):
                    m.lock_evidence(fd)

    def test_flock_fd_survives_gnu_time_exec(self):
        with tempfile.TemporaryDirectory() as tmp:
            route = Path(tmp) / 'route.lock'
            rss = Path(tmp) / 'rss.txt'
            code = 'import os,sys;fd=int(sys.argv[1]);s=os.fstat(fd);p=os.stat(sys.argv[2]);assert(s.st_dev,s.st_ino)==(p.st_dev,p.st_ino);print("INHERITED_FD_OK")'
            with m.exclusive(route) as fd:
                result = subprocess.run(['/usr/bin/time', '-v', '-o', str(rss), sys.executable, '-c', code, str(fd), str(route)],
                                        pass_fds=(fd,), capture_output=True, text=True, check=True)
                self.assertIn('INHERITED_FD_OK', result.stdout)
                self.assertIn('Maximum resident set size', rss.read_text())
                with self.assertRaises(m.BusyLock):
                    with m.exclusive(route):
                        pass

    def test_unchanged_worker_math_is_not_copied(self):
        wrapper = (HERE / 'run_receiver.jl').read_text()
        self.assertNotIn('function run_case(', wrapper)
        self.assertNotIn('score=F.score_word', wrapper)
        self.assertIn('Base.include_string(Main, ADAPTED_WORKER, WORKER_PATH)', wrapper)
        self.assertIn('count(WINDOWS_DISK, WORKER_TEXT) == 1', wrapper)
        self.assertIn('count(INPUT_INCLUDE, WORKER_TEXT) == 1', wrapper)

    def test_wrapper_requires_controller_owned_fd(self):
        wrapper = (HERE / 'run_receiver.jl').read_text()
        for token in ('DARIA_IRIS_NUMERICAL_LOCK', 'DARIA_NUMERICAL_LOCK_FD', 'DARIA_CONTROLLER_PID', '/proc/locks', '/proc/self/fd/', 'ccall(:flock'):
            self.assertIn(token, wrapper)

    def test_wrapper_only_adds_h1_external_registration(self):
        wrapper = (HERE / 'run_receiver.jl').read_text()
        self.assertIn('N2048InputBundle.PINS[1]', wrapper)
        self.assertIn('input_completion_sha256', wrapper)
        self.assertIn('input_provenance_sha256', wrapper)
        self.assertIn('input_reference_sha256', wrapper)
        self.assertIn('Base.Filesystem.diskstat(OUTPUT).available', wrapper)

    def test_exact_three_replacements_are_reversible(self):
        wrapper = (HERE / 'run_receiver.jl').read_text()
        worker = (HERE / 'frozen-source/experiments/receiver-compatibility-n2048/receiver_worker.jl').read_text()
        windows = re.search(r'const WINDOWS_DISK = """(.*?)"""', wrapper, re.S).group(1)
        linux = re.search(r'const LINUX_DISK = """(.*?)"""', wrapper, re.S).group(1)
        include = 'include("input_bundle.jl")'
        h1 = include + '\nN2048InputBundle.PINS[1] = (ADMISSION["input_completion_sha256"], ADMISSION["input_provenance_sha256"], ADMISSION["input_reference_sha256"])'
        fixture = '    fixture=acquired.value'
        prospective = fixture + '\n    fixture.identity["prospective_new_inputs"] = true\n    fixture.identity["historical_reference_equivalence_claimed"] = false'
        for old in (windows, include, fixture):
            self.assertEqual(worker.count(old), 1)
        adapted = worker.replace(windows, linux).replace(include, h1).replace(fixture, prospective)
        inverse = adapted.replace(prospective, fixture).replace(h1, include).replace(linux, windows)
        self.assertEqual(inverse, worker)
        self.assertLess(adapted.index(prospective), adapted.index('input_identity=copy(fixture.identity)'))
        self.assertLess(adapted.index(prospective), adapted.index('"input_identity"=>fixture.identity'))
        # All mathematical/scoring code is still the published text after
        # removing the metadata-only annotation and platform admission.
        self.assertEqual(adapted[adapted.index('function prepare_iris'):].replace(prospective, fixture),
                         worker[worker.index('function prepare_iris'):])

    def test_actual_julia_admission_prefix_on_real_route(self):
        c = self.config()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            registration = root / 'admission.toml'
            registration.write_text('N = 2048\nrate = "1/2"\nhydrophone = 1\nnumerical_lock = "/tmp/jadejcade-r3-exclusive.lock"\nnewly_registered_inputs = true\nhistorical_reference_equivalence_claimed = false\nfiles = []\n')
            code = 'text=read(ENV["ADMISSION_WRAPPER"],String); prefix=split(text,"\\nverify_linux_admission()\\n";limit=2)[1]; Base.include_string(Main,prefix,ENV["ADMISSION_WRAPPER"]); verify_linux_admission(); println("EXACT_JULIA_ADMISSION_OK")'
            try:
                with m.exclusive(m.LOCK) as fd:
                    env = m.environment(c, fd)
                    env['ADMISSION_WRAPPER'] = str(HERE / 'run_receiver.jl')
                    result = subprocess.run(['/usr/bin/time', '-v', '-o', str(root / 'rss.txt'), c['julia_bin'],
                                             '--startup-file=no', '--threads=1', '--gcthreads=1', '-e', code,
                                             str(registration), m.sha(registration), 'daria', str(root / 'unused-output'), '1,2', 'preflight'],
                                            env=env, pass_fds=(fd,), capture_output=True, text=True, timeout=60)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn('EXACT_JULIA_ADMISSION_OK', result.stdout)
            except m.BusyLock:
                self.skipTest('Global numerical route already owned; no interference')

    def test_actual_scoped_nested_include_and_finally_restoration(self):
        wrapper = (HERE / 'run_receiver.jl').read_text()
        tail = wrapper.split('# Scope relative includes to the original worker', 1)[1]
        for fail in (False, True):
            with self.subTest(failure=fail), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                (root / 'nested').mkdir()
                (root / 'nested/leaf.jl').write_text('const NESTED_VALUE = 42\n')
                (root / 'sibling.jl').write_text('include("nested/leaf.jl")\n')
                worker = root / 'worker.jl'
                worker.write_text('include("sibling.jl")\n' + ('error("EXPECTED_TOY_STOP")\n' if fail else ''))
                code = ('const WORKER_PATH=ARGS[1]; const ADAPTED_WORKER=read(WORKER_PATH,String); '
                        'task_local_storage(:SOURCE_PATH,"/previous/context.jl"); '
                        'try Base.include_string(Main,read(ARGS[2],String),ARGS[2]); '
                        'catch e; occursin("EXPECTED_TOY_STOP",sprint(showerror,e)) || rethrow(); end; '
                        '@assert NESTED_VALUE==42; @assert task_local_storage(:SOURCE_PATH)=="/previous/context.jl"; '
                        'println("SCOPED_NESTED_INCLUDE_OK")')
                scope = root / 'scope.jl'
                scope.write_text('# Scope relative includes to the original worker' + tail)
                result = subprocess.run([self.config()['julia_bin'], '--startup-file=no', '--threads=1', '-e', code, str(worker), str(scope)],
                                        capture_output=True, text=True, timeout=60)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('SCOPED_NESTED_INCLUDE_OK', result.stdout)

    def test_prerequisite_malformed_rejected(self):
        c = self.config()
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'proof.toml'
            p.write_text('status = "passed"\nN = 1024\nrate = "1/2"\n')
            c['prerequisite_receipts'] = {name: dict(path=str(p), sha256=m.sha(p)) for name in ('daria', 'geometry_iris')}
            with self.assertRaises(m.IntegrityError):
                m.verify_prerequisites(c)

    def test_iris_is_never_launched_by_campaign(self):
        source = (HERE / 'linux_controller.py').read_text()
        self.assertIn("'iris_queued_not_launched'", source.replace('iris_queued_not_launched=True', "'iris_queued_not_launched'"))
        self.assertNotIn("for name in ('daria', 'iris')", source)
        self.assertIn("'daria', output", source)

    def test_empty_output_authenticates_without_mutation(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / 'inputs').mkdir()
            (p / 'inputs/reference.toml').write_text('[cases]\n')
            c = dict(output_root=str(p / 'output'), input_root=str(p / 'inputs'))
            self.assertEqual(m.completed(c, 'a' * 64), {})
            self.assertFalse((p / 'output').exists())

    def test_unmarked_state_blocks_reuse(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / 'inputs').mkdir()
            (p / 'inputs/reference.toml').write_text('[cases]\n')
            (p / 'output/daria/states').mkdir(parents=True)
            (p / 'output/daria/states/orphan.jls.xz').write_bytes(b'not a decoded state')
            with self.assertRaisesRegex(m.IntegrityError, 'Unmarked state'):
                m.completed(dict(output_root=str(p / 'output'), input_root=str(p / 'inputs')), 'a' * 64)

    def test_unfinished_attempt_blocks_reuse(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / 'inputs').mkdir()
            (p / 'inputs/reference.toml').write_text('[cases]\n')
            (p / 'output/daria/attempts').mkdir(parents=True)
            (p / 'output/daria/attempts/orphan.toml').write_text('started = true\n')
            with self.assertRaisesRegex(m.IntegrityError, 'Incomplete attempted'):
                m.completed(dict(output_root=str(p / 'output'), input_root=str(p / 'inputs')), 'a' * 64)


if __name__ == '__main__':
    unittest.main()
