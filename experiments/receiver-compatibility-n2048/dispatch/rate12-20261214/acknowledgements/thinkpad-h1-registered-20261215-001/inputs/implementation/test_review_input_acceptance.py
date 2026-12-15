import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('review_acceptance_under_test', HERE / 'review_input_acceptance.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class ReviewedAcceptanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.h1, cls.h2 = {}, {}
        for case in m.population():
            p, _, cap, _, frame = case.split('-')
            value = dict(payload_sha256='1' * 64, payload_seed=4 + 100000 * int(cap[3:]) + int(frame[1:]),
                         payload_bits=m.BITS[p], configuration='n2048-r05-' + p,
                         configuration_sha256='2' * 64, graph_sha256='3' * 64, transmitted_sha256='4' * 64)
            cls.h1[case] = value
            cls.h2[case.replace('-h1-', '-h2-')] = dict(value, transmitted_sha256='5' * 64)

    def test_all_logical_fields_pass_with_tx_differences_recorded(self):
        proof = m.compare_logical(self.h1, self.h2)
        self.assertEqual(proof['transmitted_hash_different_cases'], 9024)
        self.assertEqual(proof['transmitted_hash_equal_cases'], 0)
        self.assertEqual(len(proof['comparisons']), 9024)
        self.assertEqual(proof['difference_cause'], 'not_established')
        self.assertFalse(proof['cross_host_transmitted_waveform_equivalence_claimed'])

    def test_tx_equal_cases_are_counted_not_assumed(self):
        other = dict(self.h2)
        first = m.population(2)[0]
        other[first] = dict(other[first], transmitted_sha256='4' * 64)
        proof = m.compare_logical(self.h1, other)
        self.assertEqual(proof['transmitted_hash_equal_cases'], 1)
        self.assertEqual(proof['transmitted_hash_different_cases'], 9023)

    def test_each_logical_field_mismatch_is_rejected(self):
        for key in m.LOGICAL_FIELDS:
            with self.subTest(field=key):
                other = dict(self.h2)
                case = m.population(2)[2345]
                other[case] = dict(other[case], **{key: 'CHANGED'})
                with self.assertRaisesRegex(RuntimeError, 'logical identity differs'):
                    m.compare_logical(self.h1, other)

    def test_incomplete_population_is_rejected(self):
        other = dict(self.h2)
        other.pop(next(iter(other)))
        with self.assertRaisesRegex(RuntimeError, 'population differs'):
            m.compare_logical(self.h1, other)

    def test_wrong_payload_seed_even_if_both_hosts_match_is_rejected(self):
        a, b = dict(self.h1), dict(self.h2)
        ca, cb = m.population()[0], m.population(2)[0]
        a[ca], b[cb] = dict(a[ca], payload_seed=99), dict(b[cb], payload_seed=99)
        with self.assertRaisesRegex(RuntimeError, 'dimensions/seeds differ'):
            m.compare_logical(a, b)

    def failure_fixture(self, root, error=None):
        (root / 'input-failure.json').write_text(json.dumps(dict(status='failed', error=m.EXPECTED_ERROR if error is None else error,
                                                                retry_automatic=False, preserved_outputs=True)))
        (root / 'input-time.txt').write_text('\tExit status: 0\n')

    def test_exact_failure_is_preserved_and_admitted(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.failure_fixture(root)
            before = (root / 'input-failure.json').read_bytes()
            m.original_failure(root)
            self.assertEqual((root / 'input-failure.json').read_bytes(), before)
            self.assertFalse((root / 'input-terminal.json').exists())

    def test_other_failure_is_never_excused(self):
        for error in ['ValueError(\'Independent physical-input verification failed\')', 'ValueError(\'Input producer failed\')']:
            with self.subTest(error=error), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                self.failure_fixture(root, error)
                with self.assertRaisesRegex(RuntimeError, 'Only the exact'):
                    m.original_failure(root)

    def test_nonzero_producer_exit_is_never_excused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.failure_fixture(root)
            (root / 'input-time.txt').write_text('\tExit status: 1\n')
            with self.assertRaisesRegex(RuntimeError, 'did not exit successfully'):
                m.original_failure(root)

    def test_live_service_is_rejected(self):
        result = 'ActiveState=active\nSubState=running\nResult=success\nMainPID=123\nExecMainStatus=0\nExecStart=unimportant\n'
        with patch.object(m.subprocess, 'check_output', return_value=result), self.assertRaisesRegex(RuntimeError, 'still active'):
            m.service_evidence(HERE, 'test.service')

    def test_different_service_is_rejected(self):
        result = 'ActiveState=failed\nSubState=failed\nResult=exit-code\nMainPID=0\nExecMainStatus=1\nExecStart=other\n'
        with patch.object(m.subprocess, 'check_output', return_value=result), self.assertRaisesRegex(RuntimeError, 'originally registered'):
            m.service_evidence(HERE, 'test.service')

    def test_no_generation_or_receiver_execution_api(self):
        source = (HERE / 'review_input_acceptance.py').read_text()
        self.assertNotIn('receiver_worker.jl', source)
        self.assertNotIn('subprocess.Popen', source)
        self.assertNotIn("'generate'", source)


if __name__ == '__main__':
    unittest.main()
