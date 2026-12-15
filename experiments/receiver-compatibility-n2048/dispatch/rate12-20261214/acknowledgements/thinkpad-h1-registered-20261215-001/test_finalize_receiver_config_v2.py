import importlib.util
import json
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('finalizer_v2_under_test', HERE / 'finalize_receiver_config_v2.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class FinalizerV2Tests(unittest.TestCase):
    def fixture(self, root):
        (root / 'prerequisites').mkdir()
        (root / 'inputs').mkdir()
        (root / 'prerequisites/terminal.json').write_text(json.dumps(dict(status='passed', production_receiver_solves=0, receipts={})))
        (root / 'inputs/pins.json').write_text(json.dumps(dict(reference_sha256='a' * 64)))
        paths = ['controller', 'controller_test', 'wrapper', 'julia']
        config = dict(source_root=str(root / 'source'), source_closure_path=str(root / 'closure.json'))
        (root / 'closure.json').write_text('{}')
        worker = root / 'source/experiments/receiver-compatibility-n2048/receiver_worker.jl'
        worker.parent.mkdir(parents=True)
        worker.write_text('# synthetic unit-test source placeholder, never executed\n')
        for key in paths:
            path = root / key
            path.write_text('# unit test source only\n')
            config['julia_bin' if key == 'julia' else key + '_path'] = str(path)
        (root / 'receiver-config.template.json').write_text(json.dumps(config))

    def test_reviewed_proof_is_required_before_other_admission(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.fixture(root)
            def rejected(*args):
                raise RuntimeError('reviewed proof absent')
            with patch.object(m, 'module', return_value=SimpleNamespace(verify_reviewed=rejected)):
                with self.assertRaisesRegex(RuntimeError, 'reviewed proof absent'):
                    m.build(root)
            self.assertFalse((root / 'receiver-config.json').exists())

    def test_reviewed_proof_hashes_enter_config_without_changing_controller(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.fixture(root)
            calls = []
            proof = dict(input_acceptance_reviewed=dict(path='proof.json', sha256='b' * 64))
            reviewer = SimpleNamespace(verify_reviewed=lambda r, p: proof)
            controller = SimpleNamespace(verify_prerequisites=lambda c: calls.append('synthetic'), check_inputs=lambda c: calls.append('physical'))
            before = (root / 'controller').read_bytes()
            with patch.object(m, 'module', side_effect=[reviewer, controller]):
                config = m.build(root)
            self.assertEqual(config['input_guard_proofs'], proof)
            self.assertEqual(calls, ['synthetic', 'physical'])
            self.assertEqual((root / 'controller').read_bytes(), before)
            self.assertFalse((root / 'receiver-config.json').exists())

    def test_old_files_are_not_edited_or_failures_deleted(self):
        code = (HERE / 'finalize_receiver_config_v2.py').read_text()
        self.assertNotIn('.unlink(', code)
        self.assertNotIn('finalize_receiver_config.py', code)
        self.assertNotIn('source-publication.json', code)


if __name__ == '__main__':
    unittest.main()
