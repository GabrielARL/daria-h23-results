#!/usr/bin/env python3
"""Check campaign hashes, complete coverage, paired inputs, and decoded metrics."""

from __future__ import annotations

import argparse
import csv
import hashlib
import itertools
import json
import math
from pathlib import Path
import statistics

RECEIVERS = ("standard", "partial_fft", "receiver3", "receiver4")
KEY = ("capture", "hydrophone", "snr_db", "frame", "receiver")
SHARED = (
    "snapshot", "channel_start_s", "channel_stop_s", "payload_seed", "noise_seed",
    "payload_sha256", "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "payload_bits", "transmit_samples", "transmit_seconds",
    "reference_power", "target_noise_power", "measured_noise_power",
)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def digest(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def local_file(root: Path, relative: str) -> Path:
    path = root / relative
    require(not Path(relative).is_absolute(), "absolute artifact path")
    require(root.resolve() in path.resolve().parents, "artifact escapes output directory")
    require(path.is_file() and not path.is_symlink(), f"missing regular artifact: {relative}")
    return path


def rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def number(row: dict, key: str) -> float:
    value = float(row[key])
    require(math.isfinite(value), f"non-finite {key}")
    return value


def integer(row: dict, key: str) -> int:
    value = number(row, key)
    require(value.is_integer(), f"non-integer {key}")
    return int(value)


def close(actual: float, expected: float, key: str) -> None:
    require(math.isclose(actual, expected, rel_tol=1e-10, abs_tol=1e-12),
            f"incorrect derived {key}: {actual} != {expected}")


def finite(value, label):
    require(type(value) in (int, float) and math.isfinite(value), f"non-finite trace {label}")
    return value


def index_digest(values: list[int]) -> str:
    return hashlib.sha256(",".join(map(str, values)).encode("utf-8")).hexdigest()


def validate_pilot_layouts(manifest: dict) -> None:
    codes, pilots = manifest["ldpc_codes"], manifest["pilot_layouts"]
    require(set(codes) == set(pilots) == set(RECEIVERS), "code/pilot receiver coverage differs")
    code, pilot = codes["standard"], pilots["standard"]
    require(all(item == code for item in codes.values()), "LDPC identities differ across receivers")
    require(all(item == pilot for item in pilots.values()), "pilot layouts differ across receivers")
    k, n, bpc = code["k"], code["n"], pilot["bits_per_carrier"]
    require(type(k) is int and type(n) is int and 0 < k < n and bpc in (1, 2), "invalid code geometry")
    close(code["code_rate"], k / n, "actual code rate")
    require(code["parity_shape"] == [n-k, n] and code["generator_shape"] == [n-k, k], "code matrix shape differs")
    for field, size in (("variable_degree_histogram", n), ("check_degree_histogram", n-k)):
        histogram = code[field]
        require(all(str(int(degree)) == degree and int(degree) >= 0 and type(count) is int and count > 0
                    for degree, count in histogram.items()), "invalid degree histogram")
        require(sum(histogram.values()) == size, "degree histogram population differs")
        require(sum(int(degree) * count for degree, count in histogram.items()) == code["graph_edges"],
                "degree edges differ between H rows and columns")
    permutation, inverse = code["systematic_permutation"], code["inverse_systematic_permutation"]
    for values, field in ((permutation, "systematic_permutation"), (inverse, "inverse_systematic_permutation")):
        require(all(type(value) is int for value in values) and sorted(values) == list(range(1, n+1)),
                "invalid systematic permutation")
        require(index_digest(values) == code[field + "_sha256"], "systematic permutation hash differs")
    require(all(inverse[value-1] == index for index, value in enumerate(permutation, 1)),
            "systematic inverse permutation differs")
    positions = pilot["known_message_positions"]
    require(all(type(value) is int and 1 <= value <= k for value in positions) and
            len(set(positions)) == len(positions), "invalid known message positions")
    mapped = [inverse[n-k+position-1] for position in positions]
    require(mapped == pilot["known_codeword_indices"], "known message-to-codeword mapping differs")
    require(len(pilot["known_message_bits"]) == len(positions) and
            all(type(bit) is bool for bit in pilot["known_message_bits"]), "known bit values differ")
    for label, size, selected in (("message", k, positions), ("codeword", n, mapped)):
        mask = pilot[label + "_mask"]
        require(mask == [int(index in set(selected)) for index in range(1, size+1)], "known bit mask differs")
        require(hashlib.sha256(bytes(mask)).hexdigest() == pilot[label + "_mask_sha256"], "known mask hash differs")
    count = len(positions)
    require(pilot["input_bits"] == k and pilot["coded_bits"] == n and
            pilot["known_input_bits"] == pilot["known_coded_bits"] == count and
            pilot["payload_bits_per_block"] == k-count, "known/payload bit accounting differs")
    close(pilot["input_pilot_fraction"], count/k, "input pilot fraction")
    close(pilot["coded_pilot_fraction"], count/n, "coded pilot fraction")
    bits, carriers = pilot["bit_indices"], pilot["coded_carriers"]
    require(pilot["bit_indices_shape"] == [bpc, len(carriers)] and len(bits) == bpc*len(carriers),
            "codeword-to-tone matrix shape differs")
    require(index_digest(bits) == pilot["bit_indices_sha256"], "codeword mapping hash differs")
    require(all(type(index) is int and 0 <= index <= n for index in bits) and
            sorted(index for index in bits if index) == list(range(1, n+1)), "invalid codeword permutation")
    known_set = set(mapped)
    per_symbol = [sum(index in known_set for index in bits[start:start+bpc])
                  for start in range(0, len(bits), bpc)]
    known_carriers = [carrier for carrier, known in zip(carriers, per_symbol) if known == bpc]
    require(known_carriers == pilot["known_coded_carriers"] and
            len(known_carriers) == pilot["known_coded_symbols"] and
            sum(0 < known < bpc for known in per_symbol) == pilot["partial_known_coded_symbols"],
            "known coded symbols differ from bit masks")
    for name in RECEIVERS:
        parameters = manifest["resolved_receivers"][name]
        require(parameters["ldpc_k"] == k and parameters["ldpc_n"] == n and parameters["ldpc_npc"] == code["npc"]
                and parameters["bpc"] == bpc and parameters["pilot_placement"] == pilot["placement"],
                "resolved receiver code/pilot geometry differs")
        active = pilot["active_carriers"]
        require(len(set(active)) == len(active) and all(type(index) is int and 1 <= index <= parameters["nc"]
                for index in active), "invalid active carriers")
        require(set(carriers) <= set(active) and len(set(carriers)) == len(carriers), "invalid coded carriers")
        require(parameters["nc"] - len(active) == pilot["null_carriers"], "null carrier count differs")
        if pilot["placement"] == "before_encoding":
            close(parameters["inner_pilot_ratio"], count/k, "resolved input pilot fraction")
            require(parameters["pilot_ratio"] == 0 and pilot["outer_comb_symbols"] == pilot["filler_symbols"] == 0,
                    "before-encoding mode has extra outer/filler pilots")
    if pilot["placement"] == "before_encoding":
        require(positions == list(range(1, count+1)), "before-encoding known input prefix differs")
        require(count % bpc == 0 and pilot["partial_known_coded_symbols"] == 0 and 0 not in bits and
                pilot["active_carriers"] == carriers and pilot["pilot_carriers"] == known_carriers,
                "before-encoding symbols are not exclusively coded bits with complete known pilots")
        campaign = manifest["configuration"]["campaign"]
        reference = campaign["pilot_fraction_reference"]
        require(reference in ("input_bits", "coded_bits"), "unknown pilot fraction reference")
        close(campaign["pilot_fraction"], count / (k if reference == "input_bits" else n), "requested pilot fraction")
    else:
        require(pilot["placement"] == "outer_comb", "unknown pilot placement")
    geometry = manifest["geometry"]
    for geometry_key, pilot_key in (
        ("payload_bits_per_block", "payload_bits_per_block"), ("ldpc_n", "coded_bits"),
        ("outer_pilots", "outer_comb_symbols"), ("known_coded_pilots", "known_coded_symbols"),
        ("filler_symbols", "filler_symbols"), ("null_carriers", "null_carriers"),
        ("known_input_bits", "known_input_bits"), ("known_coded_bits", "known_coded_bits"),
    ):
        require(geometry[geometry_key] == pilot[pilot_key], f"geometry {geometry_key} differs from pilot evidence")
    require(geometry["active_carriers"] == len(pilot["active_carriers"]), "geometry active carrier count differs")


def validate_joint_trace(trace: object, receiver: str, manifest: dict) -> None:
    geometry = manifest["geometry"]
    frame_coding = geometry.get("ldpc_scope") == "frame"
    expected_traces = 1 if frame_coding else geometry["blocks_per_frame"]
    require(isinstance(trace, list) and len(trace) == expected_traces > 0,
            "joint trace block count differs")
    parameters = manifest["resolved_receivers"][receiver]
    parts = geometry["partial_fft_parts"]
    expected_shapes = dict(W=[parts], h=[geometry["active_carriers"]], z=[geometry["ldpc_n"]]) \
        if receiver == "receiver3" else dict(C=[parts, geometry["bands"],
            2 * parameters["joint_ici_half_width"] + 1], z=[geometry["ldpc_n"]])
    if frame_coding:
        symbols = geometry["ofdm_symbols_per_frame"]
        for variable in expected_shapes:
            if variable != "z":
                expected_shapes[variable].append(symbols)
    for block in trace:
        require(block["mode"] == receiver and block["fallback_used"] is False and
                block["selection"] == "objective_only", "joint trace receiver/selection differs")
        require(block["parameter_shapes"] == expected_shapes, "joint parameter shapes differ")
        require(set(block["update_norms"]) == set(expected_shapes), "joint optimized variables differ")
        for variable, value in block["update_norms"].items():
            require(finite(value, variable) >= 0, "negative update norm")
        for field in ("initial_gradient_norm", "final_gradient_norm", "observation_scale"):
            require(finite(block[field], field) >= 0, "invalid gradient/scale")
        initial = finite(block["initial_objective"], "initial_objective")
        final = finite(block["final_objective"], "final_objective")
        history = block["objective_history"]
        accepted, attempted, rejected, requested = (block[key] for key in
            ("accepted_steps", "steps_attempted", "rejected_steps", "steps_requested"))
        require(all(type(value) is int and value >= 0 for value in (accepted, attempted, rejected, requested)),
                "invalid joint step counts")
        require(accepted + rejected == attempted <= requested == parameters["joint_steps"],
                "joint step accounting differs")
        require(len(history) == accepted + 1, "joint objective history length differs")
        require(all(finite(value, "objective_history") >= 0 for value in history),
                "negative joint objective")
        close(history[0], initial, "trace initial objective")
        close(history[-1], final, "trace final objective")
        require(all(b <= a + 1e-12 * max(1, abs(a)) for a, b in zip(history, history[1:])),
                "accepted joint objective increased")
        iterations = block["iteration_history"]
        require(len(iterations) == attempted, "joint iteration history length differs")
        cursor = 0
        for number, iteration in enumerate(iterations, 1):
            require(iteration["iteration"] == number and type(iteration["accepted"]) is bool,
                    "joint iteration index/acceptance differs")
            step = finite(iteration["step_size"], "step_size")
            require(step > 0 if iteration["accepted"] else step == 0, "joint step size differs")
            cursor += int(iteration["accepted"])
            require(cursor < len(history), "too many accepted trace iterations")
            close(finite(iteration["objective"], "iteration_objective"), history[cursor],
                  "iteration objective")
        require(cursor == accepted, "accepted trace count differs")
        for prefix, objective in (("initial", initial), ("final", final)):
            terms = block[f"{prefix}_terms"]
            close(sum(finite(value, "objective term") for value in terms.values()), objective,
                  f"trace {prefix} objective terms")
        if receiver == "receiver3":
            constraint = "per_symbol_fixed_norm_sqrt_parts" if frame_coding else "fixed_norm_sqrt_parts"
            require(block["combiner_constraint"] == constraint and
                    block["combiner_constraint_satisfied"] is True, "receiver3 combiner constraint missing")
            norms = block["combiner_norm_history"]
            require(len(norms) == accepted + 1, "receiver3 norm history length differs")
            for norm in norms:
                if frame_coding:
                    require(isinstance(norm, list) and len(norm) == symbols, "per-symbol combiner norms differ")
                for value in norm if frame_coding else [norm]:
                    close(finite(value, "combiner norm") ** 2, parts, "receiver3 combiner norm")


def validate(root: Path, *, check_inputs: bool = False, check_source: bool = False) -> dict:
    root = root.resolve()
    manifest_path = local_file(root, "manifest.json")
    manifest = json.loads(manifest_path.read_text())
    completion = json.loads(local_file(root, "completion.json").read_text())
    require(manifest.get("schema_version") == completion.get("schema_version") and manifest.get("schema_version") in (1, 2, 3, 4),
            "unsupported campaign schema")
    require(completion.get("status") == "complete", "campaign is not complete")
    require(completion["manifest_sha256"] == digest(manifest_path), "manifest hash mismatch")
    require(manifest["configuration_sha256"] == digest(local_file(root, "config.toml")),
            "configuration hash mismatch")
    for filename, key in (("frames.csv", "frames_sha256"), ("aggregate.csv", "aggregate_sha256")):
        require(digest(local_file(root, filename)) == completion[key], f"{filename} hash mismatch")
    for entry in manifest["source"]["files"] + manifest["environment"]["files"]:
        require(digest(local_file(root, entry["archive"])) == entry["sha256"],
                f"archived source/environment hash mismatch: {entry['archive']}")
    matrix = manifest["matrix"]
    geometry = manifest["geometry"]
    campaign = manifest["configuration"]["campaign"]
    configured_frames = campaign.get("frames")
    require(type(configured_frames) is int and configured_frames > 0,
            "campaign.frames must be a positive integer")
    require(type(matrix.get("frames")) is int and matrix["frames"] > 0,
            "matrix.frames must be a positive integer")
    configured_snrs = campaign.get("snr_db")
    require(isinstance(configured_snrs, list) and bool(configured_snrs)
            and all(type(value) in (int, float) and math.isfinite(value)
                    and float(value).is_integer() and -(2**63) < value < 2**63-1
                    for value in configured_snrs)
            and all(a < b for a, b in zip(configured_snrs, configured_snrs[1:])),
            "campaign.snr_db must be nonempty, strictly increasing finite integer dB values")
    smoke_snr = campaign.get("smoke_snr_db", 12.0)
    require(type(smoke_snr) in (int, float) and math.isfinite(smoke_snr) and float(smoke_snr).is_integer()
            and ("smoke_snr_db" not in campaign or smoke_snr in configured_snrs),
            "campaign.smoke_snr_db must select a configured integer SNR")
    fs = campaign["modem_fs"]
    require(geometry["payload_bits"] == campaign["payload_bits"],
            "configured payload identity differs")
    if manifest["schema_version"] in (3, 4):
        from frame_validation import validate_frame_manifest
        validate_frame_manifest(manifest, validate_pilot_layouts)
    else:
        require(geometry["blocks_per_frame"] == math.ceil(geometry["payload_bits"] / geometry["payload_bits_per_block"]),
                "configured block count differs")
    if manifest["schema_version"] == 2:
        validate_pilot_layouts(manifest)
    require(matrix["receivers"] == list(RECEIVERS), "receiver matrix differs")
    if manifest["scope"] == "full":
        require(matrix["captures"] == [1, 2, 3, 4] and matrix["hydrophones"] == [1, 2, 3],
                "full campaign must cover twelve Red/hydrophone pairs")
        require(matrix["snr_db"] == configured_snrs,
                "full campaign matrix must match the configured SNR grid")
        require(matrix["frames"] == configured_frames,
                "full campaign matrix must match the configured frame count")
    else:
        require(manifest["scope"] == "smoke", "unknown campaign scope")
        require(matrix["captures"] == matrix["hydrophones"] == [1] and
                matrix["snr_db"] == [smoke_snr] and matrix["frames"] == 1,
                "smoke matrix differs")
    expected_keys = set(itertools.product(matrix["captures"], matrix["hydrophones"],
        matrix["snr_db"], range(1, matrix["frames"] + 1), RECEIVERS))
    frame_rows = rows(root / "frames.csv")
    require(len(frame_rows) == len(expected_keys) == matrix["frame_rows"] == completion["frame_rows"],
            "frame row coverage differs")
    actual_keys = [(integer(row, "capture"), integer(row, "hydrophone"), number(row, "snr_db"),
                    integer(row, "frame"), row["receiver"]) for row in frame_rows]
    require(len(set(actual_keys)) == len(actual_keys), "duplicate frame-method key")
    require(set(actual_keys) == expected_keys, "missing or unexpected frame-method condition")
    grouped: dict[tuple, list[dict]] = {}
    paired: dict[tuple, dict] = {}
    across_snr: dict[tuple, dict] = {}
    timing_fields = ()
    if manifest["schema_version"] in (3, 4):
        from frame_validation import FRAME_TIMING_FIELDS, validate_frame_row_timing
        timing_fields = FRAME_TIMING_FIELDS
        support_by_frame = {(schedule["capture"], schedule["hydrophone"], frame): support
            for schedule in manifest["schedules"] for frame, support in enumerate(schedule["support"], 1)}
    for key, row in zip(actual_keys, frame_rows):
        capture, hydrophone, snr, frame, receiver = key
        payload = integer(row, "payload_bits")
        if manifest["schema_version"] in (3, 4):
            require((capture, hydrophone, frame) in support_by_frame, "missing frame replay support")
            validate_frame_row_timing(row, support_by_frame[(capture, hydrophone, frame)], manifest)
        require(payload > 0 and integer(row, "transmit_samples") > 0, "empty transmitted payload")
        require(payload == geometry["payload_bits"] and integer(row, "transmit_samples") == geometry["transmit_samples"],
                "frame geometry differs from manifest")
        close(number(row, "transmit_seconds"), integer(row, "transmit_samples") / fs, "transmit_seconds")
        require(number(row, "transmit_seconds") > 0 and number(row, "decode_seconds") >= 0,
                "invalid duration")
        require(number(row, "channel_stop_s") > number(row, "channel_start_s") >= 0,
                "invalid channel support")
        require(row["frame_success"] in ("true", "false"), "invalid success flag")
        if row["status"] == "decoded":
            errors = integer(row, "bit_errors")
            require(0 <= errors <= payload and integer(row, "decoded_bits") == payload,
                    "decoded payload accounting differs")
            require((row["frame_success"] == "true") == (errors == 0), "success is not payload-exact")
            number(row, "cfo")
        else:
            require(row["status"] == "decode_error", "unknown decoder status")
            require(row["bit_errors"] == "" and integer(row, "decoded_bits") == 0 and
                    row["frame_success"] == "false" and row["error"],
                    "decode failure must be an explicit erasure")
        power = number(row, "reference_power")
        require(power > 0 and number(row, "measured_noise_power") >= 0, "invalid noise power")
        close(number(row, "target_noise_power"), power / 10 ** (snr / 10), "target_noise_power")
        trace = local_file(root, row["trace_file"])
        require(digest(trace) == row["trace_sha256"], "trace hash mismatch")
        decoded_trace = json.loads(trace.read_text())
        if manifest["schema_version"] in (3, 4) and row["status"] == "decoded":
            from frame_validation import validate_frame_trace_metadata
            validate_frame_trace_metadata(decoded_trace, receiver, manifest)
        if receiver in ("receiver3", "receiver4") and row["status"] == "decoded":
            validate_joint_trace(decoded_trace, receiver, manifest)
        pair_key = (capture, hydrophone, snr, frame)
        if pair_key in paired:
            require(all(row[field] == paired[pair_key][field] for field in SHARED + timing_fields),
                    "receivers did not receive identical payload/channel/noise")
        else:
            paired[pair_key] = row
        frame_key = (capture, hydrophone, frame)
        if frame_key in across_snr:
            require(all(row[field] == across_snr[frame_key][field] for field in
                ("snapshot", "payload_seed", "noise_seed", "payload_sha256",
                 "transmitted_sha256", "replayed_sha256", "reference_power") + timing_fields),
                "frame inputs changed across SNR points")
        else:
            across_snr[frame_key] = row
        grouped.setdefault((capture, hydrophone, snr, receiver), []).append(row)
    for capture, hydrophone in itertools.product(matrix["captures"], matrix["hydrophones"]):
        starts = [integer(across_snr[(capture, hydrophone, frame)], "snapshot")
                  for frame in range(1, matrix["frames"] + 1)]
        require(len(set(starts)) == matrix["frames"], "channel positions are not distinct")
        schedule = [s for s in manifest["schedules"] if s["capture"] == capture and s["hydrophone"] == hydrophone]
        require(len(schedule) == 1 and schedule[0]["starts"] == starts, "channel schedule mismatch")
        require(len(schedule[0]["support"]) == matrix["frames"], "channel support count differs")
        for frame, support in enumerate(schedule[0]["support"], 1):
            require(support["tap_snapshot_stop"] <= support["tap_snapshot_limit"] and
                    support["phase_sample_stop"] <= support["phase_sample_limit"] and
                    support["warp_monotonic"] is True, "replay exceeds measured support")
            row = across_snr[(capture, hydrophone, frame)]
            close(number(row, "channel_start_s"), support["replay_support_start_seconds"], "channel_start_s")
            close(number(row, "channel_stop_s"), support["replay_support_end_seconds"], "channel_stop_s")
        support = schedule[0]["support"]
        overlap = any(left["replay_support_end_seconds"] > right["replay_support_start_seconds"]
                      for left, right in zip(support, support[1:]))
        require(schedule[0].get("overlapping_windows") is overlap,
                "recorded replay overlap differs from support")
    aggregate_rows = rows(root / "aggregate.csv")
    require(len(aggregate_rows) == len(grouped) == matrix["aggregate_rows"] == completion["aggregate_rows"],
            "aggregate row coverage differs")
    seen = set()
    for aggregate in aggregate_rows:
        key = (integer(aggregate, "capture"), integer(aggregate, "hydrophone"),
               number(aggregate, "snr_db"), aggregate["receiver"])
        require(key not in seen and key in grouped, "duplicate or unexpected aggregate key")
        seen.add(key)
        group = grouped[key]
        bits = sum(integer(r, "payload_bits") for r in group)
        decoded_bits = sum(integer(r, "decoded_bits") for r in group)
        errors = sum(integer(r, "bit_errors") for r in group if r["status"] == "decoded")
        exact = sum(r["frame_success"] == "true" for r in group)
        delivered = sum(integer(r, "payload_bits") for r in group if r["frame_success"] == "true")
        airtime = sum(number(r, "transmit_seconds") for r in group)
        durations = [number(r, "decode_seconds") for r in group]
        expected = dict(frames=len(group), decoded_frames=sum(r["status"] == "decoded" for r in group),
            decode_errors=sum(r["status"] == "decode_error" for r in group), total_bits=bits,
            decoded_bits=decoded_bits, bit_errors=errors, ber_lower=errors / bits,
            ber_upper=(errors + bits - decoded_bits) / bits, exact_frames=exact,
            psr=exact / len(group), delivered_bits=delivered, transmit_seconds=airtime,
            configured_rate_bps=bits / airtime, payload_goodput_bps=delivered / airtime,
            decode_seconds_mean=statistics.mean(durations),
            decode_seconds_median=statistics.median(durations), decode_seconds_max=max(durations))
        for field, value in expected.items():
            close(number(aggregate, field), value, field)
        if decoded_bits:
            close(number(aggregate, "decoded_ber"), errors / decoded_bits, "decoded_ber")
        else:
            require(aggregate["decoded_ber"] == "", "BER must be absent when no bits were decoded")
    for entry in manifest["inputs"] if check_inputs else []:
        path = Path(entry["path"])
        require(path.is_file() and not path.is_symlink(), f"missing live input {path}")
        require(digest(path) == entry["sha256"], f"live input hash mismatch: {path}")
    for entry in manifest["source"]["files"] if check_source else []:
        path = Path(entry["path"])
        require(path.is_file() and digest(path) == entry["sha256"], f"live source hash mismatch: {path}")
    return dict(scope=manifest["scope"], frame_rows=len(frame_rows), aggregate_rows=len(aggregate_rows),
                decode_errors=sum(r["status"] == "decode_error" for r in frame_rows))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--check-inputs", action="store_true")
    parser.add_argument("--check-source", action="store_true")
    args = parser.parse_args()
    print(json.dumps(validate(args.output, check_inputs=args.check_inputs, check_source=args.check_source), sort_keys=True))


if __name__ == "__main__":
    main()
