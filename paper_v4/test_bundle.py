"""Focused integrity and portability tests; no recordings or receiver runs."""
from pathlib import Path
import unittest
from unittest.mock import patch

from bundle import Bundle, HERE, inside
from reproduce import load_builder


class BundleTests(unittest.TestCase):
    def test_path_escape_rejected(self):
        for path in ('../outside', '/absolute', 'nested/../../outside'):
            with self.assertRaises(ValueError):
                inside(HERE, path)

    def test_expected_digest_rejected(self):
        bundle = Bundle()
        name = bundle.index['groups']['paper_sources'][0]
        with self.assertRaises(ValueError):
            bundle.read(name, '0' * 64)

    def test_altered_content_rejected(self):
        bundle = Bundle()
        name = next(n for n,e in bundle.index['source_artifacts'].items() if e['encoding']=='identity')
        with patch.object(Path, 'read_bytes', return_value=b'changed'):
            with self.assertRaises(ValueError):
                bundle.read(name)

    def test_collect_never_reads_historical_workstation(self):
        bundle = Bundle()
        module = load_builder(bundle, HERE / 'reference')
        original_read = Path.read_bytes
        old_root = Path(bundle.index['original_root'])

        def guarded(path):
            if path.is_relative_to(old_root) and not path.is_relative_to(bundle.root):
                raise AssertionError(f'Attempted historical workstation read: {path}')
            return original_read(path)

        with patch.object(Path, 'read_bytes', guarded):
            points, identities, summary, status = module.collect()
        self.assertEqual(len(points), 2880)
        self.assertEqual(len(module.SOURCE_HASHES), 79)
        self.assertEqual([s['daria_errors'] for s in summary], [857567,546477,417467])
        self.assertEqual([s['daria_exact'] for s in summary], [4770,5607,6572])
        self.assertEqual(sum(s['daria_lower'] for s in summary), 461)


if __name__ == '__main__':
    unittest.main()
