"""Regression checks for exact scientific identity and paired memory statistics."""
import copy
from pathlib import Path
import tempfile
import unittest

from compare_memory import ANCHORS, compare


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.baseline = self.fixture(Path(self.temporary.name) / "baseline")
        self.candidate = self.fixture(Path(self.temporary.name) / "candidate")

    @staticmethod
    def fixture(root):
        run = dict(rows={}, paths={}, profiles={}, report={"profiler_sha256": "same-profiler"})
        for curve in ANCHORS:
            config = curve.rsplit("-red", 1)[0]
            order = ((1, 18), (1, 0), (1, 30), (2, 0), (2, 18), (2, 30))
            for index, (frame, snr) in enumerate(order, 1):
                case = curve, frame, snr
                path = root / curve / f"f{frame}_s{snr}"
                path.mkdir(parents=True)
                (path / "trace.json").write_bytes(b'{"exact_trace":true}\n')
                run["paths"][case] = path
                run["rows"][case] = dict(configuration=config, curve_id=curve,
                    frame=frame, snr_db=snr, bit_errors=7, received_sha256="same-signal",
                    trace_sha256="same-trace", allocated_bytes=100, decode_seconds=1.0,
                    worker_sha256="worker", job_sha256="job")
                memory = dict(heap_live_bytes=1000, VmRSS_kib=2000,
                              VmHWM_kib=3000, VmStk_kib=132, VmSwap_kib=0)
                run["profiles"][case] = dict(configuration=config,
                    case_index_for_configuration=index, warmup=index == 1,
                    allocation_sampling_enabled=index == 2, full_case_seconds=2.0,
                    full_case_allocated_bytes=200, full_case_allocation_count=20,
                    full_case_gc_seconds=0.1, after_full_gc=memory,
                    after_case=copy.deepcopy(memory))
        return run

    def test_medians_exclude_compilation_and_sampling(self):
        for case, profile in self.candidate["profiles"].items():
            if profile["warmup"] or profile["allocation_sampling_enabled"]:
                profile["full_case_seconds"] = 999999
                self.candidate["rows"][case]["decode_seconds"] = 999999
        report = compare(self.baseline, self.candidate)
        self.assertEqual(report["cases"], 18)
        self.assertEqual(report["warm_unsampled_paired_cases"], 12)
        self.assertEqual(len(report["excluded_from_medians"]), 6)
        for config in report["changes"].values():
            self.assertEqual(config["solver_seconds"]["change"], 0)
            self.assertEqual(config["full_case_seconds"]["change"], 0)

    def test_scientific_fields_and_new_schema_are_exact(self):
        case = next(iter(self.candidate["rows"]))
        for field, value in (("bit_errors", 8), ("received_sha256", "different"),
                             ("unknown_scientific_field", 1), ("unknown_null_field", None)):
            with self.subTest(field=field):
                changed = copy.deepcopy(self.candidate)
                changed["rows"][case][field] = value
                with self.assertRaisesRegex(ValueError, "Scientific receipt differs"):
                    compare(self.baseline, changed)

    def test_trace_bytes_are_checked_beyond_receipt_hash(self):
        case = next(iter(self.candidate["rows"]))
        (self.candidate["paths"][case] / "trace.json").write_bytes(b'{"exact_trace":false}\n')
        with self.assertRaisesRegex(ValueError, "Trace bytes differ"):
            compare(self.baseline, self.candidate)

    def test_only_explicit_resource_and_provenance_changes_allowed(self):
        for row in self.candidate["rows"].values():
            row.update(worker_sha256="candidate", job_sha256="new-job",
                       memory_overlay_sha256="overlay", allocated_bytes=50)
        report = compare(self.baseline, self.candidate)
        for config in report["changes"].values():
            self.assertEqual(config["solver_allocated_bytes"]["change_percent"], -50)

    def test_missing_population_and_changed_profiler_fail(self):
        changed = copy.deepcopy(self.candidate)
        changed["rows"].pop(next(iter(changed["rows"])))
        with self.assertRaisesRegex(ValueError, "populations differ"):
            compare(self.baseline, changed)
        self.candidate["report"]["profiler_sha256"] = "different"
        with self.assertRaisesRegex(ValueError, "Profiling implementation differs"):
            compare(self.baseline, self.candidate)

    def test_rss_growth_is_reported_and_optional_limit_enforced(self):
        for profile in self.candidate["profiles"].values():
            profile["after_full_gc"]["VmRSS_kib"] += 1000 * profile["case_index_for_configuration"]
        report = compare(self.baseline, self.candidate)
        for config in report["candidate"].values():
            self.assertEqual(config["post_gc_rss_trend"]["slope_kib_per_case"], 1000)
            self.assertEqual(config["post_gc_rss_trend"]["first_to_last_growth_kib"], 3000)
        with self.assertRaisesRegex(ValueError, "exceeds supplied limit"):
            compare(self.baseline, self.candidate, max_post_gc_growth_mib=1)


if __name__ == "__main__":
    unittest.main()
