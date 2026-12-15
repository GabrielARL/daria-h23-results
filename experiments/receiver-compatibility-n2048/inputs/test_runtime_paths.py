from pathlib import Path
import tempfile
import unittest
import bundle

class RuntimePathsTests(unittest.TestCase):
    def test_separate_runtime_and_existing_defaults(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);package=root/'package'
            julia=root/'Julia with spaces'/'julia.exe';julia.parent.mkdir();julia.write_bytes(b'test path only')
            depot=root/'existing depot';depot.mkdir()
            self.assertEqual(bundle.runtime_paths(package,julia,depot),(julia.resolve(),depot.resolve()))
            self.assertFalse(package.exists())
            default=package/'runtime/julia/bin/julia.exe';default.parent.mkdir(parents=True);default.write_bytes(b'test path only')
            default_depot=package/'runtime/depot';default_depot.mkdir()
            self.assertEqual(bundle.runtime_paths(package),(default.resolve(),default_depot.resolve()))

    def test_missing_runtime_fails_without_creating_package(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);package=root/'absent'
            with self.assertRaisesRegex(ValueError,'Julia executable missing'):
                bundle.runtime_paths(package)
            julia=root/'julia.exe';julia.write_bytes(b'test path only')
            with self.assertRaisesRegex(ValueError,'Julia depot missing'):
                bundle.runtime_paths(package,julia,root/'absent depot')
            self.assertFalse(package.exists())

if __name__=='__main__':unittest.main()
