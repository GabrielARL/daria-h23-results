import gzip
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from archive import Archive


class ArchiveTests(unittest.TestCase):
    def fixture(self,root,encoding='identity'):
        raw=b'original result\r\n'
        (root/'archive').mkdir()
        (root/'archive/result').write_bytes(gzip.compress(raw,mtime=0) if encoding=='gzip' else raw)
        index={'source_artifacts':{'original/result':{'stored':'archive/result', 'encoding':encoding,
               'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}},'receipt_source_checks':[]}
        (root/'SOURCE_INDEX.json').write_text(json.dumps(index))
        return Archive(root),raw

    def test_compressed_original_bytes(self):
        with tempfile.TemporaryDirectory() as d:
            a,raw=self.fixture(Path(d),'gzip')
            self.assertEqual(a.read('original/result'),raw)
            self.assertEqual(a.verify(),1)

    def test_modified_content_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            a,_=self.fixture(Path(d))
            (Path(d)/'archive/result').write_bytes(b'changed')
            with self.assertRaises(ValueError): a.read('original/result')

    def test_wrong_receipt_hash_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            a,_=self.fixture(Path(d))
            with self.assertRaises(ValueError): a.read('original/result','0'*64)

    def test_path_escape_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            a,_=self.fixture(Path(d))
            a.entries['original/result']['stored']='../outside'
            with self.assertRaises(ValueError): a.read('original/result')


if __name__ == '__main__':
    unittest.main()
