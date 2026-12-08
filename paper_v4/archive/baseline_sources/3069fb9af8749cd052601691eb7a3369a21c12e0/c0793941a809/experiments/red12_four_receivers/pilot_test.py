#!/usr/bin/env python3
"""Independent bit-to-symbol and degree-accounting failures for schema 2."""

import copy
import hashlib
import unittest

from validate import RECEIVERS, validate_pilot_layouts


def index_hash(values):
    return hashlib.sha256(",".join(map(str, values)).encode()).hexdigest()


def fixture():
    permutation = list(range(1, 21))
    bits = [11, 12] + list(range(1, 11)) + list(range(13, 21))
    message_mask, codeword_mask = [1, 1] + [0] * 8, [0] * 10 + [1, 1] + [0] * 8
    code = dict(k=10, n=20, npc=2, code_rate=0.5, parity_shape=[10, 20], generator_shape=[10, 10],
        graph_edges=40, variable_degree_histogram={"2": 20}, check_degree_histogram={"4": 10},
        systematic_permutation=permutation, inverse_systematic_permutation=permutation.copy(),
        systematic_permutation_sha256=index_hash(permutation),
        inverse_systematic_permutation_sha256=index_hash(permutation))
    pilot = dict(placement="before_encoding", bits_per_carrier=2, input_bits=10, coded_bits=20,
        known_input_bits=2, known_coded_bits=2, payload_bits_per_block=8,
        input_pilot_fraction=0.2, coded_pilot_fraction=0.1, known_coded_symbols=1,
        partial_known_coded_symbols=0, outer_comb_symbols=0, filler_symbols=0, null_carriers=6,
        known_message_positions=[1, 2], known_codeword_indices=[11, 12], known_message_bits=[True, False],
        message_mask=message_mask, codeword_mask=codeword_mask,
        message_mask_sha256=hashlib.sha256(bytes(message_mask)).hexdigest(),
        codeword_mask_sha256=hashlib.sha256(bytes(codeword_mask)).hexdigest(),
        bit_indices=bits, bit_indices_shape=[2, 10], bit_indices_sha256=index_hash(bits),
        coded_carriers=list(range(2, 12)), active_carriers=list(range(2, 12)),
        pilot_carriers=[2], known_coded_carriers=[2])
    modem = dict(nc=16, bpc=2, ldpc_k=10, ldpc_n=20, ldpc_npc=2, pilot_ratio=0,
                 pilot_placement="before_encoding", inner_pilot_ratio=0.2)
    return dict(configuration=dict(campaign=dict(pilot_fraction_reference="input_bits", pilot_fraction=0.2),
                                   modem=modem),
        resolved_receivers={name: copy.deepcopy(modem) for name in RECEIVERS},
        ldpc_codes={name: copy.deepcopy(code) for name in RECEIVERS},
        pilot_layouts={name: copy.deepcopy(pilot) for name in RECEIVERS},
        geometry=dict(payload_bits_per_block=8, ldpc_n=20, active_carriers=10, outer_pilots=0,
            known_coded_pilots=1, filler_symbols=0, null_carriers=6, known_input_bits=2, known_coded_bits=2))


class PilotEvidence(unittest.TestCase):
    def test_complete_exact_input_fraction(self):
        validate_pilot_layouts(fixture())

    def test_requested_denominator_must_match_counts(self):
        data = fixture()
        data["configuration"]["campaign"]["pilot_fraction_reference"] = "coded_bits"
        with self.assertRaisesRegex(ValueError, "requested pilot fraction"):
            validate_pilot_layouts(data)

    def test_all_receivers_need_identical_masks(self):
        data = fixture()
        data["pilot_layouts"]["receiver4"]["known_message_positions"] = [2, 3]
        with self.assertRaisesRegex(ValueError, "pilot layouts differ"):
            validate_pilot_layouts(data)

    def test_extra_known_filler_is_rejected(self):
        data = fixture()
        for pilot in data["pilot_layouts"].values():
            pilot["filler_symbols"] = 1
        with self.assertRaisesRegex(ValueError, "extra outer/filler"):
            validate_pilot_layouts(data)

    def test_rehashed_mapping_cannot_duplicate_codeword_bit(self):
        data = fixture()
        for pilot in data["pilot_layouts"].values():
            pilot["bit_indices"][3] = pilot["bit_indices"][2]
            pilot["bit_indices_sha256"] = index_hash(pilot["bit_indices"])
        with self.assertRaisesRegex(ValueError, "codeword permutation"):
            validate_pilot_layouts(data)

    def test_rehashed_known_bits_must_stay_complete_symbols(self):
        data = fixture()
        for pilot in data["pilot_layouts"].values():
            pilot["bit_indices"][1], pilot["bit_indices"][2] = pilot["bit_indices"][2], pilot["bit_indices"][1]
            pilot["bit_indices_sha256"] = index_hash(pilot["bit_indices"])
        with self.assertRaisesRegex(ValueError, "known coded symbols"):
            validate_pilot_layouts(data)

    def test_degree_histogram_must_count_actual_edges(self):
        data = fixture()
        for code in data["ldpc_codes"].values():
            code["check_degree_histogram"] = {"3": 10}
        with self.assertRaisesRegex(ValueError, "degree edges"):
            validate_pilot_layouts(data)

    def test_rehashed_permutation_must_have_correct_inverse(self):
        data = fixture()
        for code in data["ldpc_codes"].values():
            code["inverse_systematic_permutation"][0:2] = [2, 1]
            code["inverse_systematic_permutation_sha256"] = index_hash(code["inverse_systematic_permutation"])
        with self.assertRaisesRegex(ValueError, "inverse permutation"):
            validate_pilot_layouts(data)


if __name__ == "__main__":
    unittest.main()
