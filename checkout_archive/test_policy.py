import unittest

from build_snapshot import policy


class PolicyTests(unittest.TestCase):
    def test_source_results_and_notices(self):
        for path in ('JunaCore/src/JunaCore.jl', 'JunaCore/tools/ldpc/src/COPYRIGHT',
                     'experiments/x/results/frames.csv', 'experiments/x/results/SHA256SUMS',
                     'experiments/x/results/run.ps1', 'experiments/x/results/ber.png'):
            with self.subTest(path=path):
                self.assertEqual(policy(path), '')

    def test_raw_inputs_and_runtime_state(self):
        for path in ('inputs/red_1.mat', 'state/receiver.bin', 'tools/program.exe', '.git/config',
                     '.env', 'data.zip'):
            with self.subTest(path=path):
                self.assertTrue(policy(path))

    def test_manuscripts_and_reference_papers(self):
        for path in ('paper/manuscript.tex', 'paper/reference.pdf', 'paper/report/README.md'):
            with self.subTest(path=path):
                self.assertTrue(policy(path))

    def test_historical_result_report_and_data(self):
        for path in ('paper/n1024r5/N1024R5.json', 'paper/n1024r5/N1024R5.pdf',
                     'paper/report/data/results.csv', 'paper/report/figures/ber.pdf'):
            with self.subTest(path=path):
                self.assertEqual(policy(path), '')


if __name__ == '__main__':
    unittest.main()
