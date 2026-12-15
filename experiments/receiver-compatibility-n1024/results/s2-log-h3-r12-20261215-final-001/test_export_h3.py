import copy
import hashlib
import importlib.util
import io
import tarfile
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('export_h3', HERE/'export_h3.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class ExportTests(unittest.TestCase):
    def test_population_size_and_order(self):
        ids = m.population()
        self.assertEqual(len(set(ids)), 9024)
        self.assertEqual(ids[6000], 'p05-snr30-red4-h3-f32')
        self.assertEqual(ids[8272], 'p15-snr00-red4-h3-f01')
        self.assertEqual(ids[-1], 'p15-snr30-red4-h3-f47')

    def test_population_payload_denominator(self):
        self.assertEqual(sum(m.BITS[m.axis(c)[0]] for c in m.population()), 38989696)

    def test_invalid_id_rejected(self):
        with self.assertRaises(ValueError):
            m.axis('p15-snr30-red4-h2-f47')

    def test_all_cells_complete(self):
        from collections import Counter
        cells = Counter(m.axis(c)[:3] for c in m.population())
        self.assertEqual(len(cells), 192)
        self.assertEqual(set(cells.values()), {47})

    def test_tar_deterministic_and_contents(self):
        with tempfile.TemporaryDirectory() as tmp:
            p, q = Path(tmp)/'a.tgz', Path(tmp)/'b.tgz'
            m.deterministic_tar(p, {'cases/b.toml': b'b', 'cases/a.toml': b'a'})
            m.deterministic_tar(q, {'cases/a.toml': b'a', 'cases/b.toml': b'b'})
            self.assertEqual(p.read_bytes(), q.read_bytes())
            with tarfile.open(p) as a:
                self.assertEqual(a.getnames(), ['cases/a.toml', 'cases/b.toml'])

    def test_tar_unsafe_path_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ValueError):
                m.deterministic_tar(Path(tmp)/'a.tgz', {'../bad': b'bad'})

    def fixture(self):
        # Real completed receipt read-only: mutate only in-memory copies.
        out = m.FINAL/'output'
        case = 'p15-snr30-red4-h3-f47'
        data = (out/f'cases/{case}.toml').read_bytes()
        rec = m.tomllib.loads(data.decode())
        marker = m.load_toml(out/f'case_completion/{case}.toml')
        ref = m.load_toml(m.FINAL/'inputs/reference.toml')['cases'][case]
        return case, rec, marker, data, rec['run_sha256'], ref, m.CORE_COMMIT

    def test_unchanged_case_passes(self):
        row = m.verify_case(*self.fixture())
        self.assertEqual(row['payload_errors'], 0)

    def test_changed_receipt_hash_rejected(self):
        args = list(self.fixture()); args[3] += b'\n'
        with self.assertRaisesRegex(ValueError, 'receipt SHA'):
            m.verify_case(*args)

    def test_changed_canonical_noise_rejected(self):
        args = list(self.fixture()); args[5]['noise_sha256'] = '0'*64
        with self.assertRaisesRegex(ValueError, 'canonical noise_sha256'):
            m.verify_case(*args)

    def test_early_stop_rejected(self):
        args = list(self.fixture()); args[1]['configuration']['early_stop_on_accepted'] = True
        with self.assertRaisesRegex(ValueError, 'schedule'):
            m.verify_case(*args)

    def test_loss_change_rejected(self):
        args = list(self.fixture()); args[1]['configuration']['formula'] = 'E'
        with self.assertRaisesRegex(ValueError, 'loss'):
            m.verify_case(*args)

    def test_wrong_payload_denominator_rejected(self):
        args = list(self.fixture()); args[1]['payload_bits'] = 3553
        with self.assertRaisesRegex(ValueError, 'payload denominator'):
            m.verify_case(*args)

    def test_missing_state_before_scoring_proof_rejected(self):
        args = list(self.fixture()); args[1]['state_persisted_before_payload_scoring'] = False
        with self.assertRaisesRegex(ValueError, 'scoring order'):
            m.verify_case(*args)

    def test_changed_state_marker_binding_rejected(self):
        args = list(self.fixture()); args[2]['state_sha256'] = '0'*64
        with self.assertRaisesRegex(ValueError, 'state binding'):
            m.verify_case(*args)


if __name__ == '__main__':
    unittest.main()
