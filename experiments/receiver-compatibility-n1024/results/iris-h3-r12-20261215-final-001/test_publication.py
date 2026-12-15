import importlib.util
import tempfile
import unittest
from pathlib import Path
from publication_common import *
import verify_package as V

FINAL = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-h3-final752-20261215-002/output')


class PublicationTests(unittest.TestCase):
    def test_population_unique(self):
        ids = population()
        self.assertEqual(len(set(ids)), 9024)
        self.assertEqual(ids[6000], 'p05-snr30-red4-h3-f32')
        self.assertEqual(ids[8272], 'p15-snr00-red4-h3-f01')

    def test_complete_denominator(self):
        self.assertEqual(sum(BITS[axis(c)[0]] for c in population()), 38989696)

    def test_invalid_axes(self):
        for case in ['p15-snr31-red4-h3-f01', 'p15-snr30-red4-h2-f01', 'p15-snr30-red4-h3-f00']:
            with self.assertRaises(ValueError):
                axis(case)

    def fixture(self):
        case = 'p15-snr30-red4-h3-f47'
        rb, mb = (FINAL/f'cases/{case}.toml').read_bytes(), (FINAL/f'case_completion/{case}.toml').read_bytes()
        rec = toml(rb)
        return case, rb, mb, rec['run_sha256'], CORE, rec['reference_identity']

    def test_receipt_passes(self):
        rec, m = verify_receipt(*self.fixture())
        self.assertEqual(m['payload_errors'], 0)
        self.assertLessEqual(m['iterations_run'], 32)

    def test_receipt_changed_hash_rejected(self):
        args = list(self.fixture()); args[1] += b'\n'
        with self.assertRaisesRegex(ValueError, 'Checkpoint binding'):
            verify_receipt(*args)

    def test_reference_noise_changed_rejected(self):
        args = list(self.fixture()); args[5]['noise_sha256'] = '0'*64
        with self.assertRaisesRegex(ValueError, 'Canonical noise_sha256'):
            verify_receipt(*args)

    def test_parameter_change_rejected(self):
        args = list(self.fixture())
        args[1] = args[1].replace(b'bp_iterations = 8', b'bp_iterations = 7')
        marker = toml(args[2]); marker['receipt_sha256'] = sha(args[1])
        import io, tomllib
        # Retain TOML syntax while updating only the marker's SHA in bytes.
        args[2] = args[2].replace(toml(args[2])['receipt_sha256'].encode(), marker['receipt_sha256'].encode())
        with self.assertRaisesRegex(ValueError, 'Scientific profile'):
            verify_receipt(*args)

    def test_zero_payload_denominator_rejected(self):
        rec = toml(self.fixture()[1]); rec['payload_bits'] = 0
        with self.assertRaisesRegex(ValueError, 'Payload denominator'):
            metrics(rec)

    def test_native_early_stopping_is_not_forced_50(self):
        rec = toml(self.fixture()[1]); rec['iterations_run'] = 5
        self.assertEqual(metrics(rec)['iterations_run'], 5)
        rec['iterations_run'] = 50
        with self.assertRaisesRegex(ValueError, 'Native decoder work'):
            metrics(rec)

    def test_zero_native_iterations_permitted(self):
        rec = toml(self.fixture()[1]); rec['iterations_run'] = 0
        self.assertEqual(metrics(rec)['iterations_run'], 0)
        rec['iterations_run'] = -1
        with self.assertRaisesRegex(ValueError, 'Native decoder work'):
            metrics(rec)

    def test_iterations_cannot_exceed_work_per_actual_call(self):
        rec = toml(self.fixture()[1]); rec['decoder_calls'] = 1; rec['feedback_updates'] = 0
        rec['iterations_run'] = 9
        with self.assertRaisesRegex(ValueError, 'Native decoder work'):
            metrics(rec)

    def test_archive_roundtrip_deterministic(self):
        with tempfile.TemporaryDirectory() as tmp:
            p, q = Path(tmp)/'a.gz', Path(tmp)/'b.gz'
            write_archive(p, {'cases/a': b'a'}); write_archive(q, {'cases/a': b'a'})
            self.assertEqual(p.read_bytes(), q.read_bytes())
            self.assertEqual(archive_bytes(p.read_bytes()), {'cases/a': b'a'})

    def test_inventory_self_exclusion(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); (root/'data').write_bytes(b'data')
            V.write_inventory(root)
            self.assertNotIn('SHA256.json', V.inventory(root))

    def test_inventory_tamper_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); (root/'data').write_bytes(b'data')
            V.write_inventory(root); (root/'data').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'inventory/hash/size'):
                V.verify(root)


if __name__ == '__main__':
    unittest.main()
