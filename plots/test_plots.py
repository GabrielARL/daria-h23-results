import unittest
from build_plots import aggregate, collect, partial_records, BITS


class PlotTests(unittest.TestCase):
    def test_weighted_ber(self):
        points = [dict(receiver='a',frames=1,total_bits=100,bit_errors=10,exact_frames=0),
                  dict(receiver='a',frames=1,total_bits=10,bit_errors=5,exact_frames=0)]
        row = aggregate(points,['receiver'])[0]
        self.assertEqual(row['payload_ber'],15/110)
        self.assertNotEqual(row['payload_ber'],(.1+.5)/2)

    def test_totals_and_coverage(self):
        points, _ = collect()
        summary = {(r['hydrophone'],r['receiver']):r for r in aggregate(points,['hydrophone','receiver'])}
        for row in summary.values():
            self.assertEqual(row['frames'],9024)
            self.assertEqual(row['total_bits'],47*4*16*sum(BITS.values()))
        for h, errors in enumerate([857567,546477,417467],1):
            self.assertEqual(summary[h,'daria']['bit_errors'],errors)
        for h, errors in enumerate([847118,529869,402605],1):
            self.assertEqual(summary[h,'normalized']['bit_errors'],errors)
        self.assertEqual(summary[1,'full_objective']['bit_errors'],838840)
        self.assertNotIn((2,'full_objective'),summary)
        self.assertNotIn((3,'full_objective'),summary)

    def test_exact_payload_is_distinct_metric(self):
        points, _ = collect()
        totals = aggregate([p for p in points if p['receiver']=='daria'],['hydrophone'])
        self.assertEqual([r['exact_frames'] for r in totals],[4770,5607,6572])

    def test_partial_coverage_is_explicit(self):
        data, provenance = partial_records()
        self.assertEqual(sum(int(r['eligible_frames']) for r in data),406)
        self.assertEqual(sum(int(r['decoded_bits']) for r in data),406*2744)
        self.assertEqual(provenance['results/n2048/h2/partial'],'absent')
        self.assertTrue(any(r['payload_ber']=='' for r in data))


if __name__ == '__main__':
    unittest.main()
