import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('handoff_under_test', HERE / 'launch_handoff.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class HandoffTests(unittest.TestCase):
    def fixture(self, root):
        (root / 'source.py').write_text('# synthetic pinned source\n')
        recipe = dict(root=str(root), registration_prefix=m.REGISTER_PREFIX, launch_prefix=m.LAUNCH_PREFIX,
                      iris_start_automatically=False, source_pins={'source.py': m.sha(root / 'source.py')})
        path = root / 'recipe.json'
        path.write_text(json.dumps(recipe))
        with patch.object(m, 'ROOT', root):
            obj = m.Handoff(path, m.sha(path))
        return obj

    def service_success(self):
        return dict(m.CAPS, LoadState='loaded', ActiveState='inactive', SubState='dead',
                    Result='success', ExecMainStatus='0', MainPID='0', ExecStart='pinned command')

    def test_service_exit_requires_stopped_success_not_just_terminal_or_active(self):
        value = self.service_success()
        self.assertTrue(m.service_success(value))
        for key, bad in [('MainPID', '123'), ('SubState', 'running'), ('ExecMainStatus', '1'),
                         ('Result', 'exit-code'), ('LoadState', 'not-found')]:
            with self.subTest(key=key):
                self.assertFalse(m.service_success(dict(value, **{key: bad})))

    def test_wait_rejects_failed_unit_without_retry_or_sleep(self):
        with tempfile.TemporaryDirectory() as tmp:
            obj = self.fixture(Path(tmp))
            obj.out.mkdir()
            failed = dict(self.service_success(), ActiveState='failed', Result='exit-code', ExecMainStatus='1')
            with patch.object(m, 'service', return_value=failed), patch.object(m.time, 'sleep') as sleep:
                with self.assertRaisesRegex(RuntimeError, 'failed/disappeared'):
                    obj.wait_service(m.PREREQ_UNIT, ['pinned'])
                sleep.assert_not_called()

    def test_operator_stop_prevents_future_phases(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            obj = self.fixture(root)
            obj.out.mkdir()
            (obj.out / 'STOP').touch()
            with self.assertRaises(m.OperatorStop):
                obj.phase_start('must-not-run')
            self.assertFalse((obj.out / '01-must-not-run.json').exists())

    def test_source_change_blocks_phase(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            obj = self.fixture(root)
            obj.out.mkdir()
            (root / 'source.py').write_text('changed\n')
            with self.assertRaisesRegex(RuntimeError, 'pin differs'):
                obj.phase_start('must-not-run')

    def test_service_command_has_exact_caps_controller_and_no_iris(self):
        with tempfile.TemporaryDirectory() as tmp:
            obj = self.fixture(Path(tmp))
            with patch.object(m, 'service', return_value={'LoadState': 'not-found'}), patch.object(m, 'command') as cmd:
                obj.start_service(m.PREFLIGHT_UNIT, 'preflight', 'a' * 64)
            argv = cmd.call_args.args[0]
            for exact in ('--property=MemoryHigh=2800M', '--property=MemoryMax=3500M', '--property=MemorySwapMax=0',
                          '--property=CPUQuota=100%', '--property=Nice=10', '--property=Restart=no',
                          '--property=RemainAfterExit=yes'):
                self.assertIn(exact, argv)
            self.assertIn(str(obj.root / 'linux_controller.py'), argv)
            self.assertIn('preflight', argv)
            self.assertNotIn('iris', argv)

    def test_existing_service_is_not_restarted(self):
        with tempfile.TemporaryDirectory() as tmp:
            obj = self.fixture(Path(tmp))
            with patch.object(m, 'service', return_value={'LoadState': 'loaded'}), patch.object(m, 'command') as cmd:
                with self.assertRaisesRegex(RuntimeError, 'no automatic retry'):
                    obj.start_service(m.CAMPAIGN_UNIT, 'campaign', 'a' * 64)
                cmd.assert_not_called()

    def test_caps_mismatch_rejected(self):
        with self.assertRaisesRegex(RuntimeError, 'caps differ'):
            m.caps_ok(dict(m.CAPS, MemorySwapMax='1'))

    def test_publication_prefix_not_allowlisted_is_rejected_before_git(self):
        with patch.object(m, 'git') as git:
            with self.assertRaisesRegex(RuntimeError, 'exact allowlist'):
                m.stage_and_publish(Path('/unused'), Path('/unused'), 'unrelated', {}, ('a', 'b'), Path('/unused'))
            git.assert_not_called()

    def test_git_publication_hashes_every_blob_and_never_pushes_unrelated_staging(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            repo, source = root / 'repo', root / 'source'
            repo.mkdir()
            source.mkdir()
            data = b'synthetic metadata only\n'
            (source / 'receipt.json').write_bytes(data)
            inventory = {'receipt.json': hashlib.sha256(data).hexdigest()}
            path = m.REGISTER_PREFIX + '/receipt.json'
            calls = []
            def git(repo, *args):
                calls.append(args)
                if args[:1] == ('status',): return b''
                if args[:2] == ('branch', '--show-current'): return b'main\n'
                if args[:2] == ('remote', 'get-url'): return (m.REMOTE + '\n').encode()
                if args[:1] == ('ls-tree',): return b''
                if args[:2] == ('diff', '--cached'): return (path + '\0').encode()
                if args[:1] == ('show',): return data
                if args[:1] == ('rev-parse',): return ('a' * 40 + '\n').encode()
                if args[:1] == ('diff-tree',): return (path + '\0').encode()
                if args[:1] == ('ls-remote',): return ('a' * 40 + '\trefs/heads/main\n').encode()
                return b''
            with patch.object(m, 'git', side_effect=git):
                proof = m.stage_and_publish(repo, source, m.REGISTER_PREFIX, inventory, ('subject', 'body'), root / 'proof.json')
            self.assertTrue(proof['remote_verified'])
            self.assertEqual(proof['raw_git_blob_sha256_verified'], {path: inventory['receipt.json']})
            self.assertIn(('show', ':' + path), calls)
            self.assertIn(('show', 'a' * 40 + ':' + path), calls)
            self.assertIn(('push', 'origin', 'HEAD:main'), calls)
            self.assertIn(('merge-base', '--is-ancestor', 'HEAD', 'origin/main'), calls)

    def test_dirty_checkout_and_transport_failure_are_not_retried(self):
        with patch.object(m, 'git', return_value=b' M unrelated') as git:
            with self.assertRaisesRegex(RuntimeError, 'not clean'):
                m.stage_and_publish(Path('/unused'), Path('/unused'), m.REGISTER_PREFIX, {}, ('a', 'b'), Path('/unused'))
            self.assertEqual(git.call_count, 1)
        with patch.object(m, 'git', side_effect=subprocess.CalledProcessError(128, ['git'], output=b'transport failed')) as git:
            with self.assertRaises(subprocess.CalledProcessError):
                m.stage_and_publish(Path('/unused'), Path('/unused'), m.REGISTER_PREFIX, {}, ('a', 'b'), Path('/unused'))
            self.assertEqual(git.call_count, 1)

    def test_pipeline_orders_gates_before_preflight_and_production(self):
        text = (HERE / 'launch_handoff.py').read_text()
        phases = ['wait-prerequisites', 'register-and-package', 'publish-registration', 'preflight', 'launch-production', 'publish-launch-ack']
        offsets = [text.index("self.phase_start('" + p + "')") for p in phases]
        self.assertEqual(offsets, sorted(offsets))
        self.assertIn('controller.completed(loaded, proof[', text)
        self.assertIn('fresh_state_hashes=True', text)
        self.assertIn('CAMPAIGN_UNIT, str(live)', text)
        self.assertNotIn("'resume'", text)

    def unloaded_fixture(self, root):
        (root / 'prerequisites').mkdir()
        receipts = {}
        for name in ('daria', 'geometry_iris'):
            path = root / 'prerequisites' / (name + '.toml')
            path.write_text('# metadata-only receipt fixture\n')
            receipts[name] = dict(path=str(path), sha256=m.sha(path))
        terminal = dict(status='passed', N=2048, rate='1/2', hydrophone=1, production_receiver_solves=0,
                        synthetic_tests_only=True, production_preflight_passed=False, recipe_sha256='a' * 64,
                        source_commit='b' * 40, receipts=receipts)
        (root / 'prerequisites/terminal.json').write_text(json.dumps(terminal))
        for label in ('daria-all-pilots', 'geometry-iris-all-pilots'):
            (root / 'prerequisites' / (label + '.process.json')).write_text(json.dumps(dict(returncode=0, rss_limit_stop=False)))
            (root / 'prerequisites' / (label + '.rss.txt')).write_text('Exit status: 0\n')
        live = dict(status='passed', numerical_lock='/tmp/jadejcade-r3-exclusive.lock', service=dict(m.CAPS, MainPID='93865'),
                    processes=[dict(pid=93865, numerical_lock_descriptors=[4], command=[str(root / 'run_prerequisites.py'), 'a' * 64])])
        (root / 'prerequisites-live-verified.json').write_text(json.dumps(live))
        controller = SimpleNamespace(verify_prerequisites=lambda config: None)
        loader = SimpleNamespace(load=lambda *args: (dict(source_commit='b' * 40, source_root=str(root)), dict(files=[{}] * 611), controller))
        return dict(prerequisite_recipe_sha256='a' * 64), loader

    def test_unloaded_original_unit_admits_scientific_exit_proofs_without_claiming_systemd_exit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            recipe, loader = self.unloaded_fixture(root)
            with patch.object(m, 'module', return_value=loader), patch.object(m, 'prerequisite_worker_gone', return_value={'gone': True}):
                proof = m.audit_unloaded_prerequisites(root, recipe, dict(LoadState='not-found', MainPID='0'))
            self.assertEqual(proof['service_exit_status'], 'unavailable_after_transient_unload')
            self.assertFalse(proof['systemd_overall_exit_zero_claimed'])
            self.assertEqual(proof['original_scientific_subprocess_exit_codes'], [0, 0])

    def test_unloaded_exception_rejects_missing_terminal_nonzero_process_and_changed_sources(self):
        for problem in ('missing-terminal', 'nonzero-process', 'changed-source'):
            with self.subTest(problem=problem), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                recipe, loader = self.unloaded_fixture(root)
                if problem == 'missing-terminal':
                    (root / 'prerequisites/terminal.json').unlink()
                if problem == 'nonzero-process':
                    (root / 'prerequisites/daria-all-pilots.process.json').write_text(json.dumps(dict(returncode=1, rss_limit_stop=False)))
                if problem == 'changed-source':
                    def fail(*args):
                        raise RuntimeError('Pinned original source changed')
                    loader.load = fail
                with patch.object(m, 'module', return_value=loader), patch.object(m, 'prerequisite_worker_gone', return_value={'gone': True}):
                    with self.assertRaises((RuntimeError, FileNotFoundError)):
                        m.audit_unloaded_prerequisites(root, recipe, dict(LoadState='not-found', MainPID='0'))

    def test_unloaded_exception_does_not_apply_to_retained_new_phase_units(self):
        with self.assertRaisesRegex(RuntimeError, 'only for the unloaded original'):
            m.audit_unloaded_prerequisites(Path('/unused'), {}, dict(LoadState='loaded', MainPID='0'))


if __name__ == '__main__':
    unittest.main()
