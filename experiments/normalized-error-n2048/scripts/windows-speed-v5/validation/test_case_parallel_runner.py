import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'outputs/daria-windows'))
import runner_case_parallel as runner


class CaseParallelRunnerTests(unittest.TestCase):
    def test_memory_budget_rejects_eight_processes(self):
        self.assertEqual(runner.worker_count('auto', 9000, 8), 1)
        with self.assertRaises(ValueError):
            runner.worker_count('8', 64000, 8)
        with self.assertRaises(RuntimeError):
            runner.worker_count('auto', 8000, 8)

    def test_offline_execution_has_eight_cases_without_nested_pools(self):
        cfg = runner.settings(runner.argparse.Namespace(data=None, workers=None, hydrophones=None))
        cfg['memory'] = runner.memory_for_workers(1, 8)
        env = runner.environment(cfg)
        self.assertEqual(env['JULIA_NUM_THREADS'], '8')
        self.assertEqual(env['DARIA_CASE_LANES'], '8')
        self.assertEqual(env['DARIA_KERNEL_THREADS'], '1')
        self.assertEqual(env['JULIA_PKG_OFFLINE'], 'true')
        self.assertEqual(env['JULIA_PKG_SERVER'], '')
        self.assertTrue(all(env[key] == '1' for key in runner.THREAD_VARS if key != 'JULIA_NUM_THREADS'))

    def test_parent_run_sources_are_unchanged(self):
        self.assertEqual(runner.digest(runner.ROOT / 'candidate_trial.jl'), runner.BENCHMARK_PARENT_SHA256)
        self.assertEqual(runner.digest(runner.ROOT / 'candidate_case_parallel.jl'), runner.FAST_SHA256)


if __name__ == '__main__':
    unittest.main()
