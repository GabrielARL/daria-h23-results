import unittest
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import build_plots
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
        directories, _ = build_plots.n2048_directories()
        expected = sum(build_plots.n2048_population(d)['scored']
                       for d in directories.values() if d is not None)
        self.assertEqual(sum(int(r['eligible_frames']) for r in data), expected)
        self.assertIn('experiments/normalized-error-n2048/current.json', provenance)
        for row in data:
            if int(row['decoded_bits']) == 0:
                self.assertEqual(row['payload_ber'], '')


class NativeArtifactTests(unittest.TestCase):
    def fixture(self, name, original, restored):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        directory = Path(temporary.name)
        frames = b'case_id\nfixture\n'
        (directory / 'frames.csv').write_bytes(frames)
        (directory / name).write_bytes(restored)
        (directory / 'completion.json').write_text(json.dumps({'artifact_sha256': {
            'frames.csv': build_plots.sha(frames), name: build_plots.sha(original),
        }}), encoding='utf-8')
        return directory

    def test_known_text_line_endings_match_original_hash(self):
        for name, text in (('diagnostics.json', b'{\n  "count": 1\n}\n'),
                           ('summary.csv', b'name,count\nfixture,1\n'),
                           ('campaign.toml', b'count = 1\n'),
                           ('candidate.jl', b'count = 1\n')):
            crlf = text.replace(b'\n', b'\r\n')
            for original, restored in ((text, crlf), (crlf, text)):
                with self.subTest(name=name, original=original):
                    self.assertEqual(build_plots.native(self.fixture(name, original, restored)),
                                     [{'case_id': 'fixture'}])

    def test_text_content_changes_are_rejected(self):
        directory = self.fixture('diagnostics.json', b'{"count": 1}\n',
                                 b'{"count": 2}\r\n')
        with self.assertRaisesRegex(ValueError, 'Changed native artifact'):
            build_plots.native(directory)

    def test_binary_line_ending_changes_are_rejected(self):
        directory = self.fixture('state.bin', b'\x00\n', b'\x00\r\n')
        with self.assertRaisesRegex(ValueError, 'Changed native artifact'):
            build_plots.native(directory)


class CurrentAttemptTests(unittest.TestCase):
    def setUp(self):
        self.temporary = TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.experiment = self.root / 'experiments/normalized-error-n2048'
        self.experiment.mkdir(parents=True)
        (self.experiment / 'current.json').write_text(
            json.dumps({'active_attempt': 'selected'}), encoding='utf-8')
        root_patch = patch.object(build_plots, 'ROOT', self.root)
        root_patch.start()
        self.addCleanup(root_patch.stop)

    def result_directory(self, attempt='selected', h=1, kind='partial'):
        directory = self.experiment / 'attempts' / attempt / 'results' / f'h{h}' / kind
        directory.mkdir(parents=True, exist_ok=True)
        return directory

    def publish_fixture(self, attempt='selected', h=1, kind='partial'):
        directory = self.result_directory(attempt, h, kind)
        final = kind == 'final'
        frame = dict(case_id=f'fixture-h{h}', pilot_id='p025', hydrophone=h,
                     snr_db=0, ber_eligible='true', decoded_bits=10, bit_errors=1)
        table = [dict(pilot_id='p025', hydrophone=h, snr_db=0, eligible_frames=1,
                      decoded_bits=10, bit_errors=1, payload_ber='0.1'),
                 dict(pilot_id='p025', hydrophone=h, snr_db=2, eligible_frames=0,
                      decoded_bits=0, bit_errors=0, payload_ber='')]
        record_name = 'summary.json' if final else 'snapshot.json'
        record = dict(attempt_id=attempt, expected_cases=1 if final else 2)
        record.update({'atomic_cases': 1, 'scored_payloads': 1} if final else
                      {'atomic_cases_in_snapshot': 1, 'scored_payloads_in_snapshot': 1})
        artifacts = {'frames.csv': build_plots.csv_bytes([frame]),
                     'ber_vs_snr.csv': build_plots.csv_bytes(table),
                     record_name: json.dumps(record).encode()}
        for name, raw in artifacts.items():
            (directory / name).write_bytes(raw)
        completion = json.dumps(dict(attempt_id=attempt,
            artifact_sha256={name: build_plots.sha(raw) for name, raw in artifacts.items()})).encode()
        (directory / 'completion.json').write_bytes(completion)
        pin = 'aggregate_completion_sha256' if final else 'partial_completion_sha256'
        (directory / 'publication.json').write_text(
            json.dumps({'attempt_id': attempt, pin: build_plots.sha(completion)}),
            encoding='utf-8')
        return directory

    def test_current_manifest_excludes_other_attempt_results(self):
        selected = self.publish_fixture()
        self.publish_fixture(attempt='older', h=2, kind='final')
        directories, provenance = build_plots.n2048_directories()
        self.assertEqual(directories[1], selected)
        self.assertIsNone(directories[2])
        self.assertIsNone(directories[3])
        missing = 'experiments/normalized-error-n2048/attempts/selected/results/h2'
        self.assertEqual(provenance[missing], 'absent')

    def test_complete_final_takes_precedence_over_partial(self):
        partial = self.publish_fixture()
        self.result_directory(kind='final')
        self.assertEqual(build_plots.n2048_directories()[0][1], partial)
        final = self.publish_fixture(kind='final')
        self.assertEqual(build_plots.n2048_directories()[0][1], final)
        table, provenance = partial_records()
        self.assertEqual(sum(int(row['eligible_frames']) for row in table), 1)
        self.assertTrue(any(path.endswith('final/summary.json') for path in provenance))
        self.assertFalse(any('/partial/' in path for path in provenance))

    def test_partial_population_and_missing_ber_are_verified(self):
        self.publish_fixture()
        table, provenance = partial_records()
        self.assertEqual(table[1]['payload_ber'], '')
        self.assertTrue(any(path.endswith('partial/snapshot.json') for path in provenance))

    def test_manifest_cannot_escape_attempt_directory(self):
        for value in ('../older', '/tmp/elsewhere', 'x\\y', 'C:other', '', '..', None):
            with self.subTest(value=value):
                (self.experiment / 'current.json').write_text(
                    json.dumps({'active_attempt': value}), encoding='utf-8')
                with self.assertRaisesRegex(ValueError, 'Invalid active'):
                    build_plots.n2048_directories()


if __name__ == '__main__':
    unittest.main()
