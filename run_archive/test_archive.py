import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
import csv

spec = importlib.util.spec_from_file_location('run_archive_reader',Path(__file__).with_name('archive.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class ArchiveTests(unittest.TestCase):
    def fixture(self, root, name='campaign/frames.csv'):
        raw=b'a,b\r\n1,2\r\n'
        sha=hashlib.sha256(raw).hexdigest()
        encoded=gzip.compress(raw,mtime=0)
        (root/'data/packs').mkdir(parents=True)
        (root/'data/packs/000.pack').write_bytes(encoded)
        for filename,rows in [('objects.csv.gz',[dict(sha256=sha,bytes=len(raw),pack='data/packs/000.pack',offset=0,compressed_bytes=len(encoded))]),('files.csv.gz',[dict(path=name,sha256=sha,bytes=len(raw))])]:
            with gzip.open(root/'data'/filename,'wt',newline='') as f:
                w=csv.DictWriter(f,fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
        (root/'SUMMARY.json').write_text(json.dumps(dict(archived_paths=1,unique_objects=1)))
        return raw,sha

    def test_verify_and_byte_exact_extract(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); raw,sha=self.fixture(root)
            archive=module.Archive(root)
            self.assertEqual(archive.verify(),1)
            self.assertEqual(archive.extract('campaign/',root/'out'),1)
            self.assertEqual((root/'out/campaign/frames.csv').read_bytes(),raw)

    def test_refuses_overwrite(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); self.fixture(root); archive=module.Archive(root)
            archive.extract('',root/'out')
            with self.assertRaises(FileExistsError): archive.extract('',root/'out')

    def test_partitioned_file_index(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); self.fixture(root)
            (root/'data/files.csv.gz').rename(root/'data/files-0000.csv.gz')
            data=json.loads((root/'SUMMARY.json').read_text())
            data['file_indexes']=['data/files-0000.csv.gz']
            (root/'SUMMARY.json').write_text(json.dumps(data))
            self.assertEqual(module.Archive(root).verify(),1)

    def test_rejects_traversal(self):
        with self.assertRaises(ValueError): module.safe_relative('../outside')
        with self.assertRaises(ValueError): module.safe_relative('/outside')

    def test_rejects_symlink_escape(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); self.fixture(root,name='campaign/new/frames.csv')
            (root/'out').mkdir(); (root/'outside').mkdir()
            (root/'out/campaign').symlink_to(root/'outside',target_is_directory=True)
            with self.assertRaises(ValueError): module.Archive(root).extract('',root/'out')
            self.assertFalse((root/'outside/new').exists())

    def test_rejects_corruption(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t); raw,sha=self.fixture(root)
            path=root/'data/packs/000.pack'; path.write_bytes(gzip.compress(b'changed',mtime=0))
            with self.assertRaises((ValueError,EOFError,OSError)): module.Archive(root).read_digest(sha)

if __name__ == '__main__': unittest.main()
