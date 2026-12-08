import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import build_snapshot
import snapshot
import supplement


class BuilderTests(unittest.TestCase):
    def test_plain_directory_is_explicit_and_prunes_private_metadata(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'result.json').write_text('{}')
            (root / 'cache').mkdir()
            (root / 'cache/ignored.json').write_text('{}')
            paths, metadata = build_snapshot.source_files(root, plain=True)
            self.assertEqual(paths, ['result.json'])
            self.assertIsNone(metadata['source_commit'])
            (root / '.git').mkdir()
            with self.assertRaisesRegex(ValueError, 'cannot bypass'):
                build_snapshot.source_files(root, plain=True)

    def test_rejects_directory_symlink(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'link').symlink_to('/tmp', target_is_directory=True)
            with self.assertRaisesRegex(ValueError, 'symlink'):
                build_snapshot.source_files(root, plain=True)

    def test_expands_pinned_submodule(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'vendor/core').mkdir(parents=True)
            def git(directory, *args):
                nested = Path(directory).name == 'core'
                if args[0] == 'status':
                    return ''
                if args[0] == 'ls-files':
                    return ('100644 blob 0\tsource.jl\0' if nested
                            else '160000 pinned 0\tvendor/core\0')
                if args[0] == 'rev-parse':
                    return 'pinned' if nested else 'parent'
                if args[0] == 'remote':
                    return 'https://example.invalid/source.git'
                raise AssertionError(args)
            with patch.object(build_snapshot, 'git', side_effect=git):
                paths, metadata = build_snapshot.source_files(root)
            self.assertEqual(paths, ['vendor/core/source.jl'])
            self.assertEqual(metadata['submodules'][0]['source_commit'], 'pinned')

    def test_rejects_dirty_checkout(self):
        with patch.object(build_snapshot, 'git', return_value=' M changed.jl'):
            with self.assertRaisesRegex(ValueError, 'must be clean'):
                build_snapshot.source_files(Path('/tmp'))


class SupplementTests(unittest.TestCase):
    def test_published_supplement_and_diagnostic_counts(self):
        supplement.check()

    def test_corrupted_trial_is_rejected(self):
        real = snapshot.Snapshot(snapshot.ROOT / 'JadeJcade-results')
        class Altered:
            by_path = real.by_path
            def read(self, row):
                data = json.loads(real.read(row))
                data['admm_trials'][0]['ber'] = 1.0
                return json.dumps(data).encode()
        with self.assertRaisesRegex(ValueError, 'Trial BER mismatch'):
            supplement.diagnostic_tables(Altered(), {supplement.DECODER: 'decoder', supplement.RUNNER: 'runner'})

    def test_original_source_cannot_be_overwritten_by_supplement(self):
        obj = snapshot.Snapshot.__new__(snapshot.Snapshot)
        obj.by_path = {'source.jl': {}}
        obj.source = {'supplemental_files': [{'path': 'source.jl'}]}
        with self.assertRaisesRegex(ValueError, 'overwrite'):
            list(obj.supplemental_files())

    def test_missing_notice_hash_is_rejected(self):
        obj = snapshot.Snapshot(snapshot.DEFAULT)
        obj.source = copy.deepcopy(obj.source)
        obj.source['supplemental_files'][0]['sha256'] = '0' * 64
        with self.assertRaisesRegex(ValueError, 'hash mismatch'):
            list(obj.supplemental_files())


if __name__ == '__main__':
    unittest.main()
