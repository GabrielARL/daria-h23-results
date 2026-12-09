import unittest
from prepare import jobs


class PlanTests(unittest.TestCase):
    def test_population(self):
        rows = jobs()
        self.assertEqual(len(rows), 108)
        self.assertEqual(len({r["curve_id"] for r in rows}), 108)
        self.assertEqual(sum(r["cases"] for r in rows), 81216)
        self.assertEqual({(r["fft_length"], r["code_rate"]) for r in rows},
                         {(1024, "1/2"), (2048, "1/4"), (2048, "1/2")})
        for row in rows:
            self.assertEqual(row["maximum_updates"], 50)
            self.assertEqual(len(row["frames"]) * len(row["snr_db"]), row["cases"])


if __name__ == "__main__":
    unittest.main()
