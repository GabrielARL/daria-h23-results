import importlib.util
import io
import json
import tarfile
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('verify_package', HERE/'verify_package.py')
v = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)


class PortableVerificationTests(unittest.TestCase):
    def test_inventory_hash_and_size(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'data').write_bytes(b'test')
            self.assertEqual(v.inventory(root), {'data': {'sha256': v.sha(b'test'), 'bytes': 4}})

    def test_inventory_excludes_itself(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'data').write_bytes(b'test')
            v.write_inventory(root)
            self.assertEqual(json.loads((root/'SHA256.json').read_text()), v.inventory(root))
            self.assertNotIn('SHA256.json', v.inventory(root))

    def test_corrupt_file_rejected_before_parsing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'data').write_bytes(b'test')
            v.write_inventory(root)
            (root/'data').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'inventory/hash/size'):
                v.verify(root)

    def test_extra_file_rejected_before_parsing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            v.write_inventory(root)
            (root/'unregistered').write_bytes(b'data')
            with self.assertRaisesRegex(ValueError, 'inventory/hash/size'):
                v.verify(root)

    def make_archive(self, path, members):
        with tarfile.open(path, 'w:gz') as out:
            for name, data in members:
                meta = tarfile.TarInfo(name)
                meta.size = len(data)
                out.addfile(meta, io.BytesIO(data))

    def test_duplicate_archive_member_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'a.tgz'
            self.make_archive(path, [('cases/a', b'a'), ('cases/a', b'b')])
            with self.assertRaisesRegex(ValueError, 'duplicate/non-file'):
                v.read_tar(path)

    def test_traversal_archive_member_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'a.tgz'
            self.make_archive(path, [('../bad', b'a')])
            with self.assertRaisesRegex(ValueError, 'unsafe archive path'):
                v.read_tar(path)

    def test_valid_archive_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'a.tgz'
            self.make_archive(path, [('cases/a', b'a')])
            self.assertEqual(v.read_tar(path), {'cases/a': b'a'})


if __name__ == '__main__':
    unittest.main()
