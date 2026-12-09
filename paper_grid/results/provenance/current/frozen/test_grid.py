import copy
from pathlib import Path
import tempfile
import tomllib
import unittest

from benchmark import SOURCE_COMMIT, RUNNER_SHA
from grid_common import ROOT, validate_row, write_job
from grid_controller import batches, make_status
from prepare import jobs, CONFIGURATIONS


class GridTests(unittest.TestCase):
    def test_case_function_is_benchmark_identical(self):
        warm = (ROOT / "warm_benchmark.jl").read_text()
        worker = (ROOT / "grid_worker.jl").read_text()
        self.assertEqual(warm[warm.index("function rss_kib()"):warm.index("\nfunction run_curve")],
                         worker[worker.index("function rss_kib()"):worker.index("\nfunction run_job")].rstrip() + "\n")

    def test_batches_cover_each_case_once(self):
        selected = list(batches({}))
        keys = [(j["curve_id"], f, s) for j in selected for f, s in j["cases"]]
        self.assertEqual(len(keys), 81216)
        self.assertEqual(len(set(keys)), 81216)
        self.assertLessEqual(max(len(j["cases"]) for j in selected), 128)
        prior = {key: {} for key in keys[:752]}
        pending = [(j["curve_id"], f, s) for j in batches(prior) for f, s in j["cases"]]
        self.assertEqual(len(pending), 81216-752)
        self.assertFalse(set(pending) & prior.keys())

    def test_job_roundtrip(self):
        job = dict(jobs()[0], cases=[[1,0], [2,18]], baseline_packet="/data/baseline",
                   baseline_hashes={"frames.csv_sha256": "a"*64})
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "job.toml"
            write_job(path, [job], "b"*64)
            decoded = tomllib.loads(path.read_text())
            self.assertEqual(decoded["jobs"][0]["cases"], [[1,0], [2,18]])
            self.assertEqual(decoded["jobs"][0]["baseline_hashes"], job["baseline_hashes"])
            with self.assertRaises(FileExistsError):
                write_job(path, [job], "b"*64)

    def test_native_case_guards(self):
        path = ROOT / "evidence/benchmark-002/cases/n1024-r05-p15-red1-h2/f1_s18/completion.toml"
        row = tomllib.loads(path.read_text())
        row.update(status="complete", origin="new", source_commit=SOURCE_COMMIT,
                   source_runner_sha256=RUNNER_SHA,
                   configuration_sha256=CONFIGURATIONS[row["configuration"]][3], worker_sha256="a"*64)
        validate_row(row, path.with_name("trace.json"), "a"*64)
        for field, value in (("maximum_updates", 10), ("payload_seed", 1), ("configuration_sha256", "b"*64),
                             ("frame", 48), ("decoder_calls", 1), ("worker_sha256", "b"*64)):
            changed = copy.deepcopy(row)
            changed[field] = value
            with self.assertRaises(ValueError, msg=field):
                validate_row(changed, worker_sha="a"*64)

    def test_progress_separates_imports_and_ineligible(self):
        status = make_status({1: {"origin":"import", "numerical_status":"passed"},
                              2: {"origin":"new", "numerical_status":"failed"}}, "running")
        self.assertEqual((status["imported_cases"], status["new_cases"], status["ber_eligible_cases"],
                          status["numerically_ineligible_cases"]), (1,1,1,1))


if __name__ == "__main__":
    unittest.main()
