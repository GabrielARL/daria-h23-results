"""Synthetic publication-helper tests; no downloads, live arrays or receivers."""
from contextlib import redirect_stdout
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock

import verify_remote_archive as R
import record_publication as T


class MutatingStream(io.BytesIO):
    def __init__(self, payload, mutate=None):
        super().__init__(payload)
        self.mutate = mutate

    def read(self, size=-1):
        block = super().read(size)
        if self.mutate is not None:
            mutation, self.mutate = self.mutate, None
            mutation()
        return block


class RemoteArchiveTests(unittest.TestCase):
    payload = b'synthetic archive bytes\0' * 37

    def registration(self, root, **changes):
        record = {
            'release_tag': 'synthetic-input-release',
            'archive_name': 'synthetic-inputs.tar.gz',
            'archive_bytes': len(self.payload),
            'archive_sha256': hashlib.sha256(self.payload).hexdigest(),
        }
        record.update(changes)
        raw = json.dumps(record, sort_keys=True).encode() + b'\n'
        path = root / 'tail-input-registration.json'
        path.write_bytes(raw)
        return path, raw

    def invoke(self, root, *, mutate=None, exit_code=0):
        process = mock.MagicMock()
        process.__enter__.return_value = process
        process.stdout = MutatingStream(self.payload, mutate)
        process.wait.return_value = exit_code
        with mock.patch.object(R, 'TOOLS', root), \
                mock.patch.object(R.subprocess, 'Popen', return_value=process) as launch, \
                redirect_stdout(io.StringIO()):
            R.main()
        launch.assert_called_once_with(
            ['gh', 'release', 'download', 'synthetic-input-release',
             '--repo', 'GabrielARL/daria-h23-results', '--pattern',
             'synthetic-inputs.tar.gz', '--output', '-'],
            stdout=R.subprocess.PIPE, stdin=R.subprocess.DEVNULL)
        return process

    def test_pass_records_initial_registration_hash_and_complete_stream(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            registration, initial = self.registration(root)
            self.invoke(root)
            receipt = json.loads((root / 'remote-archive-verification.json').read_text())
            self.assertEqual(receipt['status'], 'passed')
            self.assertEqual(receipt['bytes_read'], len(self.payload))
            self.assertEqual(receipt['sha256'], hashlib.sha256(self.payload).hexdigest())
            self.assertEqual(receipt['local_registration_sha256'], hashlib.sha256(initial).hexdigest())
            self.assertEqual(registration.read_bytes(), initial)
            self.assertIs(receipt['additional_archive_disk_copy_created'], False)
            self.assertEqual({p.name for p in root.iterdir()},
                             {'tail-input-registration.json', 'remote-archive-verification.json'})

    def test_registration_changed_during_stream_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            registration, initial = self.registration(root)
            # Whitespace alone keeps JSON values unchanged but changes its exact
            # immutable bytes; late hashing must not bless this replacement.
            with self.assertRaisesRegex(ValueError, 'registration changed'):
                self.invoke(root, mutate=lambda: registration.write_bytes(initial + b' '))
            self.assertFalse((root / 'remote-archive-verification.json').exists())

    def test_archive_size_mismatch_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self.registration(root, archive_bytes=len(self.payload) + 1)
            with self.assertRaisesRegex(ValueError, 'differs'):
                self.invoke(root)
            self.assertFalse((root / 'remote-archive-verification.json').exists())

    def test_archive_digest_mismatch_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self.registration(root, archive_sha256='0' * 64)
            with self.assertRaisesRegex(ValueError, 'differs'):
                self.invoke(root)
            self.assertFalse((root / 'remote-archive-verification.json').exists())

    def test_download_error_rejected_even_when_stream_bytes_match(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self.registration(root)
            with self.assertRaisesRegex(ValueError, 'download failed'):
                self.invoke(root, exit_code=1)
            self.assertFalse((root / 'remote-archive-verification.json').exists())


class PublicationRecordTests(unittest.TestCase):
    def fixture(self, root):
        archive = root / 'synthetic-inputs.tar.gz'
        archive.write_bytes(b'synthetic published archive')
        tag = 'synthetic-input-release'
        download_url = 'https://github.com/GabrielARL/daria-h23-results/releases/download/' + tag + '/' + archive.name
        registration = {
            'release_tag': tag, 'archive_name': archive.name,
            'archive_bytes': archive.stat().st_size,
            'archive_sha256': T.P.sha(archive), 'download_url': download_url,
        }
        registration_path = root / 'tail-input-registration.json'
        registration_path.write_text(json.dumps(registration, sort_keys=True))
        remote = {
            'status': 'passed', 'local_registration_sha256': T.P.sha(registration_path),
            'sha256': registration['archive_sha256'], 'bytes_read': registration['archive_bytes'],
            'release_tag': tag, 'archive_name': archive.name,
        }
        (root / 'remote-archive-verification.json').write_text(json.dumps(remote, sort_keys=True))
        paths = [archive, Path(str(archive) + '.manifest.json'),
                 root / (T.P.STEM + '-validation.json'), registration_path,
                 root / 'HANDOFF.md', root / 'final-752-reference-audit.json',
                 root / 'SHA256SUMS.txt']
        for path in paths:
            if not path.exists():
                path.write_bytes(b'synthetic metadata for ' + path.name.encode())
        assets = [{
            'id': index, 'name': path.name, 'state': 'uploaded',
            'size': path.stat().st_size, 'digest': 'sha256:' + T.P.sha(path),
            'browser_download_url': download_url if path == archive else
                'https://github.com/GabrielARL/daria-h23-results/releases/download/' + tag + '/' + path.name,
        } for index, path in enumerate(paths, start=1)]
        release = {
            'id': 42, 'draft': False, 'tag_name': tag,
            'published_at': '2026-12-14T00:00:00Z',
            'html_url': 'https://github.com/GabrielARL/daria-h23-results/releases/tag/' + tag,
            'assets': assets,
        }
        return archive, release

    def invoke(self, root, archive, release, mutate=None):
        def api_response(endpoint):
            if endpoint == 'repos/GabrielARL/daria-h23-results':
                return {'private': False}
            self.assertEqual(endpoint, 'repos/GabrielARL/daria-h23-results/releases/tags/synthetic-input-release')
            if mutate is not None:
                mutate()
            return release
        with mock.patch.object(T, 'TOOLS', root), \
                mock.patch.object(T.P, 'ARCHIVE', archive), \
                mock.patch.object(T, 'api', side_effect=api_response) as api, \
                redirect_stdout(io.StringIO()):
            T.main()
        self.assertEqual(api.call_count, 2)

    def test_valid_public_release_records_both_initial_receipt_hashes(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            archive, release = self.fixture(root)
            registration_sha = T.P.sha(root / 'tail-input-registration.json')
            remote_sha = T.P.sha(root / 'remote-archive-verification.json')
            self.invoke(root, archive, release)
            result = json.loads((root / 'publication.json').read_text())
            self.assertEqual(result['registration_sha256'], registration_sha)
            self.assertEqual(result['remote_archive_verification_sha256'], remote_sha)
            self.assertEqual(len(result['assets']), 7)
            self.assertIs(result['full_remote_archive_download_verified'], True)
            self.assertIs(result['repository_private'], False)
            self.assertIs(result['acer_receiver_launch_verified'], False)
            self.assertEqual(result['final_752_status'], 'pending_by_explicit_user_instruction')

    def test_remote_receipt_changed_during_api_calls_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            archive, release = self.fixture(root)
            path = root / 'remote-archive-verification.json'
            initial = path.read_bytes()
            with self.assertRaisesRegex(ValueError, 'Remote verification receipt changed'):
                self.invoke(root, archive, release, mutate=lambda: path.write_bytes(initial + b' '))
            self.assertFalse((root / 'publication.json').exists())

    def test_github_asset_digest_mismatch_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            archive, release = self.fixture(root)
            release['assets'][0]['digest'] = 'sha256:' + '0' * 64
            with self.assertRaisesRegex(ValueError, 'Remote asset bytes differ'):
                self.invoke(root, archive, release)
            self.assertFalse((root / 'publication.json').exists())

    def test_draft_release_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            archive, release = self.fixture(root)
            release['draft'] = True
            with self.assertRaisesRegex(ValueError, 'Release is not published'):
                self.invoke(root, archive, release)
            self.assertFalse((root / 'publication.json').exists())


if __name__ == '__main__':
    unittest.main()
