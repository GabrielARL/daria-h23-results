import csv
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('checkout_snapshot', Path(__file__).with_name('snapshot.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SnapshotTests(unittest.TestCase):
    def fixture(self, root, name='experiments/example/frames.csv'):
        data = b'frame,errors\r\n1,0\r\n'
        digest = hashlib.sha256(data).hexdigest()
        (root / 'added').mkdir()
        target = root / 'added' / module.stored_path(name)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        row = dict(path=name, sha256=digest, bytes=len(data), storage='added', reason='')
        self.write_rows(root, [row])
        (root / 'SOURCE.json').write_text(json.dumps({'included_files': 1, 'excluded_files': 0}))
        return data, row

    def write_rows(self, root, rows):
        with (root / 'FILES.csv').open('w', newline='') as stream:
            writer = csv.DictWriter(stream, fieldnames=['path', 'sha256', 'bytes', 'storage', 'reason'])
            writer.writeheader()
            writer.writerows(rows)

    def test_exact_bytes_and_new_destination(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            raw, _ = self.fixture(root)
            snapshot = module.Snapshot(root)
            self.assertEqual(snapshot.verify()['included_files'], 1)
            self.assertEqual(snapshot.extract(root / 'out'), 1)
            self.assertEqual((root / 'out/experiments/example/frames.csv').read_bytes(), raw)
            with self.assertRaises(FileExistsError):
                snapshot.extract(root / 'out')

    def test_reuses_existing_archive_by_digest(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            raw, row = self.fixture(root)
            row['storage'] = 'run_archive'
            self.write_rows(root, [row])
            snapshot = module.Snapshot(root)
            class FakeArchive:
                def read_digest(self, value):
                    self.requested = value
                    return raw
            snapshot.base = FakeArchive()
            self.assertEqual(snapshot.read(row), raw)
            self.assertEqual(snapshot.base.requested, row['sha256'])

    def test_rejects_corruption(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            _, row = self.fixture(root)
            (root / 'added' / row['path']).write_bytes(b'changed')
            with self.assertRaises(ValueError):
                module.Snapshot(root).verify()

    def test_rejects_unsafe_paths(self):
        for name in ('../outside', '/outside', 'C:/outside', 'a\\b', '', '.'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                module.safe_relative(name)

    def test_rejects_symlink_source(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            _, row = self.fixture(root)
            (root / 'outside').write_bytes(b'outside')
            target = root / 'added' / row['path']
            target.unlink()
            target.symlink_to(root / 'outside')
            with self.assertRaises(ValueError):
                module.Snapshot(root).read(row)

    def test_excluded_files_are_not_restored(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            _, row = self.fixture(root)
            excluded = dict(row, path='inputs/red_1.mat', storage='excluded', reason='raw recording')
            self.write_rows(root, [row, excluded])
            (root / 'SOURCE.json').write_text(json.dumps({'included_files': 1, 'excluded_files': 1}))
            snapshot = module.Snapshot(root)
            self.assertEqual(snapshot.verify()['excluded_files'], 1)
            snapshot.extract(root / 'out')
            self.assertFalse((root / 'out/inputs/red_1.mat').exists())

    def test_rejects_duplicate_manifest_path(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            _, row = self.fixture(root)
            self.write_rows(root, [row, row])
            with self.assertRaises(ValueError):
                module.Snapshot(root)

    def test_rejects_wrong_inventory_count(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            self.fixture(root)
            (root / 'SOURCE.json').write_text(json.dumps({'included_files': 2, 'excluded_files': 0}))
            with self.assertRaises(ValueError):
                module.Snapshot(root).verify()

    def test_rejects_inventory_hash_mismatch(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            self.fixture(root)
            (root / 'SOURCE.json').write_text(json.dumps({'inventory_sha256': '0' * 64}))
            with self.assertRaises(ValueError):
                module.Snapshot(root)

    def test_git_control_files_are_inert_until_extracted(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            raw, row = self.fixture(root, '.gitattributes')
            self.assertTrue((root / 'added/.gitattributes.original').is_file())
            self.assertFalse((root / 'added/.gitattributes').exists())
            snapshot = module.Snapshot(root)
            self.assertEqual(snapshot.read(row), raw)
            snapshot.verify()
            snapshot.extract(root / 'out')
            self.assertEqual((root / 'out/.gitattributes').read_bytes(), raw)


if __name__ == '__main__':
    unittest.main()
