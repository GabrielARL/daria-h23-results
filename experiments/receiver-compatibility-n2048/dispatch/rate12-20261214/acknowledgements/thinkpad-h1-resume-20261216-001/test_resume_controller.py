#!/usr/bin/python3.11
"""No numerical execution: scope, immutable source and operator-stop regressions."""
import contextlib
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('resume_controller_tested', ROOT / 'resume_controller.py')
R = importlib.util.module_from_spec(spec)
spec.loader.exec_module(R)


class ResumeTests(unittest.TestCase):
    def meta(self, **overrides):
        value = dict(schema_version=1, N=2048, rate='1/2', hydrophone=1, receiver='daria', control_root=str(R.ROOT/'control'), output_root=str(R.OLD/'output'),
                     only_effective_configuration_override='control_root', automatic_retry=False, start_iris_automatically=False,
                     numerical_lock='/tmp/jadejcade-r3-exclusive.lock', minimum_free_disk_bytes=10*1024**3, threads=1, maximum_chunk_cases=47,
                     original_run_sha256=R.RUN_SHA, preserved_cases=804, next_case=805)
        value.update(overrides)
        return value

    def test_effective_changes_only_control_root(self):
        original = dict(control_root='/old/control', output_root='/old/output', wrapper_path='/old/wrapper', _config_path='/old/config', _config_sha256='pin')
        C = SimpleNamespace(load_config=lambda *args: original.copy())
        value = R.effective(C, self.meta())
        self.assertEqual({k for k in value if value[k] != original[k]}, {'control_root'})
        self.assertEqual(original['control_root'], '/old/control')

    def test_scope_cannot_move_start_or_prefix(self):
        C = SimpleNamespace(load_config=lambda *args: dict(control_root='x'))
        for count, start in ((803, 804), (804, 804), (805, 806)):
            with self.assertRaises(RuntimeError):
                R.effective(C, self.meta(preserved_cases=count, next_case=start))

    def test_external_metadata_cannot_change_policy_or_geometry(self):
        C = SimpleNamespace(load_config=lambda *args: dict(control_root='x'))
        for key, value in [('N', 1024), ('hydrophone', 2), ('receiver', 'iris'), ('automatic_retry', True), ('threads', 2), ('maximum_chunk_cases', 48), ('output_root', '/different')]:
            with self.assertRaises(RuntimeError):
                R.effective(C, self.meta(**{key:value}))

    def test_archive_preserves_exact_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            old, new = Path(directory)/'old', Path(directory)/'new'
            (new/'evidence').mkdir(parents=True)
            pins = {}
            for relative in ('control/STOP', 'output/STOP'):
                path = old/relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(relative.encode())
                pins[relative] = R.sha(path)
            with patch.object(R, 'OLD', old), patch.object(R, 'ROOT', new), patch.object(R, 'STOP_PINS', pins):
                R.archive_stops()
                for relative, digest in pins.items():
                    self.assertFalse((old/relative).exists())
                    self.assertEqual(R.sha(new/'evidence'/('archived-'+relative.replace('/', '-'))), digest)

    def test_archive_refuses_existing_target_without_touching_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            old, new = Path(directory)/'old', Path(directory)/'new'
            (old/'control').mkdir(parents=True)
            (old/'control/STOP').write_bytes(b'original')
            (new/'evidence').mkdir(parents=True)
            (new/'evidence/archived-control-STOP').write_bytes(b'preserved')
            with patch.object(R, 'OLD', old), patch.object(R, 'ROOT', new), patch.object(R, 'STOP_PINS', {'control/STOP':R.sha(old/'control/STOP')}):
                with self.assertRaises(RuntimeError):
                    R.archive_stops()
            self.assertEqual((old/'control/STOP').read_bytes(), b'original')
            self.assertEqual((new/'evidence/archived-control-STOP').read_bytes(), b'preserved')

    def test_classification_requires_exact_historical_error(self):
        source = (ROOT/'resume_controller.py').read_text()
        for item in ('Operator stop requested\\n', "process['rss_limit_stop'] is False", "proof['worker_case_failures'] == proof['incomplete_attempts'] == 0", "failure['automatic_retry'] is False"):
            self.assertIn(item, source)

    def test_classification_hash_guard_rejects_changed_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/'proof'
            path.write_text('changed')
            with self.assertRaises(RuntimeError):
                R.classify({'files':{str(path):'0'*64}})

    def test_native_original_identity_and_resources_unchanged(self):
        C = R.controller()
        original = C.load_config(R.OLD/'receiver-config.json', R.OLD_CONFIG_SHA)
        value = R.effective(C, self.meta())
        for key in ('wrapper_path', 'wrapper_sha256', 'input_pins', 'environment', 'output_root', 'max_worker_rss_bytes', 'chunk_cases', 'minimum_free_disk_bytes', '_config_path', '_config_sha256'):
            self.assertEqual(value[key], original[key])
        self.assertEqual(value['numerical_lock'], '/tmp/jadejcade-r3-exclusive.lock')
        self.assertEqual(value['threads'], 1)
        self.assertFalse(value['start_iris_automatically'])

    def test_start_is_single_use_and_no_failure_retry(self):
        source = (ROOT/'resume_controller.py').read_text()
        self.assertIn("not (control / 'launch.json').exists() and not (control / 'failure.json').exists()", source)
        self.assertIn('fresh_state_hashes=True', source)
        self.assertIn('set(range(1, 805))', source)
        self.assertIn('range(805, C.POPULATION + 1)', source)
        self.assertNotIn('C.preflight(', source)

    def test_start_owns_all_three_locks_before_archive(self):
        source = (ROOT/'resume_controller.py').read_text()
        self.assertIn("with C.exclusive(OLD / 'control/controller.lock'), C.exclusive(control / 'controller.lock'), C.exclusive(C.LOCK) as fd:", source)
        self.assertLess(source.index('publish_gate(C, meta, config_sha)', source.index('def run(')), source.index('archive_stops()', source.index('def run(')))

    def test_storage_hold_does_not_launch_next_chunk(self):
        source = (ROOT/'resume_controller.py').read_text()
        hold = source[source.index('if capacity < 1:'):source.index('indices = [i for i in range(805')]
        self.assertIn('storage_hold', hold)
        self.assertIn('return C.summarize', hold)
        self.assertNotIn('run_worker', hold)

    def test_freeze_is_metadata_only_and_exclusive(self):
        source = (ROOT/'freeze_resume_config.py').read_text()
        self.assertIn("target.open('xb')", source)
        self.assertIn('os.link(source, snapshots / source.name)', source)
        self.assertNotIn('run_worker', source)
        self.assertNotIn('os.rename', source)
        self.assertNotIn('unlink(', source)

    def test_publication_ack_binds_controller_tests_config_registration(self):
        source = (ROOT/'resume_controller.py').read_text()
        for name in ('test_resume_controller.py', 'freeze_resume_config.py', 'config.json', 'registration.json', 'operator-stop-classification.json'):
            self.assertIn(name, source)
        self.assertIn('refs/remotes/origin/main', source)
        self.assertIn("GIT_NO_LAZY_FETCH='1'", source)


if __name__ == '__main__':
    unittest.main()
