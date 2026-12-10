"""Scheduling and resume safeguards; no Julia process is launched."""
import collections
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import tomllib
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("speed_controller", ROOT / "run_speed_comparison.py")
CONTROLLER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CONTROLLER)


class ControllerTests(unittest.TestCase):
    def provenance_fixture(self, root):
        variants = {variant: str(i) * 64 for i, variant in enumerate(CONTROLLER.VARIANTS)}
        (root / "sources/daria").mkdir(parents=True)
        (root / "sources/daria/manifest.toml").write_text("\n".join(
            f'[[sources]]\nid = "{variant}"\nsha256 = "{sha}"' for variant, sha in variants.items()), encoding="utf-8")
        helper = b"module SyntheticOwnedS6\nend\n"
        (root / "speed_s6_owned.jl").write_bytes(helper)
        manifest = dict(archive_source_sha256=variants["speed_s6"],
                        implementation_source_sha256=hashlib.sha256(helper).hexdigest(),
                        effective_source_sha256="e" * 64)
        (root / "speed_s6_owned_manifest.toml").write_text("\n".join(
            f'{key} = "{value}"' for key, value in manifest.items()), encoding="utf-8")
        (root / "daria_speed_backend.jl").write_text("module SyntheticWorkspace\nend\n", encoding="utf-8")
        return variants, manifest

    def test_balanced_recorded_case_schedule(self):
        cases = CONTROLLER.comparison_cases()
        self.assertEqual(len({case["case_id"] for case in cases}), 36)
        self.assertEqual(cases[0]["case_id"], "p15-snr30-red1-h2-f01")
        self.assertEqual(cases[1]["case_id"], "p15-snr18-red1-h1-f01")
        self.assertEqual(cases[2]["case_id"], "p15-snr00-red1-h3-f01")
        self.assertEqual(cases[24]["case_id"], "p025-snr00-red1-h2-f01")
        self.assertEqual([case["pilot"] for case in cases], ["p15"] * 12 + ["p05"] * 12 + ["p025"] * 12)
        by_channel = collections.defaultdict(list)
        pilot_snr = collections.Counter()
        for case in cases:
            by_channel[case["capture"], case["hydrophone"]].append(case)
            pilot_snr[case["pilot"], case["snr_db"]] += 1
        self.assertEqual(len(by_channel), 12)
        for group in by_channel.values():
            self.assertEqual({case["snr_db"] for case in group}, {0, 18, 30})
            self.assertEqual({case["pilot"] for case in group}, {"p025", "p05", "p15"})
        self.assertEqual(set(pilot_snr.values()), {4})

    def test_resume_checks_source_pins_without_overwriting(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "run"
            fixture_root = Path(temporary) / "source"
            variants, owned = self.provenance_fixture(fixture_root)
            with patch.object(CONTROLLER, "source_inventory", return_value={"runner": "a" * 64}):
                first = CONTROLLER.prepare_plan(output, fixture_root)
                initial_bytes = (output / "plan.toml").read_bytes()
                self.assertEqual(CONTROLLER.prepare_plan(output, fixture_root), first)
                parsed = tomllib.loads(initial_bytes.decode())
                self.assertEqual(set(parsed["variant_source_hashes"]), set(CONTROLLER.VARIANTS))
                self.assertEqual(parsed["variant_source_hashes"], variants)
                for variant in ("speed_s5",):
                    self.assertEqual(parsed["variant_implementation_source_hashes"][variant], variants[variant])
                    self.assertEqual(parsed["variant_effective_source_hashes"][variant], variants[variant])
                    self.assertEqual(parsed["variant_implementation_revisions"][variant], "archived")
                for variant in ("speed_s1", "speed_s2"):
                    self.assertNotEqual(parsed["variant_implementation_source_hashes"][variant], variants[variant])
                    self.assertEqual(parsed["variant_implementation_source_hashes"][variant],
                                     parsed["variant_effective_source_hashes"][variant])
                    self.assertEqual(parsed["variant_implementation_revisions"][variant], "decode_owned_julia_workspaces")
                self.assertEqual(parsed["variant_implementation_source_hashes"]["speed_s6"], owned["implementation_source_sha256"])
                self.assertEqual(parsed["variant_effective_source_hashes"]["speed_s6"], owned["effective_source_sha256"])
                self.assertEqual(parsed["variant_implementation_revisions"]["speed_s6"], "s6_owned_cholmod_workspaces")
                self.assertEqual(parsed["heap_size_hint"], "1600M")
                self.assertEqual(parsed["soft_rss_limit_mib"], 2400)
                self.assertEqual(parsed["gc_policy"], "full_gc_and_allocator_trim_before_each_arm")
            with patch.object(CONTROLLER, "source_inventory", return_value={"runner": "b" * 64}):
                with self.assertRaisesRegex(ValueError, "source_hashes"):
                    CONTROLLER.prepare_plan(output, fixture_root)
            self.assertEqual((output / "plan.toml").read_bytes(), initial_bytes)

    def test_workspace_change_invalidates_resume_plan(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "source"
            self.provenance_fixture(root)
            output = Path(temporary) / "run"
            with patch.object(CONTROLLER, "source_inventory", return_value={}):
                CONTROLLER.prepare_plan(output, root)
                (root / "daria_speed_backend.jl").write_text("changed workspace", encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "variant_implementation_source_hashes"):
                    CONTROLLER.prepare_plan(output, root)

    def test_owned_implementation_requires_matching_helper_and_archive(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            variants, owned = self.provenance_fixture(root)
            CONTROLLER.implementation_provenance(variants, root)
            with self.assertRaisesRegex(ValueError, "archival S6 source"):
                CONTROLLER.implementation_provenance(dict(variants, speed_s6="a" * 64), root)
            (root / "speed_s6_owned.jl").write_bytes(b"changed helper")
            with self.assertRaisesRegex(ValueError, "helper hash"):
                CONTROLLER.implementation_provenance(variants, root)

    def test_worker_memory_settings_come_from_frozen_plan(self):
        with patch.dict(CONTROLLER.os.environ, {"JULIA_HEAP_SIZE_HINT": "1000M",
                                               "DARIA_SPEED_SOFT_RSS_MIB": "2000"}):
            environment = CONTROLLER.worker_environment({"heap_size_hint": "1600M",
                                                        "soft_rss_limit_mib": 2400})
        self.assertEqual(environment["JULIA_HEAP_SIZE_HINT"], "1600M")
        self.assertEqual(environment["DARIA_SPEED_SOFT_RSS_MIB"], "2400")
        self.assertEqual(environment["JULIA_PKG_OFFLINE"], "true")
        self.assertEqual(environment["JULIA_NUM_THREADS"], "1")

    def test_rejects_foreign_and_incomplete_completed_receipts(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            (output / "cases").mkdir()
            case_id = CONTROLLER.comparison_cases()[0]["case_id"]
            path = output / "cases" / f"{case_id}.toml"
            plan = {"run_id": "test", "expected_case_ids": [case_id]}
            (output / "plan.toml").write_text('run_id = "test"\n', encoding="utf-8")
            digest = hashlib.sha256((output / "plan.toml").read_bytes()).hexdigest()
            path.write_text(f'case_id = "{case_id}"\nrun_id = "foreign"\nstatus = "complete"\n', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Foreign receipt"):
                CONTROLLER.complete_cases(output, plan)
            header = f'case_id = "{case_id}"\nrun_id = "test"\nstatus = "complete"\n'
            path.write_text(header, encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "different plan"):
                CONTROLLER.complete_cases(output, plan)
            path.write_text(header + f'plan_sha256 = "{digest}"\n', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "incomplete repetitions"):
                CONTROLLER.complete_cases(output, plan)
            body = path.read_text()
            for variant in CONTROLLER.VARIANTS:
                for repetition in range(1, 5):
                    body += f'\n[[rows]]\nvariant_id = "{variant}"\nrepetition = {repetition}\n'
            path.write_text(body, encoding="utf-8")
            self.assertEqual(CONTROLLER.complete_cases(output, plan), [case_id])


if __name__ == "__main__":
    unittest.main()
