#!/usr/bin/env python3
"""Check two-LFM pilot geometry for the launched configurations."""
from pathlib import Path
import unittest
try:
    import tomllib
except ImportError:  # pragma: no cover on Python 3.11+
    import tomli as tomllib

CONFIG_DIR = Path(__file__).with_name("configs")
SNRS = list(range(0, 31, 2))
N1536_SNRS = [10, 20]
SPECS = {
    "n1024-p025": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=250,
                        fraction=25/1020, inner=5/51, pilots_per_symbol=25,
                        payload=2284, snrs=SNRS),
    "n1024-p05": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=510,
                       fraction=0.05, inner=0.2, pilots_per_symbol=51,
                       payload=2024, snrs=SNRS),
    "n1024-p075": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=760,
                        fraction=76/1020, inner=76/255, pilots_per_symbol=76,
                        payload=1774, snrs=SNRS),
    "n1024-p12": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=1220,
                       fraction=122/1020, inner=122/255, pilots_per_symbol=122,
                       payload=1314, snrs=SNRS),
    "n1024-p15": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=1530,
                       fraction=0.15, inner=0.6, pilots_per_symbol=153,
                       payload=1004, snrs=SNRS),
    "n1024-p20": dict(nc=1024, np=512, symbols=5, n=10200, k=2550, known=2040,
                       fraction=0.2, inner=0.8, pilots_per_symbol=204,
                       payload=494, snrs=SNRS),
    "n2048-p025": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=300,
                        fraction=25/1020, inner=5/51, pilots_per_symbol=50,
                        payload=2744, snrs=SNRS),
    "n2048-p05": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=612,
                       fraction=0.05, inner=0.2, pilots_per_symbol=102,
                       payload=2432, snrs=SNRS),
    "n2048-p075": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=912,
                        fraction=76/1020, inner=76/255, pilots_per_symbol=152,
                        payload=2132, snrs=SNRS),
    "n2048-p12": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=1464,
                       fraction=122/1020, inner=122/255, pilots_per_symbol=244,
                       payload=1580, snrs=SNRS),
    "n2048-p15": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=1836,
                       fraction=0.15, inner=0.6, pilots_per_symbol=306,
                       payload=1208, snrs=SNRS),
    "n2048-p20": dict(nc=2048, np=512, symbols=3, n=12240, k=3060, known=2448,
                       fraction=0.2, inner=0.8, pilots_per_symbol=408,
                       payload=596, snrs=SNRS),
}

for prefix, k in (("n1536", 3060), ("n1536-r05", 6120)):
    for suffix, pilots_per_symbol in (
        ("p025", 38), ("p05", 77), ("p075", 114),
        ("p12", 183), ("p15", 230), ("p20", 306),
    ):
        known = pilots_per_symbol * 4 * 2
        SPECS[f"{prefix}-{suffix}"] = dict(
            nc=1536, np=384, symbols=4, n=12240, k=k, known=known,
            fraction=known/12240, inner=known/k,
            pilots_per_symbol=pilots_per_symbol, payload=k-known-16,
            snrs=N1536_SNRS,
        )


class TwoLFMConfigGeometryTests(unittest.TestCase):
    def test_configs_have_complete_before_encoding_qpsk_pilots(self):
        for name, expected in SPECS.items():
            with self.subTest(configuration=name):
                config = tomllib.loads((CONFIG_DIR/f"{name}.toml").read_text())
                campaign, modem = config["campaign"], config["modem"]
                self.assertEqual(config["receiver_schema_version"], 2)
                self.assertEqual(modem["jade_ici_half_width"], 1)
                self.assertFalse(any(key.startswith("joint_") for key in modem))
                self.assertEqual(campaign["configuration_status"], "experiment")
                self.assertEqual(campaign["noise"], "awgn")
                self.assertEqual(campaign["frames"], 47)
                self.assertEqual(campaign["snr_db"], expected["snrs"])
                self.assertEqual(campaign["timing"], "known_frame_start")
                self.assertEqual(campaign["pilot_fraction_reference"], "coded_bits")
                self.assertAlmostEqual(campaign["pilot_fraction"], expected["fraction"])
                self.assertEqual(campaign["payload_bits"], expected["payload"])
                self.assertEqual(modem["nc"], expected["nc"])
                self.assertEqual(modem["np"], expected["np"])
                self.assertEqual(modem["bpc"], 2)
                self.assertEqual(modem["ldpc_n"], expected["n"])
                self.assertEqual(modem["ldpc_k"], expected["k"])
                self.assertEqual(modem["frame_ofdm_symbols"], expected["symbols"])
                self.assertEqual(modem["pilot_placement"], "before_encoding")
                self.assertEqual(modem["pilot_ratio"], 0.0)
                self.assertEqual(modem["partial_fft_combiner"], "anchored")
                self.assertAlmostEqual(modem["inner_pilot_ratio"], expected["inner"])
                known = round(modem["ldpc_n"] * campaign["pilot_fraction"])
                self.assertEqual(known, expected["known"])
                self.assertEqual(known % (modem["frame_ofdm_symbols"] * modem["bpc"]), 0)
                self.assertEqual(known // (modem["frame_ofdm_symbols"] * modem["bpc"]),
                                 expected["pilots_per_symbol"])
                self.assertEqual(modem["ldpc_k"] - known - modem["frame_crc_bits"],
                                 campaign["payload_bits"])
                self.assertAlmostEqual(known / modem["ldpc_k"], modem["inner_pilot_ratio"])
                self.assertAlmostEqual(known / modem["ldpc_n"], campaign["pilot_fraction"])


if __name__ == "__main__":
    unittest.main()
