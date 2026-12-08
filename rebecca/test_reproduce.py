import unittest
from reproduce import Archive, ROOT, RUNS, aggregate, collect, truth


class ReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tables, cls.report = collect(Archive(ROOT))

    def test_complete_hydrophone_results(self):
        summary = self.tables['summary.csv']
        self.assertEqual([r['payload_errors'] for r in summary], [674922, 410049, 320494])
        self.assertEqual([r['exact_frames'] for r in summary], [5685, 6530, 7228])
        for r in summary:
            self.assertEqual(r['frames'], 9024)
            self.assertEqual(r['payload_bits'], 15978496)

    def test_case_identity_against_frozen_reference(self):
        main = [r for r in self.report['campaigns'] if r['run'] in RUNS.values()]
        self.assertEqual(len(main), 3)
        for r in main:
            self.assertEqual(set(r['reference_identity_matches'].values()), {9024})
            self.assertEqual(len(r['reference_identity_matches']), 6)

    def test_partial_and_ineligible_campaigns_retained(self):
        by_run = {r['run']: r for r in self.report['campaigns']}
        partial = by_run['ls-parity-admm-red-h1-curve-001']
        self.assertEqual(partial['completed_cases'], 1823)
        self.assertFalse(partial['ber_complete'])
        droot = by_run['r3-rebecca-droot-single-sweep-approx-red-curve-001-a2']
        self.assertEqual(droot['completed_cases'], 9024)
        self.assertEqual(droot['eligible_cases'], 9023)
        self.assertEqual(droot['complete_cells'], 191)
        self.assertFalse(droot['ber_complete'])

    def test_cccp_anchor_distinct_from_full_grid(self):
        benchmark = self.report['analytic_cccp_benchmark']
        self.assertEqual(benchmark['pairs'], 6)
        self.assertEqual(benchmark['fast_wins'], 6)
        self.assertAlmostEqual(benchmark['median_paired_end_to_end_speedup'], 1.4263, places=4)
        self.assertEqual(self.report['historical_locks']['unrecovered_revision'], 1)


class ArithmeticTests(unittest.TestCase):
    def test_bool_case_and_invalid_values(self):
        self.assertTrue(truth('True'))
        self.assertTrue(truth('true'))
        self.assertFalse(truth('False'))
        with self.assertRaises(ValueError):
            truth('')

    def test_weighted_ber(self):
        points = [dict(hydrophone=1, frames=1, payload_errors=10, payload_bits=100,
                       exact_frames=0, strict_accepted_frames=0),
                  dict(hydrophone=1, frames=1, payload_errors=5, payload_bits=10,
                       exact_frames=0, strict_accepted_frames=0)]
        self.assertEqual(aggregate(points, ['hydrophone'])[0]['payload_ber'], 15 / 110)


if __name__ == '__main__':
    unittest.main()
