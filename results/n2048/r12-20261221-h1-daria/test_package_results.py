#!/usr/bin/env python3
import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('package_results', Path(__file__).with_name('package_results.py'))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class ValidationTests(unittest.TestCase):
    def test_exact_population(self):
        pop = m.population()
        self.assertEqual(len(pop), 9024)
        self.assertEqual(len({x[-1] for x in pop}), 9024)
        self.assertEqual(pop[0][-1], 'p025-snr00-red1-h1-f01')
        self.assertEqual(pop[-1][-1], 'p15-snr30-red4-h1-f47')

    def test_population_cells(self):
        from collections import Counter
        cells = Counter((p, snr, capture) for p, snr, capture, frame, case in m.population())
        self.assertEqual(len(cells), 192)
        self.assertEqual(set(cells.values()), {47})

    def test_aggregation_includes_failed_decodes(self):
        recs = [dict(input_identity=dict(pilot_id='p025', snr_db=0, capture=1),
                     payload_errors=e, payload_bits=10, strict_accepted=False, false_accept=False) for e in (0, 5, 10)]
        result = m.aggregate(recs)[0]
        self.assertEqual(result['payload_errors'], 15)
        self.assertEqual(result['payload_bits'], 30)
        self.assertEqual(result['ber'], .5)
        self.assertFalse(result['complete_cell'])

    def test_pooled_aggregation(self):
        recs = [dict(input_identity=dict(pilot_id='p025', snr_db=0, capture=c),
                     payload_errors=1, payload_bits=10, strict_accepted=True, false_accept=True) for c in range(1,5)]
        result = m.aggregate(recs, True)[0]
        self.assertNotIn('capture', result)
        self.assertEqual(result['false_accepts'], 4)
        self.assertEqual(result['payload_bits'], 40)

    def test_exact_csv_bytes_preserved(self):
        self.assertEqual(m.csv_bytes([dict(a=1, b=2)]), b'a,b\r\n1,2\r\n')
        attributes = Path(__file__).with_name('.gitattributes').read_text()
        self.assertIn('*.csv -text', attributes.splitlines())

    def test_validation_rejects_modified_run_or_receipt(self):
        # Use the actual archived receipt only after a package has been built.
        package = Path(__file__).parent
        if not (package/'evidence.tar.gz').exists():
            self.skipTest('build package first for archived fixture mutation tests')
        import tarfile, tomllib
        with tarfile.open(package/'evidence.tar.gz') as tar:
            def load(name):
                return tar.extractfile(name).read()
            case = m.population()[0][-1]
            data = load(f'daria/cases/{case}.toml')
            rec = tomllib.loads(data.decode())
            marker = tomllib.loads(load(f'daria/completion/{case}.toml').decode())
            reference = tomllib.loads(load('inputs/reference.toml').decode())['cases'][case]
            inp = tomllib.loads(load(f'inputs/cases/{case}.toml').decode())
        m.validate_case(rec, marker, data, reference, inp, m.population()[0], 1)
        for kind in ('run', 'receipt', 'denominator', 'iterations', 'input', 'boolean_index'):
            with self.subTest(kind=kind):
                r, mark = copy.deepcopy(rec), copy.deepcopy(marker)
                if kind == 'run': r['run_sha256'] = '0'*64
                if kind == 'receipt': mark['receipt_sha256'] = '0'*64
                if kind == 'denominator': r['payload_bits'] += 1
                if kind == 'iterations': r['iterations_run'] = 49
                if kind == 'input': r['input_identity']['payload_sha256'] = '0'*64
                if kind == 'boolean_index': r['case_index'] = True
                with self.assertRaises(ValueError):
                    m.validate_case(r, mark, data, reference, inp, m.population()[0], 1)


if __name__ == '__main__':
    unittest.main()
