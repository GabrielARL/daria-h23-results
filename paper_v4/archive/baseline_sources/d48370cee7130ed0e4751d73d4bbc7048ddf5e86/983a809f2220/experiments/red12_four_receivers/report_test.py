"""Independent denominator cases for bandwidth-normalized measured goodput."""
import unittest

from report import bandwidth_hz, summarize_group


class SpectralMetrics(unittest.TestCase):
    def test_bandwidth_uses_reference_width_not_sample_rate_or_active_bins(self):
        manifest = dict(configuration=dict(modem=dict(bw=0.4), campaign=dict(modem_fs=19200)),
                        geometry=dict(active_carriers=1020))
        self.assertEqual(bandwidth_hz(manifest), 9600)

    def test_unequal_airtime_and_erasures_keep_all_scheduled_denominators(self):
        records = [dict(payload_bits=600, decoded_bits=600, bit_errors=0,
                        frame_success="true", transmit_seconds=1, decode_seconds=50, status="decoded"),
                   dict(payload_bits=300, decoded_bits=300, bit_errors=30,
                        frame_success="false", transmit_seconds=2, decode_seconds=1, status="decoded"),
                   dict(payload_bits=300, decoded_bits=0, bit_errors="",
                        frame_success="false", transmit_seconds=3, decode_seconds=2, status="decode_error")]
        result = summarize_group(records, 9600)
        self.assertEqual(result["total_bits"], 1200)
        self.assertEqual(result["decoded_bits"], 900)
        self.assertEqual(result["decode_errors"], 1)
        self.assertAlmostEqual(result["decoded_ber"], 30/900)
        self.assertEqual(result["payload_goodput_bps"], 100)
        self.assertAlmostEqual(result["payload_goodput_bps_per_hz"], 100/9600)
        self.assertEqual(result["configured_rate_bps"], 200)
        self.assertAlmostEqual(result["configured_rate_bps_per_hz"], 200/9600)
        self.assertAlmostEqual(result["psr"], 1/3)

    def test_invalid_bandwidth(self):
        for value in (0, -1, True, float("nan"), "0.4"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                bandwidth_hz(dict(configuration=dict(modem=dict(bw=value))))


if __name__ == "__main__":
    unittest.main()
