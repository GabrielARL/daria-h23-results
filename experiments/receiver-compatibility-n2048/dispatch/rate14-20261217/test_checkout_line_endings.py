"""Exercise the pinned files with Windows-style Git autocrlf enabled."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent


def git(root, *args):
    env = dict(os.environ, GIT_NO_LAZY_FETCH='1', GIT_OPTIONAL_LOCKS='0')
    return subprocess.check_output(['git', '-C', str(root), *args], env=env, stderr=subprocess.PIPE)


class CheckoutLineEndingsTests(unittest.TestCase):
    def test_pinned_files_keep_exact_bytes_with_autocrlf_true(self):
        relative = [Path('queue.json'), Path('ACTIVE_QUEUE.json'),
                    Path('redistribution-h1-20261217-001/redistribution.json')]
        relative += [Path('configs') / ('n2048-' + pilot + '.toml') for pilot in ('p025', 'p05', 'p15')]
        with tempfile.TemporaryDirectory(prefix='r14-checkout-test-') as temporary:
            root = Path(temporary)
            source = root / 'source'
            source.mkdir()
            git(source, 'init', '-q')
            git(source, 'config', 'user.name', 'DARIA checkout test')
            git(source, 'config', 'user.email', 'checkout-test@example.invalid')
            git(source, 'config', 'core.autocrlf', 'true')
            (source / '.gitattributes').write_bytes((HERE / '.gitattributes').read_bytes())
            expected = {}
            for item in relative:
                data = (HERE / item).read_bytes()
                self.assertNotIn(b'\r\n', data, str(item))
                target = source / item
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
                expected[item] = hashlib.sha256(data).hexdigest()
            git(source, 'add', '--all')
            git(source, '-c', 'core.hooksPath=/dev/null', 'commit', '-q', '-m', 'Fixture only')
            git(root, '-c', 'core.autocrlf=true', 'clone', '-q', '--local', str(source), str(root / 'checkout'))
            for item, digest in expected.items():
                self.assertEqual(hashlib.sha256((root / 'checkout' / item).read_bytes()).hexdigest(), digest, str(item))

    def test_binary_arrays_and_archives_are_not_text(self):
        with tempfile.TemporaryDirectory(prefix='r14-attributes-test-') as temporary:
            root = Path(temporary)
            git(root, 'init', '-q')
            (root / '.gitattributes').write_bytes((HERE / '.gitattributes').read_bytes())
            for name in ('object.bin', 'metadata.tar.gz', 'state.jls.xz'):
                result = git(root, 'check-attr', 'text', '--', name).decode()
                self.assertTrue(result.strip().endswith(': unset'), result)


if __name__ == '__main__':
    unittest.main()
