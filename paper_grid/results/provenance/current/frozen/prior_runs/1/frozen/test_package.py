import hashlib
import json
from pathlib import Path, PurePosixPath
import tarfile
import unittest

from benchmark import RUNNER_SHA, digest
from prepare import CONFIGURATIONS, jobs

ROOT = Path(__file__).resolve().parent


class PackageTests(unittest.TestCase):
    def test_frozen_source_archive(self):
        path = ROOT / "source-e3a994d.tar.gz"
        self.assertEqual(digest(path), "5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6")
        with tarfile.open(path) as archive:
            for member in archive.getmembers():
                self.assertFalse(PurePosixPath(member.name).is_absolute())
                self.assertNotIn("..", PurePosixPath(member.name).parts)
                self.assertFalse(member.issym() or member.islnk())
            data = archive.extractfile("CAJODE_simulations-e3a994d/scripts/run_paper_curve_completion.jl").read()
            self.assertEqual(hashlib.sha256(data).hexdigest(), RUNNER_SHA)
            self.assertIn("CAJODE_simulations-e3a994d/LICENSE_STATUS.md", archive.getnames())

    def test_published_plan_and_configurations(self):
        manifest = json.loads((ROOT / "plan/manifest.json").read_text())
        self.assertEqual(manifest["jobs"], jobs())
        self.assertEqual(manifest["total_cases"], 81216)
        for key, (_, _, _, sha) in CONFIGURATIONS.items():
            self.assertEqual(digest(ROOT / "plan/configs" / (key + ".toml")), sha)


if __name__ == "__main__":
    unittest.main()
