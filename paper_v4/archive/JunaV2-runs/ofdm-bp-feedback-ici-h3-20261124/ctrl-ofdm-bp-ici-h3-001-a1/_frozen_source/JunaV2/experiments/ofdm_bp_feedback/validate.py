#!/usr/bin/env python3
"""Validate one CTRL-OFDM-BP-CE-001-R2 paired experiment package."""

import csv
import hashlib
import json
import math
import statistics
import struct
import sys
from collections import defaultdict
from pathlib import Path


ATTEMPT_ID = "CTRL-OFDM-BP-CE-001-R2"
RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback")
HASH_COLUMNS = (
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
FROZEN_FRONTEND_SHA256 = "d0a6ab51affe5c35731eeffc2a32dab46436f36597d94c9c1ab0f60d6d15d522"
BASE_CONFIGURATION_SHA256 = "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba"
PORTABILITY_PROBE_LINUX_SHA256 = "8cb4985bf9fb9559c3cc91d422e9544903f2fbfc909fc597bc99541b25ff5f0a"
PORTABILITY_PROBE_WINDOWS_SHA256 = "c5e3474775f60a8ecf4afaa90049bb385e6be29ed81495b2118e6db9695d9701"
REFERENCE_POWER_MAX_ULP = 2
BASE_SOURCE_COMMIT = "623428a3a9e0437c7e3db04f1ab3a27f34660aaf"
CORE_IMPLEMENTATION_SHA256 = "6f19ff9b810bb80e587c3e0b67dce9e303bbcf1cafa2aa9fe36a3439fa42efb4"
HISTORICAL_BASELINE_SHA256 = "c8e8918a7859d028963949937725094eca13d1def7b81e1d9765e57610d93337"
RED1_SHA256 = "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
HISTORICAL_GENERATOR_SHA256 = "2128f35b71453e87c10dca73b6cdb4617c60863b3679eda6b9267733dd3941ac"
HISTORICAL_PARITY_SHA256 = "0cc00137e77c1ec49a0326128a0c1fa80ad711b5554c185f4ea0415c69ab69de"
SYSTEMATIC_PERMUTATION_SHA256 = "bc55aa9410c582b60fbeee8d053e61a33f7349c316f985860b74058395773622"
INVERSE_SYSTEMATIC_PERMUTATION_SHA256 = (
    "b8bdcbfdb4e42bd001b7338cb933b23c23319bc113e7d17f2937921a12f379e3"
)
PILOT_BIT_INDICES_SHA256 = "157cdb7f82e6713ce40f8848dbc5d6b3c3b646ec685685e710451341cfa6fcbd"
PILOT_CODEWORD_MASK_SHA256 = "a7b685ec2ea971e08289977b6d67396a2f8c133b4e1d25ea76e2985d0621f7a7"
PILOT_MESSAGE_MASK_SHA256 = "9a14dcc1104faef3e20d64a5246848e0674395057c91cf95fabe1f54810cd2be"
FROZEN_SNAPSHOT_STARTS = (
    1, 99, 196, 294, 391, 489, 586, 684, 781, 879, 976, 1074, 1172, 1269,
    1367, 1464, 1562, 1659, 1757, 1854, 1952, 2049, 2147, 2244, 2342, 2440,
    2537, 2635, 2732, 2830, 2927, 3025, 3122, 3220, 3317, 3415, 3513, 3610,
    3708, 3805, 3903, 4000, 4098, 4195, 4293, 4390, 4488,
)
EXPECTED_FEEDBACK_PARAMETERS = {
    "anchor_weight": 1.0,
    "bp_iterations": 8,
    "channel_damping": 0.5,
    "data_weight_caps": {"1": 0.25, "2": 0.5, "3": 1.0},
    "extrinsic_clip": 20.0,
    "extrinsic_damping": 0.5,
    "feedback_updates": 3,
    "smoothing_radius": 16,
}
EXPECTED_EXPERIMENT_ARCHIVES = {
    "source/ofdm_bp_feedback/run.jl",
    "source/ofdm_bp_feedback/frozen_frontend_d48370c.jl",
    "source/ofdm_bp_feedback/compare.py",
    "source/ofdm_bp_feedback/validate.py",
    "source/ofdm_bp_feedback/Project.toml",
    "source/ofdm_bp_feedback/README.md",
    "source/ofdm_bp_feedback/experiment_card.md",
    "source/JunaTest/test/ofdm_bp_feedback.jl",
    "source/JunaTest/test/suites.toml",
}


def positive_float_ulp_distance(a, b):
    x, y = float(a), float(b)
    if not (math.isfinite(x) and math.isfinite(y) and x >= 0 and y >= 0):
        raise ValueError("ULP comparison requires finite nonnegative values")
    xi = struct.unpack(">Q", struct.pack(">d", x))[0]
    yi = struct.unpack(">Q", struct.pack(">d", y))[0]
    return abs(xi - yi)


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def sha256_text(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def index_vector_sha256(values):
    return sha256_text(",".join(str(int(value)) for value in values))


def mask_sha256(values):
    return hashlib.sha256(bytes(int(value) for value in values)).hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, value):
    path = Path(path)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(path)


def read_csv(path):
    with Path(path).open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def as_bool(value):
    text = str(value).strip().lower()
    if text not in ("true", "false"):
        raise ValueError(f"expected Boolean CSV value, got {value!r}")
    return text == "true"


def finite_float(value, name):
    result = float(value)
    if not math.isfinite(result):
        raise ValueError(f"{name} must be finite")
    return result


def expected_receiver_summary(frame_rows, receiver):
    selected = [row for row in frame_rows if row["receiver"] == receiver]
    groups = defaultdict(list)
    for row in selected:
        groups[float(row["snr_db"])].append(row)
    per_snr = []
    for snr, group in sorted(groups.items()):
        decoded_bits = sum(int(row["decoded_bits"]) for row in group)
        bit_errors = sum(int(row["bit_errors"]) for row in group)
        exact_frames = sum(as_bool(row["frame_success"]) for row in group)
        per_snr.append({
            "snr_db": snr,
            "frames": len(group),
            "decoded_bits": decoded_bits,
            "bit_errors": bit_errors,
            "payload_ber": bit_errors / decoded_bits,
            "exact_frames": exact_frames,
            "payload_success_ratio": exact_frames / len(group),
            "decode_seconds_mean": (
                sum(float(row["decode_seconds"]) for row in group) / len(group)
            ),
        })
    return {
        "total_frames": sum(row["frames"] for row in per_snr),
        "total_decoded_bits": sum(row["decoded_bits"] for row in per_snr),
        "total_bit_errors": sum(row["bit_errors"] for row in per_snr),
        "total_exact_frames": sum(row["exact_frames"] for row in per_snr),
        "per_snr": per_snr,
    }


def expected_paired_delta(rows, candidate_error, candidate_exact, baseline_error, baseline_exact):
    candidate_errors = sum(int(row[candidate_error]) for row in rows)
    baseline_errors = sum(int(row[baseline_error]) for row in rows)
    candidate_exact_count = sum(as_bool(row[candidate_exact]) for row in rows)
    baseline_exact_count = sum(as_bool(row[baseline_exact]) for row in rows)
    wins = sum(int(row[candidate_error]) < int(row[baseline_error]) for row in rows)
    ties = sum(int(row[candidate_error]) == int(row[baseline_error]) for row in rows)
    exact_gained = sum(
        as_bool(row[candidate_exact]) and not as_bool(row[baseline_exact]) for row in rows
    )
    exact_lost = sum(
        as_bool(row[baseline_exact]) and not as_bool(row[candidate_exact]) for row in rows
    )
    return {
        "frames": len(rows),
        "candidate_bit_errors": candidate_errors,
        "baseline_bit_errors": baseline_errors,
        "bit_error_delta_candidate_minus_baseline": candidate_errors - baseline_errors,
        "relative_bit_error_reduction": (
            (baseline_errors - candidate_errors) / baseline_errors if baseline_errors else None
        ),
        "frame_error_count_wins": wins,
        "frame_error_count_ties": ties,
        "frame_error_count_losses": len(rows) - wins - ties,
        "candidate_exact_frames": candidate_exact_count,
        "baseline_exact_frames": baseline_exact_count,
        "exact_frame_delta_candidate_minus_baseline": (
            candidate_exact_count - baseline_exact_count
        ),
        "exact_frames_gained": exact_gained,
        "exact_frames_lost": exact_lost,
    }


def expected_grouped_paired(rows):
    groups = defaultdict(list)
    for row in rows:
        groups[float(row["snr_db"])].append(row)
    result = []
    for snr, group in sorted(groups.items()):
        result.append({
            "snr_db": snr,
            "feedback_vs_standard_bp8": expected_paired_delta(
                group,
                "ofdm_bp_feedback_bit_errors",
                "ofdm_bp_feedback_exact",
                "standard_bit_errors",
                "standard_exact",
            ),
            "feedback_vs_standard_bp32": expected_paired_delta(
                group,
                "ofdm_bp_feedback_bit_errors",
                "ofdm_bp_feedback_exact",
                "standard_bp32_bit_errors",
                "standard_bp32_exact",
            ),
            "terminal_raw_vs_standard_bp8": expected_paired_delta(
                group,
                "feedback_raw_bit_errors",
                "feedback_raw_exact",
                "standard_bit_errors",
                "standard_exact",
            ),
        })
    return result


def acceptance_summary(rows, prefix):
    syndromes = [int(row[f"{prefix}_decoder_syndrome"]) for row in rows]
    return {
        "frames": len(rows),
        "syndrome_sum": sum(syndromes),
        "syndrome_zero_frames": sum(value == 0 for value in syndromes),
        "nonzero_syndrome_frames": sum(value != 0 for value in syndromes),
        "decoder_valid_frames": sum(as_bool(row[f"{prefix}_decoder_valid"]) for row in rows),
        "fixed_known_coordinate_valid_frames": sum(
            as_bool(row[f"{prefix}_fixed_known_coordinate_valid"]) for row in rows
        ),
        "crc_valid_frames": sum(as_bool(row[f"{prefix}_crc_valid"]) for row in rows),
        "strict_frames": sum(as_bool(row[f"{prefix}_strict"]) for row in rows),
    }


def expected_benefit_gate(rows):
    counts = {
        "guarded_bit_errors": sum(int(row["ofdm_bp_feedback_bit_errors"]) for row in rows),
        "standard_bp8_bit_errors": sum(int(row["standard_bit_errors"]) for row in rows),
        "standard_bp32_bit_errors": sum(int(row["standard_bp32_bit_errors"]) for row in rows),
        "guarded_exact_frames": sum(as_bool(row["ofdm_bp_feedback_exact"]) for row in rows),
        "standard_bp8_exact_frames": sum(as_bool(row["standard_exact"]) for row in rows),
        "standard_bp32_exact_frames": sum(as_bool(row["standard_bp32_exact"]) for row in rows),
        "later_strict_acceptance_frames": sum(
            int(row["feedback_guarded_round"]) > 0
            and as_bool(row["feedback_guarded_strict"])
            for row in rows
        ),
    }
    criteria = {
        "guarded_errors_below_standard_bp8": (
            counts["guarded_bit_errors"] < counts["standard_bp8_bit_errors"]
        ),
        "guarded_errors_below_standard_bp32": (
            counts["guarded_bit_errors"] < counts["standard_bp32_bit_errors"]
        ),
        "guarded_exact_at_least_standard_bp8": (
            counts["guarded_exact_frames"] >= counts["standard_bp8_exact_frames"]
        ),
        "guarded_exact_at_least_standard_bp32": (
            counts["guarded_exact_frames"] >= counts["standard_bp32_exact_frames"]
        ),
        "has_later_strict_acceptance": counts["later_strict_acceptance_frames"] >= 1,
    }
    return {
        "pass": all(criteria.values()),
        "criteria": criteria,
        "counts": counts,
        "failure_is_valid_terminal_result": True,
    }


class Validator:
    def __init__(self, output):
        self.output = Path(output)
        self.errors = []
        self.warnings = []
        self.checks = 0
        runtime_source = Path(__file__).resolve()
        self.validator_provenance = {
            "runtime_path": str(runtime_source),
            "runtime_sha256": sha256(runtime_source),
        }
        self.realized_sample_snr_db = None

    def require(self, condition, message):
        self.checks += 1
        if not condition:
            self.errors.append(message)

    def warn(self, message):
        if message not in self.warnings:
            self.warnings.append(message)

    def require_close(self, actual, expected, message, rel_tol=1e-12, abs_tol=1e-15):
        try:
            matches = math.isclose(
                finite_float(actual, message),
                finite_float(expected, message),
                rel_tol=rel_tol,
                abs_tol=abs_tol,
            )
        except (TypeError, ValueError):
            matches = False
        self.require(matches, message)

    def require_nested_close(self, actual, expected, context):
        if isinstance(expected, dict):
            self.require(isinstance(actual, dict), f"{context} is not an object")
            if not isinstance(actual, dict):
                return
            self.require(set(actual) == set(expected), f"{context} fields differ")
            for key in expected:
                if key in actual:
                    self.require_nested_close(actual[key], expected[key], f"{context}.{key}")
        elif isinstance(expected, list):
            self.require(isinstance(actual, list), f"{context} is not a list")
            if not isinstance(actual, list):
                return
            self.require(len(actual) == len(expected), f"{context} length differs")
            for index, value in enumerate(expected):
                if index < len(actual):
                    self.require_nested_close(actual[index], value, f"{context}[{index}]")
        elif isinstance(expected, float):
            self.require_close(actual, expected, f"{context} differs")
        else:
            self.require(actual == expected, f"{context} differs")

    def require_file(self, relative):
        path = self.output / relative
        self.require(path.is_file(), f"missing file: {relative}")
        return path

    def validate(self):
        manifest_path = self.require_file("manifest.json")
        completion_path = self.require_file("completion.json")
        frames_path = self.require_file("frames.csv")
        paired_path = self.require_file("paired.csv")
        aggregate_path = self.require_file("aggregate.csv")
        comparison_path = self.require_file("comparison.json")
        sums_path = self.require_file("SHA256SUMS")
        input_gate_path = self.require_file("input_gate.json")
        standard_gate_path = self.require_file("standard_reference_gate.json")
        reference_path = self.require_file("reference/historical_frames.csv")
        if self.errors:
            return self.result()

        manifest = read_json(manifest_path)
        completion = read_json(completion_path)
        frames = read_csv(frames_path)
        paired = read_csv(paired_path)
        aggregates = read_csv(aggregate_path)
        comparison = read_json(comparison_path)
        input_gate = read_json(input_gate_path)
        standard_gate = read_json(standard_gate_path)

        sum_entries = {}
        for line in sums_path.read_text(encoding="utf-8").splitlines():
            pieces = line.split("  ", 1)
            self.require(len(pieces) == 2, f"malformed SHA256SUMS line: {line!r}")
            if len(pieces) != 2:
                continue
            digest, relative = pieces
            self.require(relative not in sum_entries, f"duplicate SHA256SUMS entry: {relative}")
            sum_entries[relative] = digest

        self.require(manifest.get("attempt_id") == ATTEMPT_ID, "wrong manifest attempt ID")
        self.require(manifest.get("study") == "ofdm_bp_feedback", "wrong manifest study")
        self.require(manifest.get("configuration_sha256") == BASE_CONFIGURATION_SHA256,
                     "wrong base configuration hash")
        self.require(manifest.get("frozen_frontend", {}).get("sha256") == FROZEN_FRONTEND_SHA256,
                     "wrong frozen frontend hash")
        snr_definition = manifest.get("snr_definition", {})
        snr_quantity = snr_definition.get("quantity")
        self.require(snr_quantity in ("sample SNR", "nominal sample SNR")
                     and snr_definition.get("eb_n0") is False,
                     "manifest does not identify nominal sample SNR as distinct from Eb/N0")
        if snr_quantity == "sample SNR":
            self.warn(
                "legacy manifest wording: snr_definition.quantity='sample SNR'; "
                "future packages should use 'nominal sample SNR'"
            )
        self.require(snr_definition.get("numerator") ==
                     "mean squared magnitude of the replayed clean samples",
                     "manifest SNR numerator differs")
        legacy_denominator = "mean squared magnitude of the scaled added-AWGN samples"
        nominal_denominator = "target added-AWGN mean power before finite-draw fluctuation"
        expected_denominator = (
            legacy_denominator if snr_quantity == "sample SNR" else nominal_denominator
        )
        self.require(snr_definition.get("denominator") == expected_denominator,
                     "manifest SNR denominator differs")
        if snr_quantity == "nominal sample SNR":
            self.require(snr_definition.get("realized_noise_power_recorded") is True,
                         "nominal-SNR manifest omits realized-noise-power evidence")

        source = manifest.get("source", {})
        self.require(source.get("commit") == BASE_SOURCE_COMMIT, "wrong base source commit")
        source_entries = source.get("files", [])
        self.require(isinstance(source_entries, list) and source_entries,
                     "manifest source archive list is empty")
        source_archives = {}
        if isinstance(source_entries, list):
            for entry in source_entries:
                archive = entry.get("archive") if isinstance(entry, dict) else None
                self.require(isinstance(archive, str) and archive.startswith("source/"),
                             "manifest source archive path differs")
                if not isinstance(archive, str):
                    continue
                self.require(archive not in source_archives,
                             f"duplicate manifest source archive: {archive}")
                source_archives[archive] = entry
                archived_path = self.output / archive
                self.require(archived_path.is_file(), f"missing manifest source archive: {archive}")
                if archived_path.is_file():
                    self.require(sha256(archived_path) == entry.get("sha256"),
                                 f"manifest source archive hash differs: {archive}")
                self.require(sum_entries.get(archive) == entry.get("sha256"),
                             f"SHA256SUMS/source manifest mismatch: {archive}")
        core_archive = "source/JunaCore/src/juna/ofdm_bp_feedback.jl"
        self.require(core_archive in source_archives, "manifest omits feedback core source")
        if core_archive in source_archives:
            self.require(source_archives[core_archive].get("sha256") ==
                         CORE_IMPLEMENTATION_SHA256,
                         "feedback core implementation hash differs")

        experiment_entries = manifest.get("experiment_source", [])
        self.require(isinstance(experiment_entries, list) and experiment_entries,
                     "manifest experiment-source archive list is empty")
        experiment_archives = {}
        if isinstance(experiment_entries, list):
            for entry in experiment_entries:
                archive = entry.get("archive") if isinstance(entry, dict) else None
                self.require(isinstance(archive, str) and archive.startswith("source/"),
                             "manifest experiment-source archive path differs")
                if not isinstance(archive, str):
                    continue
                self.require(archive not in experiment_archives,
                             f"duplicate experiment-source archive: {archive}")
                experiment_archives[archive] = entry
                archived_path = self.output / archive
                self.require(archived_path.is_file(),
                             f"missing experiment-source archive: {archive}")
                if archived_path.is_file():
                    self.require(sha256(archived_path) == entry.get("sha256"),
                                 f"experiment-source archive hash differs: {archive}")
                self.require(sum_entries.get(archive) == entry.get("sha256"),
                             f"SHA256SUMS/experiment-source manifest mismatch: {archive}")
        self.require(set(experiment_archives) == EXPECTED_EXPERIMENT_ARCHIVES,
                     "experiment-source archive set differs")
        archived_validator = experiment_archives.get("source/ofdm_bp_feedback/validate.py")
        if isinstance(archived_validator, dict):
            archived_validator_path = self.output / archived_validator["archive"]
            archived_validator_sha = sha256(archived_validator_path)
            self.validator_provenance.update({
                "archived_path": archived_validator["archive"],
                "archived_manifest_sha256": archived_validator.get("sha256"),
                "archived_sha256": archived_validator_sha,
                "runtime_matches_archive": (
                    self.validator_provenance["runtime_sha256"] == archived_validator_sha
                ),
            })

        baseline = manifest.get("baseline_reference", {})
        self.require(baseline.get("archive") == "reference/historical_frames.csv",
                     "historical baseline archive path differs")
        self.require(baseline.get("sha256") == HISTORICAL_BASELINE_SHA256,
                     "historical baseline hash differs")
        self.require(sha256(reference_path) == baseline.get("sha256"),
                     "archived historical baseline differs from manifest")
        self.require(sum_entries.get("reference/historical_frames.csv") ==
                     baseline.get("sha256"),
                     "SHA256SUMS/historical baseline manifest mismatch")
        config_archive = self.output / "config.toml"
        self.require(config_archive.is_file(), "missing archived configuration")
        if config_archive.is_file():
            self.require(sha256(config_archive) == BASE_CONFIGURATION_SHA256,
                         "archived base configuration hash differs")
            self.require(sum_entries.get("config.toml") == BASE_CONFIGURATION_SHA256,
                         "SHA256SUMS/base configuration mismatch")
        red1_entries = [
            entry for entry in manifest.get("inputs", [])
            if isinstance(entry, dict) and int(entry.get("capture", -1)) == 1
        ]
        self.require(len(red1_entries) == 1, "manifest Red-1 input identity differs")
        if len(red1_entries) == 1:
            self.require(red1_entries[0].get("sha256") == RED1_SHA256,
                         "manifest Red-1 hash differs")

        expected_arms = {
            "standard": {"bp_calls": 1, "bp_iterations_per_call": 8},
            "standard_bp32": {"bp_calls": 1, "bp_iterations_per_call": 32},
            "ofdm_bp_feedback": {
                "bp_calls_max": 4,
                "bp_iterations_per_call": 8,
                "bp_iterations_total_max": 32,
                "parameters": EXPECTED_FEEDBACK_PARAMETERS,
                "reported_output": "guarded",
                "diagnostic_output": "terminal raw round",
            },
        }
        self.require(manifest.get("arms") == expected_arms,
                     "frozen receiver arms or feedback parameters differ")
        self.require(manifest.get("pairing", {}).get("noise_sha256_semantics") ==
                     "scaled added-AWGN samples, not the normalized draw",
                     "manifest noise-hash semantics differ")
        portability_probe = manifest.get("pairing", {}).get("portability_probe", {})
        self.require(portability_probe.get("frame") == 1
                     and portability_probe.get("linux_transmitted_sha256") ==
                     PORTABILITY_PROBE_LINUX_SHA256
                     and portability_probe.get("windows_transmitted_sha256") ==
                     PORTABILITY_PROBE_WINDOWS_SHA256
                     and portability_probe.get("linux_probe_matches_r2") is True,
                     "cross-platform portability probe differs")
        self.require(completion.get("status") == "complete", "completion status is not complete")
        self.require(completion.get("attempt_id") == ATTEMPT_ID, "wrong completion attempt ID")
        self.require(input_gate.get("status") == "pass"
                     and input_gate.get("pairing_status") == "pass"
                     and int(input_gate.get("payload_mismatch_count", -1)) == 0
                     and int(input_gate.get("reference_power_mismatch_count", -1)) == 0,
                     "within-run paired-input gate did not pass")
        self.require(input_gate.get("historical_hashes_role") == "diagnostic_only",
                     "historical input hashes are not labelled diagnostic")
        self.require(input_gate.get("historical_status") in ("byte_exact", "platform_byte_drift"),
                     "historical input-hash diagnostic has an invalid status")
        self.require(standard_gate.get("status") in ("pass", "diagnostic_mismatch")
                     and standard_gate.get("role") == "cross-platform reproduction diagnostic only",
                     "historical Standard diagnostic has an invalid status or role")

        matrix = manifest.get("matrix", {})
        frame_ids = [int(value) for value in matrix.get("frame_indices", [])]
        snrs = [float(value) for value in matrix.get("snr_db", [])]
        matrix_receivers = tuple(matrix.get("receivers", []))
        expected_pairs = len(frame_ids) * len(snrs)
        expected_rows = expected_pairs * len(RECEIVERS)
        self.require(frame_ids == list(range(1, 48)), "matrix must contain frame IDs 1 through 47")
        self.require(tuple(matrix_receivers) == RECEIVERS, "matrix receiver order differs")
        self.require(snrs == [16.0], "this runner validates only the frozen 16 dB anchor")
        self.require(int(matrix.get("frame_rows", -1)) == expected_rows,
                     "manifest frame-row count differs")
        self.require(len(frames) == expected_rows, "frames.csv row count differs")
        self.require(len(paired) == expected_pairs, "paired.csv row count differs")
        self.require(int(completion.get("frame_rows", -1)) == expected_rows,
                     "completion frame-row count differs")
        self.require(int(completion.get("paired_rows", -1)) == expected_pairs,
                     "completion paired-row count differs")
        self.require(int(completion.get("acquisition_failures", -1)) == 0,
                     "completion reports acquisition failures")
        self.require(int(completion.get("decode_errors", -1)) == 0,
                     "completion reports decode errors")

        code = manifest.get("ldpc_code", {})
        expected_code_scalars = {
            "k": 2550,
            "n": 10200,
            "npc": 14,
            "method": "frame_sparse",
            "seed": 169616412,
            "code_rate": 0.25,
            "no4cycle": True,
            "no4cycle_enforced": False,
            "generator_shape": [7650, 2550],
            "parity_shape": [7650, 10200],
            "generator_sha256": HISTORICAL_GENERATOR_SHA256,
            "parity_sha256": HISTORICAL_PARITY_SHA256,
            "systematic_permutation_sha256": SYSTEMATIC_PERMUTATION_SHA256,
            "inverse_systematic_permutation_sha256": INVERSE_SYSTEMATIC_PERMUTATION_SHA256,
            "index_hash_encoding": (
                "comma-separated decimal 1-based indices, UTF-8, no final newline"
            ),
            "matrix_hash_encoding": "column-major bytes, 0=false and 1=true",
        }
        for name, expected in expected_code_scalars.items():
            self.require(code.get(name) == expected, f"frozen LDPC {name} differs")
        permutation = code.get("systematic_permutation", [])
        inverse_permutation = code.get("inverse_systematic_permutation", [])
        self.require(len(permutation) == 10200 and
                     sorted(int(value) for value in permutation) == list(range(1, 10201)),
                     "systematic permutation is not a permutation of 1:10200")
        self.require(len(inverse_permutation) == 10200 and
                     sorted(int(value) for value in inverse_permutation) == list(range(1, 10201)),
                     "inverse systematic permutation is not a permutation of 1:10200")
        if len(permutation) == 10200 and len(inverse_permutation) == 10200:
            self.require(all(
                int(inverse_permutation[int(permutation[index]) - 1]) == index + 1
                for index in range(10200)
            ), "systematic and inverse permutations do not compose to identity")
            self.require(index_vector_sha256(permutation) ==
                         code.get("systematic_permutation_sha256"),
                         "systematic permutation digest was not recomputed")
            self.require(index_vector_sha256(inverse_permutation) ==
                         code.get("inverse_systematic_permutation_sha256"),
                         "inverse systematic permutation digest was not recomputed")
        codeword_symbols = [int(value) for value in code.get("codeword_symbol_indices", [])]
        self.require(len(codeword_symbols) == 10200 and
                     all(codeword_symbols.count(symbol) == 2040 for symbol in range(1, 6)),
                     "codeword-to-OFDM-symbol assignment differs")
        check_variables = code.get("check_variables", [])
        self.require(len(check_variables) == 7650, "LDPC check count differs")
        if len(check_variables) == 7650:
            flattened_checks = [int(value) for check in check_variables for value in check]
            self.require(len(flattened_checks) == int(code.get("graph_edges", -1)),
                         "LDPC graph-edge count differs")
            self.require(all(1 <= value <= 10200 for value in flattened_checks),
                         "LDPC check-variable index is out of range")
            check_histogram = defaultdict(int)
            for check in check_variables:
                check_histogram[str(len(check))] += 1
            self.require(dict(check_histogram) == code.get("check_degree_histogram"),
                         "LDPC check-degree histogram differs")
            variable_degrees = [0] * 10200
            for value in flattened_checks:
                variable_degrees[value - 1] += 1
            variable_histogram = defaultdict(int)
            for degree in variable_degrees:
                variable_histogram[str(degree)] += 1
            self.require(dict(variable_histogram) == code.get("variable_degree_histogram"),
                         "LDPC variable-degree histogram differs")

        pilot = manifest.get("pilot_layout", {})
        expected_pilot_scalars = {
            "bits_per_carrier": 2,
            "coded_bits": 10200,
            "coded_pilot_fraction": 0.05,
            "codewords_per_frame": 1,
            "filler_symbols": 0,
            "frame_crc_bits": 16,
            "input_bits": 2550,
            "input_pilot_fraction": 0.2,
            "known_coded_bits": 510,
            "known_coded_symbols": 255,
            "known_input_bits": 510,
            "ldpc_scope": "frame",
            "nonpilot_input_bits": 2040,
            "null_carriers": 4,
            "ofdm_symbols_per_frame": 5,
            "outer_comb_symbols": 0,
            "partial_known_coded_symbols": 0,
            "payload_bits_per_codeword": 2024,
            "placement": "before_encoding",
            "bit_indices_shape": [2, 1020, 5],
            "bit_indices_sha256": PILOT_BIT_INDICES_SHA256,
            "codeword_mask_sha256": PILOT_CODEWORD_MASK_SHA256,
            "message_mask_sha256": PILOT_MESSAGE_MASK_SHA256,
            "index_hash_encoding": (
                "comma-separated decimal 1-based indices, UTF-8, no final newline"
            ),
            "mask_hash_encoding": "one byte per bit, 0=unknown and 1=known",
        }
        for name, expected in expected_pilot_scalars.items():
            self.require(pilot.get(name) == expected, f"frozen pilot-layout {name} differs")
        bit_indices = [int(value) for value in pilot.get("bit_indices", [])]
        codeword_mask = [int(value) for value in pilot.get("codeword_mask", [])]
        message_mask = [int(value) for value in pilot.get("message_mask", [])]
        self.require(len(bit_indices) == 10200 and sorted(bit_indices) == list(range(1, 10201)),
                     "pilot bit-index layout is not a permutation of 1:10200")
        if len(bit_indices) == 10200:
            self.require(index_vector_sha256(bit_indices) == pilot.get("bit_indices_sha256"),
                         "pilot bit-index digest was not recomputed")
        self.require(len(codeword_mask) == 10200 and set(codeword_mask) <= {0, 1},
                     "pilot codeword mask differs")
        self.require(len(message_mask) == 2550 and set(message_mask) <= {0, 1},
                     "pilot message mask differs")
        if len(codeword_mask) == 10200:
            self.require(mask_sha256(codeword_mask) == pilot.get("codeword_mask_sha256"),
                         "pilot codeword-mask digest was not recomputed")
            known_codeword_indices = [
                index + 1 for index, value in enumerate(codeword_mask) if value
            ]
            self.require(known_codeword_indices == pilot.get("known_codeword_indices"),
                         "pilot known-codeword indices differ from mask")
            self.require(len(known_codeword_indices) == pilot.get("known_coded_bits"),
                         "pilot known-codeword count differs")
        if len(message_mask) == 2550:
            self.require(mask_sha256(message_mask) == pilot.get("message_mask_sha256"),
                         "pilot message-mask digest was not recomputed")
            known_message_positions = [
                index + 1 for index, value in enumerate(message_mask) if value
            ]
            self.require(known_message_positions == pilot.get("known_message_positions"),
                         "pilot known-message positions differ from mask")
            self.require(len(known_message_positions) == pilot.get("known_input_bits"),
                         "pilot known-message count differs")
        self.require(len(pilot.get("known_message_bits", [])) == 510,
                     "pilot known-message bit vector length differs")
        symbol_layouts = pilot.get("symbol_layouts", [])
        self.require(len(symbol_layouts) == 5, "pilot symbol-layout count differs")
        for symbol, layout in enumerate(symbol_layouts, 1):
            expected_chunk = bit_indices[(symbol - 1) * 2040:symbol * 2040]
            self.require(layout.get("ofdm_symbol") == symbol,
                         f"pilot symbol number differs at symbol {symbol}")
            self.require(layout.get("bit_indices") == expected_chunk,
                         f"pilot bit-index chunk differs at symbol {symbol}")
            self.require(index_vector_sha256(layout.get("bit_indices", [])) ==
                         layout.get("bit_indices_sha256"),
                         f"pilot symbol bit-index digest differs at symbol {symbol}")
            expected_layout_list_lengths = {
                "active_carriers": 1020,
                "coded_carriers": 1020,
                "filler_carriers": 0,
                "known_coded_carriers": 51,
                "outer_pilot_carriers": 0,
                "pilot_carriers": 51,
            }
            for name, expected in expected_layout_list_lengths.items():
                value = layout.get(name, [])
                self.require(isinstance(value, list) and len(value) == expected,
                             f"pilot symbol {symbol} {name} length differs")
            expected_layout_counts = {
                "filler_symbols": 0,
                "known_coded_symbols": 51,
                "null_carriers": 4,
                "outer_comb_symbols": 0,
                "partial_known_coded_symbols": 0,
                "bit_indices_shape": [2, 1020],
            }
            for name, expected in expected_layout_counts.items():
                self.require(layout.get(name) == expected,
                             f"pilot symbol {symbol} {name} differs")

        schedule = manifest.get("schedule", {})
        starts = tuple(int(value) for value in schedule.get("starts", []))
        self.require(starts == FROZEN_SNAPSHOT_STARTS, "frozen snapshot starts differ")
        self.require(schedule.get("overlapping_windows") is True,
                     "snapshot overlap diagnostic differs")
        support = schedule.get("support", [])
        self.require(len(support) == 47, "snapshot support count differs")
        if len(support) == 47:
            self.require(all(
                int(record.get("snapshot_index", -1)) == starts[index]
                for index, record in enumerate(support)
            ), "snapshot support indices differ from schedule starts")
            self.require(all(
                int(record.get("phase_sample_start", -1)) <
                int(record.get("phase_sample_stop", -1)) <=
                int(record.get("phase_sample_limit", -1))
                and record.get("warp_monotonic") is True
                for record in support
            ), "snapshot support bounds or warp monotonicity differ")

        rows_by_key = defaultdict(dict)
        for row in frames:
            key = (int(row["frame"]), float(row["snr_db"]))
            receiver = row["receiver"]
            self.require(int(row["capture"]) == int(matrix.get("capture", -1)) and
                         int(row["hydrophone"]) == int(matrix.get("hydrophone", -1)),
                         f"frame path differs at {key} {receiver}")
            self.require(int(row["snapshot"]) == starts[key[0] - 1],
                         f"frame snapshot differs from frozen schedule at {key} {receiver}")
            self.require(int(row["payload_seed"]) == 100004 + key[0],
                         f"payload seed differs at {key} {receiver}")
            self.require(int(row["noise_seed"]) == 10102004 + key[0],
                         f"noise seed differs at {key} {receiver}")
            self.require(receiver in RECEIVERS, f"unknown receiver row: {receiver}")
            self.require(receiver not in rows_by_key[key], f"duplicate receiver row: {key} {receiver}")
            rows_by_key[key][receiver] = row
            self.require(row["status"] == "decoded", f"row is not decoded: {key} {receiver}")
            self.require(as_bool(row["evaluated"]), f"row is not evaluated: {key} {receiver}")
            self.require(as_bool(row["acquired"]), f"row is not acquired: {key} {receiver}")
            trace_file = self.output / row["trace_file"]
            receiver_trace = self.output / row["receiver_trace"]
            self.require(trace_file.is_file(), f"missing LFM trace: {row['trace_file']}")
            self.require(receiver_trace.is_file(), f"missing receiver trace: {row['receiver_trace']}")
            if trace_file.is_file():
                self.require(sha256(trace_file) == row["trace_sha256"],
                             f"LFM trace hash differs: {row['trace_file']}")
            if receiver_trace.is_file():
                self.require(sha256(receiver_trace) == row["receiver_trace_sha256"],
                             f"receiver trace hash differs: {row['receiver_trace']}")

        expected_keys = {(frame, snr) for frame in frame_ids for snr in snrs}
        self.require(set(rows_by_key) == expected_keys, "frames.csv frame/SNR keys differ")
        feedback_traces = {}
        active_updates_by_key = {}
        selection_by_key = {}
        realized_snrs = []
        for key, arms in rows_by_key.items():
            self.require(set(arms) == set(RECEIVERS), f"incomplete receiver arms at {key}")
            if set(arms) != set(RECEIVERS):
                continue
            for column in HASH_COLUMNS:
                values = {arms[receiver][column] for receiver in RECEIVERS}
                self.require(len(values) == 1, f"paired-arm {column} mismatch at {key}")
            for column in ("reference_power", "noise_power"):
                values = {arms[receiver][column] for receiver in RECEIVERS}
                self.require(len(values) == 1, f"paired-arm {column} mismatch at {key}")
            reference_power = finite_float(arms["standard"]["reference_power"], "reference_power")
            noise_power = finite_float(arms["standard"]["noise_power"], "noise_power")
            self.require(reference_power > 0 and noise_power > 0,
                         f"nonpositive sample power at {key}")
            if reference_power > 0 and noise_power > 0:
                realized_snrs.append(10.0 * math.log10(reference_power / noise_power))
            standard_trace = read_json(self.output / arms["standard"]["receiver_trace"])
            bp32_trace = read_json(self.output / arms["standard_bp32"]["receiver_trace"])
            feedback_trace = read_json(self.output / arms["ofdm_bp_feedback"]["receiver_trace"])
            self.require(isinstance(standard_trace, list) and len(standard_trace) == 1,
                         f"invalid Standard trace at {key}")
            self.require(isinstance(bp32_trace, list) and len(bp32_trace) == 1,
                         f"invalid Standard BP32 trace at {key}")
            if isinstance(standard_trace, list) and standard_trace:
                self.require(int(standard_trace[0].get("decoder_calls", -1)) == 1,
                             f"Standard decoder-call count differs at {key}")
                self.require(int(standard_trace[0].get("decoder_iterations", 99)) <= 8,
                             f"Standard decoder-iteration budget exceeded at {key}")
            if isinstance(bp32_trace, list) and bp32_trace:
                self.require(int(bp32_trace[0].get("decoder_calls", -1)) == 1,
                             f"Standard BP32 decoder-call count differs at {key}")
                self.require(int(bp32_trace[0].get("decoder_iterations", 99)) <= 32,
                             f"Standard BP32 decoder-iteration budget exceeded at {key}")
            self.require(isinstance(feedback_trace, dict), f"invalid feedback trace at {key}")
            if isinstance(feedback_trace, dict):
                feedback_traces[key] = feedback_trace
                self.require(int(feedback_trace.get("decoder_calls", 99)) <= 4,
                             f"feedback decoder-call budget exceeded at {key}")
                self.require(int(feedback_trace.get("decoder_iterations", 99)) <= 32,
                             f"feedback decoder-iteration budget exceeded at {key}")
                rounds = feedback_trace.get("rounds")
                self.require(isinstance(rounds, list) and 1 <= len(rounds) <= 4,
                             f"feedback trace does not contain one to four rounds at {key}")
                self.require("guarded_round" in feedback_trace,
                             f"feedback trace lacks guarded round at {key}")
                self.require("raw_crc_valid" in feedback_trace and "guarded_crc_valid" in feedback_trace,
                             f"feedback trace lacks raw/guarded diagnostics at {key}")
                active_updates = 0
                if isinstance(rounds, list):
                    self.require([record.get("round") for record in rounds
                                  if isinstance(record, dict)] == list(range(len(rounds))),
                                 f"feedback round sequence differs at {key}")
                    for record in rounds:
                        self.require(isinstance(record, dict),
                                     f"feedback round is not an object at {key}")
                        if not isinstance(record, dict):
                            continue
                        for name in ("round", "syndrome", "valid", "crc", "fixed", "strict",
                                     "iterations", "channel_change", "llr_change"):
                            self.require(name in record,
                                         f"feedback round lacks {name} at {key}")
                        for name in ("metrics", "lpost_metric", "applied", "posterior", "extrinsic"):
                            summary = record.get(name, {})
                            self.require(isinstance(summary, dict) and summary.get("omitted") is True,
                                         f"feedback {name} was not compacted at {key}")
                            if isinstance(summary, dict):
                                self.require(int(summary.get("length", -1)) > 64,
                                             f"feedback {name} compact length differs at {key}")
                                self.require(len(str(summary.get("sha256", ""))) == 64,
                                             f"feedback {name} compact hash differs at {key}")
                        if (int(record.get("round", 0)) > 0
                                and float(record.get("channel_change", 0)) > 0
                                and float(record.get("llr_change", 0)) > 0):
                            active_updates += 1
                    if rounds and isinstance(rounds[0], dict):
                        round0 = rounds[0]
                        self.require(float(round0.get("channel_change", math.nan)) == 0.0
                                     and float(round0.get("llr_change", math.nan)) == 0.0
                                     and float(round0.get("data_weight_cap", math.nan)) == 0.0,
                                     f"feedback round 0 is not the frozen Standard pass at {key}")
                        if isinstance(standard_trace, list) and standard_trace:
                            standard_record = standard_trace[0]
                            self.require(int(round0.get("syndrome", -1)) ==
                                         int(standard_record.get("decoder_syndrome", -2)),
                                         f"Standard/feedback-round0 syndrome differs at {key}")
                            self.require(bool(round0.get("valid")) ==
                                         bool(standard_record.get("decoder_valid")),
                                         f"Standard/feedback-round0 validity differs at {key}")
                            self.require(bool(round0.get("crc")) ==
                                         bool(standard_record.get("crc_valid")),
                                         f"Standard/feedback-round0 CRC differs at {key}")
                            self.require(int(round0.get("iterations", -1)) ==
                                         int(standard_record.get("decoder_iterations", -2)),
                                         f"Standard/feedback-round0 iterations differ at {key}")
                    strict_rounds = [
                        int(record["round"]) for record in rounds
                        if isinstance(record, dict) and bool(record.get("strict"))
                    ]
                    earliest_strict = min(strict_rounds) if strict_rounds else None
                    expected_guarded_round = 0 if earliest_strict is None else earliest_strict
                    expected_reason = (
                        "round0_fallback" if earliest_strict is None
                        else "round0_strict" if earliest_strict == 0
                        else "strict_crc"
                    )
                    self.require(int(feedback_trace.get("guarded_round", -1)) ==
                                 expected_guarded_round,
                                 f"guarded output is not the earliest strict round at {key}")
                    self.require(feedback_trace.get("guarded_reason") == expected_reason,
                                 f"guarded selection reason differs at {key}")
                    if earliest_strict is not None:
                        self.require(len(rounds) == earliest_strict + 1,
                                     f"feedback continued after earliest strict round at {key}")
                    selected = rounds[expected_guarded_round]
                    terminal = rounds[-1]
                    for trace_name, record_name in (
                        ("decoder_syndrome", "syndrome"),
                        ("decoder_valid", "valid"),
                        ("fixed_known_coordinate_valid", "fixed"),
                        ("crc_valid", "crc"),
                        ("strict", "strict"),
                    ):
                        self.require(feedback_trace.get(f"guarded_{trace_name}") ==
                                     selected.get(record_name),
                                     f"guarded diagnostics differ from selected round at {key}")
                        self.require(feedback_trace.get(f"raw_{trace_name}") ==
                                     terminal.get(record_name),
                                     f"raw diagnostics differ from terminal round at {key}")
                    selection_by_key[key] = {
                        "fallback": earliest_strict is None,
                        "guarded_round": expected_guarded_round,
                    }
                active_updates_by_key[key] = active_updates
                self.require(int(feedback_trace.get("feedback_active_updates", -1)) == active_updates,
                             f"feedback active-update count differs at {key}")

        self.require(len(realized_snrs) == expected_pairs,
                     "realized sample-SNR frame count differs")
        if realized_snrs:
            self.realized_sample_snr_db = {
                "frames": len(realized_snrs),
                "minimum": min(realized_snrs),
                "maximum": max(realized_snrs),
                "mean": sum(realized_snrs) / len(realized_snrs),
            }

        paired_by_key = {}
        for row in paired:
            key = (int(row["frame"]), float(row["snr_db"]))
            self.require(key not in paired_by_key, f"duplicate paired row: {key}")
            paired_by_key[key] = row
            self.require(as_bool(row["all_sample_hashes_match"]), f"paired hash gate false at {key}")
            if key in rows_by_key and set(rows_by_key[key]) == set(RECEIVERS):
                arms = rows_by_key[key]
                for column in HASH_COLUMNS:
                    self.require(row[column] == arms["standard"][column],
                                 f"paired {column} differs from frames.csv at {key}")
                values = {
                    "standard_bit_errors": int(arms["standard"]["bit_errors"]),
                    "standard_bp32_bit_errors": int(arms["standard_bp32"]["bit_errors"]),
                    "ofdm_bp_feedback_bit_errors": int(arms["ofdm_bp_feedback"]["bit_errors"]),
                }
                for column, expected in values.items():
                    self.require(int(row[column]) == expected,
                                 f"paired {column} differs from frames.csv at {key}")
                self.require(int(row["feedback_minus_standard_errors"]) ==
                             values["ofdm_bp_feedback_bit_errors"] - values["standard_bit_errors"],
                             f"feedback/Standard delta differs at {key}")
                self.require(int(row["feedback_minus_standard_bp32_errors"]) ==
                             values["ofdm_bp_feedback_bit_errors"] - values["standard_bp32_bit_errors"],
                             f"feedback/Standard BP32 delta differs at {key}")
            self.require(int(row["feedback_decoder_calls"]) <= 4,
                         f"paired feedback decoder-call budget exceeded at {key}")
            self.require(int(row["feedback_decoder_iterations"]) <= 32,
                         f"paired feedback decoder-iteration budget exceeded at {key}")
            self.require(int(row["feedback_active_updates"]) == active_updates_by_key.get(key, -1),
                         f"paired feedback active-update count differs at {key}")
            self.require(int(row["standard_bit_errors"]) ==
                         int(row["feedback_round0_bit_errors"]),
                         f"Standard/feedback-round0 payload errors differ at {key}")
            self.require(as_bool(row["standard_exact"]) ==
                         as_bool(row["feedback_round0_exact"]),
                         f"Standard/feedback-round0 exact-frame result differs at {key}")
            for standard_name, round0_name in (
                ("decoder_syndrome", "decoder_syndrome"),
                ("decoder_valid", "decoder_valid"),
                ("fixed_known_coordinate_valid", "fixed_known_coordinate_valid"),
                ("crc_valid", "crc_valid"),
                ("strict", "strict"),
            ):
                self.require(str(row[f"standard_{standard_name}"]).lower() ==
                             str(row[f"feedback_round0_{round0_name}"]).lower(),
                             f"Standard/feedback-round0 {standard_name} differs at {key}")
            diagnostic_prefixes = (
                "standard", "standard_bp32", "feedback_guarded", "feedback_raw", "feedback_round0"
            )
            for prefix in diagnostic_prefixes:
                syndrome = int(row[f"{prefix}_decoder_syndrome"])
                valid = as_bool(row[f"{prefix}_decoder_valid"])
                fixed = as_bool(row[f"{prefix}_fixed_known_coordinate_valid"])
                crc = as_bool(row[f"{prefix}_crc_valid"])
                strict = as_bool(row[f"{prefix}_strict"])
                self.require(valid == (syndrome == 0),
                             f"{prefix} decoder-valid/syndrome mismatch at {key}")
                self.require(strict == (valid and fixed and crc),
                             f"{prefix} strict diagnostic mismatch at {key}")
            trace = feedback_traces.get(key)
            if isinstance(trace, dict):
                self.require(int(row["feedback_decoder_calls"]) ==
                             int(trace.get("decoder_calls", -1)),
                             f"paired feedback decoder calls differ from trace at {key}")
                self.require(int(row["feedback_decoder_iterations"]) ==
                             int(trace.get("decoder_iterations", -1)),
                             f"paired feedback decoder iterations differ from trace at {key}")
                self.require(int(row["feedback_updates_executed"]) ==
                             int(trace.get("feedback_updates_executed", -1)),
                             f"paired feedback update count differs from trace at {key}")
                self.require(int(row["feedback_guarded_round"]) ==
                             int(trace.get("guarded_round", -1)),
                             f"paired feedback guarded round differs from trace at {key}")
                for name in ("decoder_syndrome", "decoder_valid",
                             "fixed_known_coordinate_valid", "crc_valid", "strict"):
                    self.require(str(row[f"feedback_guarded_{name}"]).lower() ==
                                 str(trace.get(f"guarded_{name}")).lower(),
                                 f"paired guarded {name} differs from trace at {key}")
                    self.require(str(row[f"feedback_raw_{name}"]).lower() ==
                                 str(trace.get(f"raw_{name}")).lower(),
                                 f"paired raw {name} differs from trace at {key}")
            selection = selection_by_key.get(key)
            if isinstance(selection, dict) and selection.get("fallback"):
                self.require(int(row["ofdm_bp_feedback_bit_errors"]) ==
                             int(row["feedback_round0_bit_errors"]),
                             f"guarded fallback payload is not exact round 0 at {key}")
                self.require(as_bool(row["ofdm_bp_feedback_exact"]) ==
                             as_bool(row["feedback_round0_exact"]),
                             f"guarded fallback exact flag is not round 0 at {key}")
                for name in ("decoder_syndrome", "decoder_valid",
                             "fixed_known_coordinate_valid", "crc_valid", "strict"):
                    self.require(str(row[f"feedback_guarded_{name}"]).lower() ==
                                 str(row[f"feedback_round0_{name}"]).lower(),
                                 f"guarded fallback {name} is not round 0 at {key}")
        self.require(set(paired_by_key) == expected_keys, "paired.csv frame/SNR keys differ")
        self.require(sum(active_updates_by_key.values()) >= 1,
                     "no measured feedback update changed both channel and LLR metrics")

        historical = {}
        for row in read_csv(reference_path):
            if (row.get("receiver") == "standard" and int(row["capture"]) == int(matrix["capture"])
                    and int(row["hydrophone"]) == int(matrix["hydrophone"])):
                key = (int(row["frame"]), float(row["snr_db"]))
                if key in expected_keys:
                    historical[key] = row
        self.require(set(historical) == expected_keys, "archived historical rows do not cover matrix")
        historical_hash_mismatches = []
        reference_power_diagnostics = []
        standard_reference_mismatches = []
        for key in sorted(expected_keys & set(historical) & set(rows_by_key)):
            standard = rows_by_key[key].get("standard")
            if standard is None:
                continue
            for column in HASH_COLUMNS:
                if standard[column] != historical[key][column]:
                    historical_hash_mismatches.append({
                        "frame": key[0], "snr_db": key[1], "column": column,
                        "expected": historical[key][column], "actual": standard[column],
                    })
            self.require(standard["payload_sha256"] == historical[key]["payload_sha256"],
                         f"historical payload hash differs at {key}")
            historical_power = float(historical[key]["reference_power"])
            current_power = float(standard["reference_power"])
            reference_power_diagnostics.append({
                "frame": key[0], "snr_db": key[1], "historical": historical_power,
                "current": current_power,
                "ulp_distance": positive_float_ulp_distance(historical_power, current_power),
            })
            standard_matches = (
                int(standard["bit_errors"]) == int(historical[key]["bit_errors"])
                and as_bool(standard["frame_success"]) == as_bool(historical[key]["frame_success"])
            )
            self.require(as_bool(paired_by_key[key]["historical_standard_matches"]) == standard_matches,
                         f"historical Standard diagnostic flag differs at {key}")
            if not standard_matches:
                standard_reference_mismatches.append({
                    "frame": key[0], "snr_db": key[1],
                    "expected_errors": int(historical[key]["bit_errors"]),
                    "actual_errors": int(standard["bit_errors"]),
                    "expected_exact": as_bool(historical[key]["frame_success"]),
                    "actual_exact": as_bool(standard["frame_success"]),
                })
        self.require(int(input_gate.get("historical_mismatch_count", -1)) ==
                     len(historical_hash_mismatches),
                     "historical input-hash mismatch count differs")
        self.require(input_gate.get("historical_mismatches") == historical_hash_mismatches,
                     "historical input-hash diagnostic was not recomputed from paired rows")
        expected_input_status = "byte_exact" if not historical_hash_mismatches else "platform_byte_drift"
        self.require(input_gate.get("historical_status") == expected_input_status,
                     "historical input-hash status differs")
        self.require(int(input_gate.get("reference_power_max_ulp_allowed", -1)) ==
                     REFERENCE_POWER_MAX_ULP,
                     "reference-power ULP allowance differs")
        self.require(input_gate.get("reference_power_diagnostics") == reference_power_diagnostics,
                     "reference-power diagnostics were not recomputed from paired rows")
        reference_power_max_ulp = max(item["ulp_distance"] for item in reference_power_diagnostics)
        reference_power_mismatch_count = sum(
            item["ulp_distance"] > REFERENCE_POWER_MAX_ULP for item in reference_power_diagnostics
        )
        self.require(int(input_gate.get("reference_power_max_ulp_observed", -1)) ==
                     reference_power_max_ulp,
                     "reference-power maximum ULP distance differs")
        self.require(int(input_gate.get("reference_power_mismatch_count", -1)) ==
                     reference_power_mismatch_count,
                     "reference-power ULP mismatch count differs")
        self.require(int(standard_gate.get("mismatch_count", -1)) ==
                     len(standard_reference_mismatches),
                     "historical Standard mismatch count differs")
        self.require(standard_gate.get("mismatches") == standard_reference_mismatches,
                     "historical Standard diagnostic was not recomputed from paired rows")
        expected_standard_status = "pass" if not standard_reference_mismatches else "diagnostic_mismatch"
        self.require(standard_gate.get("status") == expected_standard_status,
                     "historical Standard diagnostic status differs")
        historical_anchor_errors = sum(int(row["bit_errors"]) for row in historical.values())
        historical_anchor_exact = sum(
            as_bool(row["frame_success"]) for row in historical.values()
        )
        pairing = manifest.get("pairing", {})
        self.require(historical_anchor_errors == 643 and historical_anchor_exact == 28,
                     "archived historical Standard anchor differs")
        self.require(pairing.get("historical_standard_anchor_errors") ==
                     historical_anchor_errors,
                     "manifest historical Standard error anchor differs")
        self.require(pairing.get("historical_standard_anchor_exact_frames") ==
                     historical_anchor_exact,
                     "manifest historical Standard exact-frame anchor differs")

        aggregate_index = {(row["receiver"], float(row["snr_db"])): row for row in aggregates}
        self.require(len(aggregate_index) == len(RECEIVERS) * len(snrs),
                     "aggregate row count differs")
        for key in expected_keys:
            if key not in rows_by_key:
                continue
        grouped = defaultdict(list)
        for row in frames:
            grouped[(row["receiver"], float(row["snr_db"]))].append(row)
        for key, group in grouped.items():
            self.require(key in aggregate_index, f"missing aggregate row: {key}")
            if key not in aggregate_index:
                continue
            aggregate = aggregate_index[key]
            frames_count = len(group)
            decoded_frames = sum(row["status"] == "decoded" for row in group)
            total_bits = sum(int(row["payload_bits"]) for row in group)
            decoded_bits = sum(int(row["decoded_bits"]) for row in group)
            bit_errors = sum(int(row["bit_errors"]) for row in group)
            exact_frames = sum(as_bool(row["frame_success"]) for row in group)
            delivered_bits = sum(
                int(row["payload_bits"]) if as_bool(row["frame_success"]) else 0
                for row in group
            )
            transmit_seconds = sum(float(row["transmit_seconds"]) for row in group)
            decode_times = [float(row["decode_seconds"]) for row in group]
            expected_integers = {
                "frames": frames_count,
                "decoded_frames": decoded_frames,
                "decode_errors": frames_count - decoded_frames,
                "total_bits": total_bits,
                "decoded_bits": decoded_bits,
                "bit_errors": bit_errors,
                "exact_frames": exact_frames,
                "delivered_bits": delivered_bits,
            }
            for name, expected in expected_integers.items():
                self.require(int(aggregate[name]) == expected,
                             f"aggregate {name} differs: {key}")
            expected_floats = {
                "decoded_ber": bit_errors / decoded_bits,
                "ber_lower": bit_errors / total_bits,
                "ber_upper": (bit_errors + total_bits - decoded_bits) / total_bits,
                "psr": exact_frames / frames_count,
                "transmit_seconds": transmit_seconds,
                "configured_rate_bps": total_bits / transmit_seconds,
                "payload_goodput_bps": delivered_bits / transmit_seconds,
                "decode_seconds_mean": sum(decode_times) / frames_count,
                "decode_seconds_median": statistics.median(decode_times),
                "decode_seconds_max": max(decode_times),
            }
            for name, expected in expected_floats.items():
                self.require_close(aggregate[name], expected,
                                   f"aggregate {name} formula differs: {key}")
        self.require(completion.get("manifest_sha256") == sha256(manifest_path),
                     "completion manifest hash differs")
        self.require(completion.get("frames_sha256") == sha256(frames_path),
                     "completion frames hash differs")
        self.require(completion.get("paired_sha256") == sha256(paired_path),
                     "completion paired hash differs")
        self.require(completion.get("aggregate_sha256") == sha256(aggregate_path),
                     "completion aggregate hash differs")
        self.require(comparison.get("attempt_id") == ATTEMPT_ID, "comparison attempt ID differs")
        self.require(comparison.get("schema_version") == 1, "comparison schema version differs")
        self.require(comparison.get("scope") == manifest.get("scope"),
                     "comparison scope differs")
        self.require(comparison.get("matrix") == matrix, "comparison matrix differs")
        self.require(int(comparison.get("matched_frames", -1)) == expected_pairs,
                     "comparison paired-frame count differs")
        self.require(comparison.get("matched_hash_columns") == list(HASH_COLUMNS),
                     "comparison matched-hash columns differ")
        expected_historical_diagnostics = {
            "input_hash_status": input_gate["historical_status"],
            "input_hash_mismatches": int(input_gate["historical_mismatch_count"]),
            "reference_power_max_ulp": int(input_gate["reference_power_max_ulp_observed"]),
            "reference_power_ulp_failures": int(input_gate["reference_power_mismatch_count"]),
            "standard_result_status": standard_gate["status"],
            "standard_result_mismatches": int(standard_gate["mismatch_count"]),
            "role": "diagnostic only; all primary deltas compare fresh within-run arms",
        }
        self.require(comparison.get("historical_reference_diagnostics") ==
                     expected_historical_diagnostics,
                     "comparison historical diagnostics differ")
        expected_acceptance = {
            "standard_bp8": acceptance_summary(paired, "standard"),
            "standard_bp32": acceptance_summary(paired, "standard_bp32"),
            "ofdm_bp_feedback_guarded": acceptance_summary(paired, "feedback_guarded"),
            "ofdm_bp_feedback_terminal_raw": acceptance_summary(paired, "feedback_raw"),
            "ofdm_bp_feedback_round0": acceptance_summary(paired, "feedback_round0"),
        }
        self.require(comparison.get("acceptance_diagnostics") == expected_acceptance,
                     "comparison acceptance diagnostics were not recomputed from paired.csv")
        self.require(comparison.get("benefit_gate") == expected_benefit_gate(paired),
                     "comparison benefit gate was not recomputed from paired.csv")
        expected_mechanism = {
            "feedback_updates": sum(int(row["feedback_updates_executed"]) for row in paired),
            "updates_with_positive_channel_and_llr_change": sum(
                int(row["feedback_active_updates"]) for row in paired
            ),
            "executed": sum(int(row["feedback_active_updates"]) for row in paired) >= 1,
        }
        self.require(comparison.get("mechanism_execution") == expected_mechanism,
                     "comparison mechanism-execution evidence differs")

        expected_arms = {
            receiver: expected_receiver_summary(frames, receiver) for receiver in RECEIVERS
        }
        self.require_nested_close(comparison.get("arms"), expected_arms,
                                  "comparison.arms")
        expected_decoder_budget = {
            "standard_bp8": {
                "calls": sum(int(row["standard_decoder_calls"]) for row in paired),
                "iterations": sum(int(row["standard_decoder_iterations"]) for row in paired),
            },
            "standard_bp32": {
                "calls": sum(int(row["standard_bp32_decoder_calls"]) for row in paired),
                "iterations": sum(int(row["standard_bp32_decoder_iterations"]) for row in paired),
            },
            "ofdm_bp_feedback": {
                "calls": sum(int(row["feedback_decoder_calls"]) for row in paired),
                "iterations": sum(int(row["feedback_decoder_iterations"]) for row in paired),
            },
        }
        self.require(comparison.get("decoder_budget_used") == expected_decoder_budget,
                     "comparison decoder budget was not recomputed from paired.csv")
        self.require_nested_close(
            comparison.get("per_snr_comparisons"),
            expected_grouped_paired(paired),
            "comparison.per_snr_comparisons",
        )

        required_sums = {
            "manifest.json", "completion.json", "frames.csv", "paired.csv", "aggregate.csv",
            "comparison.json", "input_gate.json", "standard_reference_gate.json", "config.toml",
            "reference/historical_frames.csv",
        }
        self.require(required_sums <= set(sum_entries), "SHA256SUMS omits a primary evidence file")
        for relative, expected in sum_entries.items():
            path = self.output / relative
            self.require(path.is_file(), f"SHA256SUMS target is missing: {relative}")
            if path.is_file():
                self.require(sha256(path) == expected, f"SHA256SUMS mismatch: {relative}")

        return self.result()

    def result(self):
        return {
            "schema_version": 1,
            "attempt_id": ATTEMPT_ID,
            "status": "pass" if not self.errors else "fail",
            "checks": self.checks,
            "errors": self.errors,
            "warnings": self.warnings,
            "realized_sample_snr_db": self.realized_sample_snr_db,
            "validator_provenance": self.validator_provenance,
        }


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 1:
        raise SystemExit("usage: validate.py OUTPUT_DIR")
    output = Path(argv[0]).expanduser().resolve()
    validator = Validator(output)
    try:
        result = validator.validate()
    except Exception as exception:  # Preserve a machine-readable failure artifact.
        validator.errors.append(f"validator exception: {type(exception).__name__}: {exception}")
        result = validator.result()
    output.mkdir(parents=True, exist_ok=True)
    write_json(output / "validation.json", result)
    print(json.dumps(result, sort_keys=True))
    if result["status"] != "pass":
        raise SystemExit(1)


if __name__ == "__main__":
    main()
