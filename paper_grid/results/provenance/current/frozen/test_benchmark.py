import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("benchmark", Path(__file__).with_name("benchmark.py"))
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class ComparisonTests(unittest.TestCase):
    def test_time_and_allocation_only_are_ignored(self):
        benchmark.compare_rows({"updates": "50", "decode_seconds": "2", "allocated_bytes": "3"},
                               {"updates": "50", "decode_seconds": "4", "allocated_bytes": "5"})

    def test_decoding_change_rejected(self):
        with self.assertRaises(ValueError):
            benchmark.compare_rows({"bit_errors": "0"}, {"bit_errors": "1"})

    def test_trace_change_rejected(self):
        with self.assertRaises(ValueError):
            benchmark.compare_rows({"trace_sha256": "a"}, {"trace_sha256": "b"})

    def test_schema_change_rejected(self):
        with self.assertRaises(ValueError):
            benchmark.compare_rows({"updates": "50"}, {"iterations": "50"})


if __name__ == "__main__":
    unittest.main()
