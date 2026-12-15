import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('finalizer_under_test', HERE / 'finalize_receiver_config.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class FinalizerTests(unittest.TestCase):
    def fixture(self, root):
        def write(name, value):
            (root / name).write_text(json.dumps(value))
        pins = dict(reference_sha256='1' * 64)
        write('input-launch.json', dict(config_sha256='2' * 64))
        cross = dict(status='passed', cases=9024, reference_hydrophone=2, payload_and_transmitted_hashes_exact=True,
                     replayed_noise_received_comparison_required=False, h1_reference_sha256=pins['reference_sha256'],
                     h2_reference_sha256='0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea')
        write('transmitter-crosscheck.json', cross)
        terminal = dict(status='complete', cases=9024, N=2048, rate='1/2', hydrophone=1, receiver_solves=0,
                        newly_registered=True, historical_reference_equivalence_claimed=False, pins=pins,
                        input_launch_sha256=m.sha(root / 'input-launch.json'), transmitter_crosscheck_sha256=m.sha(root / 'transmitter-crosscheck.json'))
        write('input-terminal.json', terminal)
        return pins, terminal, cross

    def test_complete_guard_proofs_are_bound(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pins, _, _ = self.fixture(root)
            proof = m.verify_input_guard(root, pins)
            self.assertEqual(set(proof), {'input_terminal', 'transmitter_crosscheck'})
            for item in proof.values():
                self.assertEqual(m.sha(item['path']), item['sha256'])

    def test_incomplete_or_foreign_guard_rejected(self):
        for key, value in [('status', 'running'), ('cases', 9000), ('N', 1024), ('hydrophone', 2), ('receiver_solves', 1), ('historical_reference_equivalence_claimed', True)]:
            with self.subTest(key=key), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                pins, terminal, _ = self.fixture(root)
                terminal[key] = value
                (root / 'input-terminal.json').write_text(json.dumps(terminal))
                with self.assertRaises(RuntimeError):
                    m.verify_input_guard(root, pins)

    def test_failed_or_changed_crosscheck_rejected(self):
        for key, value in [('status', 'failed'), ('cases', 9023), ('payload_and_transmitted_hashes_exact', False), ('h2_reference_sha256', '0' * 64)]:
            with self.subTest(key=key), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                pins, terminal, cross = self.fixture(root)
                cross[key] = value
                (root / 'transmitter-crosscheck.json').write_text(json.dumps(cross))
                terminal['transmitter_crosscheck_sha256'] = m.sha(root / 'transmitter-crosscheck.json')
                (root / 'input-terminal.json').write_text(json.dumps(terminal))
                with self.assertRaises(RuntimeError):
                    m.verify_input_guard(root, pins)

    def test_failure_artifact_never_ignored(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pins, _, _ = self.fixture(root)
            (root / 'input-failure.json').write_text('{"status":"failed"}')
            with self.assertRaises(RuntimeError):
                m.verify_input_guard(root, pins)


if __name__ == '__main__':
    unittest.main()
