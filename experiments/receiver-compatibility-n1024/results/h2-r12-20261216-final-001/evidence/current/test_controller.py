import ast
import importlib.util
import json
from pathlib import Path
import tempfile
import tomllib
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('h2_controller', HERE / 'controller.py')
C = importlib.util.module_from_spec(spec)
spec.loader.exec_module(C)


class ControllerTests(unittest.TestCase):
    def test_exact_unrun_intervals_and_preflight_selection(self):
        self.assertEqual(C.interval('daria'), list(range(8988, 9025)))
        self.assertEqual(C.interval('iris'), list(range(8273, 9025)))
        self.assertEqual(C.interval('daria')[:2], [8988, 8989])
        self.assertEqual(C.interval('iris')[:2], [8273, 8274])
        self.assertEqual(sum(len(C.interval(x)) for x in C.SPECS), 789)

    def test_case_coordinates_do_not_drop_last_37(self):
        self.assertEqual(C.case_id(8273), 'p15-snr00-red4-h2-f01')
        self.assertEqual(C.case_id(8987), 'p15-snr30-red4-h2-f10')
        self.assertEqual(C.case_id(8988), 'p15-snr30-red4-h2-f11')
        self.assertEqual(C.case_id(9024), 'p15-snr30-red4-h2-f47')
        self.assertEqual(len({C.case_id(i) for i in C.interval('iris')}), 752)
        for bad in (8272, 9025, True, 8273.0):
            with self.assertRaises(ValueError):
                C.case_id(bad)

    def test_run_registration_is_deterministic_parseable_and_binds_paths(self):
        fields = dict(N=1024, rate='1/2', receiver='daria', state_readback=True, name='a"b')
        files = {'/b with spaces/file': 'b' * 64, '/a': 'a' * 64}
        first = C.run_bytes(fields, files)
        self.assertEqual(first, C.run_bytes(dict(reversed(list(fields.items()))), dict(reversed(list(files.items())))))
        r = tomllib.loads(first.decode())
        self.assertEqual(r['receiver'], 'daria')
        self.assertEqual(r['files'][0]['path'], '/a')
        self.assertEqual(r['files'][1]['path'], '/b with spaces/file')

    def test_immutable_receipts_cannot_be_overwritten(self):
        with tempfile.TemporaryDirectory() as folder:
            p = Path(folder) / 'registration.json'
            C.save(p, {'first': True})
            with self.assertRaises(ValueError):
                C.save(p, {'first': False})
            self.assertEqual(json.loads(p.read_text()), {'first': True})
            C.save(p, {'status': 'running'}, replace=True)
            self.assertEqual(json.loads(p.read_text()), {'status': 'running'})

    def test_only_live_status_and_summary_are_replaceable(self):
        tree = ast.parse((HERE / 'controller.py').read_text())
        calls = [n for n in ast.walk(tree) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and
                 n.func.id == 'save' and any(k.arg == 'replace' and isinstance(k.value, ast.Constant) and k.value.value is True for k in n.keywords)]
        for call in calls:
            target = ast.unparse(call.args[0])
            self.assertTrue('status.json' in target or 'summary.json' in target, target)

    def test_source_and_full_state_boundaries_are_explicit(self):
        text = (HERE / 'controller.py').read_text()
        for token in ('sha(state) == marker[', 'state_persisted_before_payload_scoring',
                      "r['lossless_readback']", "r['native_optimized_exact'] is True", "r['iterations_run'] == 50",
                      "pass_fds=(lock_fd,)", "DARIA_CONTROLLER_PID=str(os.getpid())"):
            self.assertIn(token, text)
        self.assertNotIn('git push', text)
        self.assertNotIn('git pull', text)

    def test_completed_prefix_and_input_origin_are_pinned(self):
        text = (HERE / 'controller.py').read_text()
        self.assertIn('prefix_guard(c)', text)
        self.assertIn("row['completed_cases'] == row['case_end'] - row['case_start'] + 1", text)
        self.assertIn("r.get(k) == expected[k] for k in origin_keys", text)
        for key in ('input_origin', 'newly_registered_case', 'recovered_preexisting_identity'):
            self.assertIn(key, text)

    def test_runtime_bootstrap_is_explicit_before_registration(self):
        text = (HERE / 'controller.py').read_text()
        self.assertIn("c['environment'].get('DARIA_PACKAGE_ROOT')", text)
        self.assertIn("c['environment'].get('DARIA_DATA_ROOT')", text)
        self.assertIn("env['DARIA_JULIA_PROJECT'] = spec['project']", text)

    def test_no_automatic_h1_resume_or_failed_run_retry(self):
        text = (HERE / 'controller.py').read_text()
        self.assertIn("c['resume_h1_automatically'] is False", text)
        self.assertIn("c['automatic_retry'] is False", text)
        self.assertIn("not (control / 'failure.json').exists()", text)
        self.assertIn('Preserved attempt cannot be retried automatically', text)
        self.assertIn("indices[:2]", text)
        self.assertIn("missing = [i for i in indices if i not in rows]", text)
        self.assertNotIn('systemctl start', text)


if __name__ == '__main__':
    unittest.main()
