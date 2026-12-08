#!/usr/bin/env python3

import importlib.util
from pathlib import Path
import unittest


HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location(
    "build_reference_index", HERE / "build_reference_index.py"
)
BUILD = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(BUILD)


class ReferenceIndexSourceTest(unittest.TestCase):
    def test_all_canonical_daria_sources_are_pinned(self):
        pinned = BUILD.load_pinned_sources(BUILD.DEFAULT_PINNED_SOURCES)
        for hydrophone in (1, 2, 3):
            paths = BUILD.daria_paths(hydrophone, BUILD.DEFAULT_GITHUB_ROOT)
            self.assertEqual(set(paths), {1, 2, 3, 4})
            for path in paths.values():
                relative, digest = BUILD.pinned_digest(
                    path, BUILD.DEFAULT_GITHUB_ROOT, pinned
                )
                self.assertEqual(pinned[relative], digest)

    def test_hydrophone_is_required_and_bounded(self):
        with self.assertRaises(SystemExit):
            BUILD.parse_args(["--output", "/tmp/reference"])
        parsed = BUILD.parse_args(
            ["--output", "/tmp/reference", "--hydrophone", "2"]
        )
        self.assertEqual(parsed.hydrophone, 2)
        with self.assertRaises(SystemExit):
            BUILD.parse_args(
                ["--output", "/tmp/reference", "--hydrophone", "4"]
            )

    def test_expected_population_is_hydrophone_specific(self):
        for hydrophone in (1, 2, 3):
            keys = BUILD.expected_keys(hydrophone)
            self.assertEqual(len(keys), BUILD.EXPECTED_CASES)
            self.assertEqual({key[2] for key in keys}, {hydrophone})


if __name__ == "__main__":
    unittest.main()
