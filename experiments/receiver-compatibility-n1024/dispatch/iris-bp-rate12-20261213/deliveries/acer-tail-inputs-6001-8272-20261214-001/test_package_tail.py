"""Synthetic packaging tests only; no live arrays, Julia, receiver or upload."""
import gzip
import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest import mock

import package_canonical_tail as P


class PackagingTests(unittest.TestCase):
    def fixture(self, root):
        source = root / 'source.bin'
        source.write_bytes(b'canonical synthetic bytes\0' * 13)
        return {'objects/test.bin': {'path': source, 'bytes': source.stat().st_size,
                                     'sha256': P.sha(source)}}, {'status': 'synthetic-test', 'members': {}}

    def test_archive_all_member_readback(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            members, inventory = self.fixture(root)
            path = root / 'fixture.tar.gz'
            result = P.create_archive(members, inventory, path, guard=lambda *args: {})
            self.assertEqual(result['archive_members_verified'], 2)
            self.assertEqual(result['archive_sha256'], P.sha(path))
            self.assertFalse(Path(str(path) + '.partial').exists())

    def test_never_overwrite_archive_or_partial_or_dangling_symlink(self):
        for which, symlink in [('final', False), ('partial', False), ('final', True), ('partial', True)]:
            with self.subTest(which=which, symlink=symlink), tempfile.TemporaryDirectory() as td:
                root = Path(td)
                members, inventory = self.fixture(root)
                path = root / 'fixture.tar.gz'
                target = path if which == 'final' else Path(str(path) + '.partial')
                if symlink:
                    target.symlink_to(root / 'missing')
                else:
                    target.write_bytes(b'preserve')
                with self.assertRaises(ValueError):
                    P.create_archive(members, inventory, path, guard=lambda *args: {})
                self.assertTrue(target.is_symlink() if symlink else target.read_bytes() == b'preserve')

    def test_source_changed_preserves_partial(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            members, inventory = self.fixture(root)
            members['objects/test.bin']['path'].write_bytes(b'changed')
            path = root / 'fixture.tar.gz'
            with self.assertRaises((ValueError, OSError)):
                P.create_archive(members, inventory, path, guard=lambda *args: {})
            self.assertFalse(path.exists())
            self.assertTrue(Path(str(path) + '.partial').exists())

    def test_space_denial_before_write(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            members, inventory = self.fixture(root)
            path = root / 'fixture.tar.gz'
            with self.assertRaisesRegex(ValueError, 'space'):
                P.create_archive(members, inventory, path,
                                 guard=lambda *args: (_ for _ in ()).throw(ValueError('space')))
            self.assertFalse(path.exists())
            self.assertFalse(Path(str(path) + '.partial').exists())

    def test_final_source_guard_denies_publication(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            members, inventory = self.fixture(root)
            path = root / 'fixture.tar.gz'
            with self.assertRaisesRegex(ValueError, 'changed'):
                P.create_archive(members, inventory, path, guard=lambda *args: {},
                                 final_guard=lambda: (_ for _ in ()).throw(ValueError('changed')))
            self.assertFalse(path.exists())
            self.assertTrue(Path(str(path) + '.partial').exists())

    def test_readback_hash_duplicate_and_unsafe_member(self):
        scenarios = [(['allowed'], b'bad', hashlib.sha256(b'yes').hexdigest()),
                     (['allowed', 'allowed'], b'x', hashlib.sha256(b'x').hexdigest()),
                     (['../escape'], b'x', hashlib.sha256(b'x').hexdigest())]
        for names, data, digest in scenarios:
            with self.subTest(names=names), tempfile.TemporaryDirectory() as td:
                path = Path(td) / 'bad.tar.gz'
                with tarfile.open(path, 'w:gz') as archive:
                    for name in names:
                        info = tarfile.TarInfo(name)
                        info.size = len(data)
                        archive.addfile(info, io.BytesIO(data))
                expected = {name: {'bytes': len(data), 'sha256': digest} for name in names}
                with self.assertRaises(ValueError):
                    P.verify_archive(path, expected)

    def test_gzip_crc_corruption_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            members, inventory = self.fixture(root)
            path = root / 'fixture.tar.gz'
            P.create_archive(members, inventory, path, guard=lambda *args: {})
            data = bytearray(path.read_bytes())
            data[-8] ^= 1
            path.write_bytes(data)
            internal = P.canonical_json(inventory)
            expected = {P.PREFIX + '/' + n: e for n, e in members.items()}
            expected[P.PREFIX + '/PACKAGE-MANIFEST.json'] = {
                'bytes': len(internal), 'sha256': hashlib.sha256(internal).hexdigest()}
            with self.assertRaises(OSError):
                P.verify_archive(path, expected)

    def test_appended_gzip_member_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / 'bad.tar.gz'
            with tarfile.open(path, 'w:gz') as archive:
                info = tarfile.TarInfo('allowed')
                info.size = 1
                archive.addfile(info, io.BytesIO(b'x'))
            with path.open('ab') as stream, gzip.GzipFile(fileobj=stream, mode='wb') as compressed:
                with tarfile.open(fileobj=compressed, mode='w') as archive:
                    info = tarfile.TarInfo('forbidden')
                    info.size = 1
                    archive.addfile(info, io.BytesIO(b'y'))
            with self.assertRaises(ValueError):
                P.verify_archive(path, {'allowed': {'bytes': 1, 'sha256': hashlib.sha256(b'x').hexdigest()}})

    def test_disk_reserve_exact_boundary(self):
        with mock.patch.object(P.shutil, 'disk_usage', return_value=mock.Mock(free=100)):
            self.assertEqual(P.space_guard('/synthetic', 50, reserve=50)['margin_bytes'], 0)
            with self.assertRaises(ValueError):
                P.space_guard('/synthetic', 51, reserve=50)
            with self.assertRaises(ValueError):
                P.space_guard('/synthetic', True, reserve=50)

    def test_no_raw_artifact_or_symlink_member(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            source = root / 'raw.mat'
            source.write_bytes(b'x')
            with self.assertRaises(ValueError):
                P.add_member({}, 'inputs/raw.mat', source)
            link = root / 'link'
            link.symlink_to(source)
            with self.assertRaises(ValueError):
                P.add_member({}, 'inputs/link', link)

    def test_safe_names(self):
        for name in ('', '/abs', '../escape', 'a/../b', 'a\\b', 'C:/escape', './a', 'a//b'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                P.safe_name(name)

    def test_exact_tail_constants(self):
        self.assertEqual(P.REQUEST_SHA, 'cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f')
        self.assertIn('verify_h3_half_canonical_inputs.py', P.HANDOFF_HELPERS)
        self.assertNotIn('diagnostic-subset.toml', P.HANDOFF_HELPERS)
        self.assertEqual(P.RESERVE_BYTES, 10 * 1024 ** 3)
        self.assertEqual(len(P.CONFIG_SHA), 3)
        self.assertIn('test_verify_tail.py', P.HANDOFF_HELPERS)

    def test_unreviewed_verifier_denied_before_import(self):
        with mock.patch.object(P.importlib.util, 'spec_from_file_location') as loader:
            with self.assertRaisesRegex(ValueError, 'reviewed'):
                P.verifier_gate('0' * 64)
            loader.assert_not_called()

    def test_missing_archive_member_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / 'bad.tar.gz'
            with tarfile.open(path, 'w:gz'):
                pass
            with self.assertRaisesRegex(ValueError, 'incomplete'):
                P.verify_archive(path, {'missing': {'bytes': 1, 'sha256': '0' * 64}})

    def test_nonfile_archive_member_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / 'bad.tar.gz'
            with tarfile.open(path, 'w:gz') as archive:
                info = tarfile.TarInfo('symlink')
                info.type = tarfile.SYMTYPE
                info.linkname = '/unsafe'
                archive.addfile(info)
            with self.assertRaises(ValueError):
                P.verify_archive(path, {'symlink': {'bytes': 0, 'sha256': hashlib.sha256(b'').hexdigest()}})

    def test_receipt_no_overwrite_and_fsync_publication(self):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / 'receipt.json'
            P.write_receipt(path, {'status': 'synthetic'})
            before = path.read_bytes()
            with self.assertRaises(ValueError):
                P.write_receipt(path, {'status': 'wrong'})
            self.assertEqual(path.read_bytes(), before)
            self.assertFalse(Path(str(path) + '.partial').exists())


if __name__ == '__main__':
    unittest.main()
