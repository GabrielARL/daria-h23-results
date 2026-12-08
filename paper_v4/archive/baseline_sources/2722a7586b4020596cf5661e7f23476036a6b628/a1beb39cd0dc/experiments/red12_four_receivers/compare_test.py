#!/usr/bin/env python3
"""Independent checks for weighted pooling and comparable two-N campaigns."""

import unittest

from compare import check_comparison, pool_rows


def manifest(nfft):
    return dict(scope="full", configuration_sha256=str(nfft),
        configuration=dict(campaign=dict(noise="awgn", seed=4, frames=32,
            snr_db=list(range(0, 13, 2)), modem_fs=9600, modem_fc=25000, payload_bits=nfft // 2),
            modem=dict(nc=nfft, np=512, bpc=2, ldpc_k=nfft, ldpc_n=2*nfft,
                ldpc_npc=10, partial_fft_parts=4, pilot_placement="before_encoding")),
        matrix=dict(captures=[1, 2, 3, 4], hydrophones=[1, 2, 3], frames=32,
            snr_db=list(range(0, 13, 2)), receivers=["standard", "partial_fft", "receiver3", "receiver4"]),
        source=dict(files=[dict(archive="source/JunaCore/src/Juna.jl", sha256="a" * 64)]),
        inputs=[dict(capture=i, sha256=str(i) * 64) for i in range(1, 5)])


class TwoNComparison(unittest.TestCase):
    def test_distinct_payload_sizes_are_expected(self):
        check_comparison(manifest(1024), manifest(2048))

    def test_changed_receiver_source_is_not_a_geometry_comparison(self):
        second = manifest(2048)
        second["source"]["files"][0]["sha256"] = "b" * 64
        with self.assertRaisesRegex(ValueError, "source"):
            check_comparison(manifest(1024), second)

    def test_extra_parameter_change_is_visible(self):
        second = manifest(2048)
        second["configuration"]["modem"]["partial_fft_parts"] = 8
        with self.assertRaisesRegex(ValueError, "shared modem"):
            check_comparison(manifest(1024), second)

    def test_changed_pilot_denominator_cannot_be_hidden(self):
        first, second = manifest(1024), manifest(2048)
        first["configuration"]["campaign"]["pilot_fraction_reference"] = "input_bits"
        second["configuration"]["campaign"]["pilot_fraction_reference"] = "coded_bits"
        with self.assertRaisesRegex(ValueError, "campaign"):
            check_comparison(first, second)

    def test_smoke_is_not_full_experiment_evidence(self):
        first = manifest(1024)
        first["scope"] = "smoke"
        with self.assertRaisesRegex(ValueError, "full"):
            check_comparison(first, manifest(2048))

    def test_changed_code_rate_cannot_hide_in_dimensions(self):
        second = manifest(2048)
        second["configuration"]["modem"]["ldpc_k"] = 1024
        with self.assertRaisesRegex(ValueError, "code rate"):
            check_comparison(manifest(1024), second)

    def test_runtime_environment_changes_are_not_hidden(self):
        first, second = manifest(1024), manifest(2048)
        for data in (first, second):
            data["environment"] = dict(julia="1.12.6", machine="test", threads=1, files=[])
        second["environment"]["julia"] = "1.10.10"
        with self.assertRaisesRegex(ValueError, "environment"):
            check_comparison(first, second)

    def test_pooling_uses_bit_and_time_denominators(self):
        rows = [dict(payload_bits="10", decoded_bits="10", bit_errors="1",
                    frame_success="false", status="decoded", transmit_seconds="1", decode_seconds="0.1"),
                dict(payload_bits="30", decoded_bits="30", bit_errors="0",
                    frame_success="true", status="decoded", transmit_seconds="2", decode_seconds="0.3"),
                dict(payload_bits="20", decoded_bits="0", bit_errors="",
                    frame_success="false", status="decode_error", transmit_seconds="1", decode_seconds="0.2")]
        pooled = pool_rows(rows)
        self.assertEqual(pooled["decoded_ber"], 1 / 40)
        self.assertEqual(pooled["ber_lower"], 1 / 60)
        self.assertEqual(pooled["ber_upper"], 21 / 60)
        self.assertEqual(pooled["psr"], 1 / 3)
        self.assertEqual(pooled["payload_goodput_bps"], 30 / 4)
        self.assertEqual(pooled["decode_seconds_median"], 0.2)


if __name__ == "__main__":
    unittest.main()
