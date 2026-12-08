import copy
import unittest

import build_plots as plots


class PlotTests(unittest.TestCase):
    def fixture(self):
        bits = plots.BITS[0]
        matrix = dict(capture=1, hydrophone=1, receivers=list(plots.RECEIVERS),
                      frame_indices=list(range(1, 48)), snr_db=list(plots.SNR), frame_rows=2585)
        manifest = dict(study='n1024r5', scope='full', matrix=matrix, configuration=dict(
            modem=dict(nc=1024, np=384, ldpc_k=7140, ldpc_n=28560, frame_ofdm_symbols=14),
            campaign=dict(payload_bits=bits, frames=47, pilot_fraction_reference='coded_bits',
                          pilot_fraction=700 / 28560)))
        completion = dict(status='complete', acquisition_failures=0, frame_rows=2585, aggregate_rows=55)
        frames, aggregates = [], []
        for snr in plots.SNR:
            for receiver in plots.RECEIVERS:
                for frame in range(1, 48):
                    frames.append(dict(capture='1', hydrophone='1', snr_db=str(snr), frame=str(frame),
                                       receiver=receiver, status='decoded', acquired='true',
                                       payload_bits=str(bits), decoded_bits=str(bits), bit_errors='1',
                                       frame_success='false', **dict.fromkeys(plots.HASH_FIELDS, 'a' * 64)))
                aggregates.append(dict(capture='1', hydrophone='1', snr_db=str(snr), receiver=receiver,
                                       frames='47', decoded_frames='47', decode_errors='0',
                                       total_bits=str(47 * bits), decoded_bits=str(47 * bits), bit_errors='47',
                                       exact_frames='0', decoded_ber=str(1 / bits)))
        return manifest, completion, frames, aggregates

    def validate(self, fixture):
        return plots.validate_job(*fixture, 1, 'p025', 1)

    def test_recomputes_valid_frame_records(self):
        points = self.validate(self.fixture())
        self.assertEqual(len(points), 55)
        self.assertEqual(sum(r['frames'] for r in points), 2585)

    def test_rejects_changed_aggregate(self):
        data = self.fixture()
        data[3][0]['bit_errors'] = '48'
        with self.assertRaisesRegex(ValueError, 'differs from frame'):
            self.validate(data)

    def test_rejects_duplicate_case(self):
        data = self.fixture()
        data[2][1] = copy.deepcopy(data[2][0])
        with self.assertRaisesRegex(ValueError, 'Duplicate frame'):
            self.validate(data)

    def test_rejects_missing_case(self):
        data = self.fixture()
        data[2].pop()
        with self.assertRaisesRegex(ValueError, 'row count'):
            self.validate(data)

    def test_rejects_ineligible_payload(self):
        data = self.fixture()
        data[2][0]['decoded_bits'] = '0'
        with self.assertRaisesRegex(ValueError, 'Incomplete payload'):
            self.validate(data)

    def test_rejects_failed_decode(self):
        data = self.fixture()
        data[2][0]['status'] = 'decode_error'
        with self.assertRaisesRegex(ValueError, 'Unscored frame'):
            self.validate(data)

    def test_rejects_mismatched_receiver_sample(self):
        for field in plots.HASH_FIELDS:
            with self.subTest(field=field):
                data = self.fixture()
                data[2][47][field] = 'b' * 64
                with self.assertRaisesRegex(ValueError, 'sample mismatch'):
                    self.validate(data)

    def test_rejects_wrong_hydrophone(self):
        data = self.fixture()
        data[2][0]['hydrophone'] = '2'
        with self.assertRaisesRegex(ValueError, 'frame identity'):
            self.validate(data)

    def test_rejects_duplicate_aggregate(self):
        data = self.fixture()
        data[3][1] = copy.deepcopy(data[3][0])
        with self.assertRaisesRegex(ValueError, 'Duplicate or unexpected aggregate'):
            self.validate(data)

    def test_ber_is_bit_weighted(self):
        template = dict(hydrophone=1, receiver='standard', frames=47, exact_frames=0, capture=1)
        points = [dict(template, pilot='p025', total_bits=100, bit_errors=50),
                  dict(template, pilot='p05', total_bits=900, bit_errors=9)]
        result = plots.aggregate(points, ('hydrophone', 'receiver'))[0]
        self.assertEqual(result['payload_ber'], 59 / 1000)
        self.assertEqual(result['completed_jobs'], 2)

    def test_zero_errors_stay_zero(self):
        point = dict(hydrophone=1, receiver='standard', frames=47, exact_frames=47,
                     capture=1, pilot='p025', total_bits=100, bit_errors=0)
        result = plots.aggregate([point], ('hydrophone', 'receiver'))
        self.assertEqual(result[0]['payload_ber'], 0.0)
        self.assertTrue(plots.csv_bytes(result).decode().endswith(',0.0\n'))

    def test_nested_archives_and_wrong_job_identity_are_excluded(self):
        path = 'experiments/n1024r5/results/h1/jobs/n1024r5-n1024-p025-red1-h1/completion.json'
        self.assertIsNotNone(plots.JOB.fullmatch(path))
        self.assertIsNone(plots.JOB.fullmatch('bundle.zip.contents/' + path))
        self.assertIsNone(plots.JOB.fullmatch(path.replace('red1-h1', 'red1-h2')))


if __name__ == '__main__':
    unittest.main()
