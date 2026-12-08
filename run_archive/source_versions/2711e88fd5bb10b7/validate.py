#!/usr/bin/env python3
"""Validate one joint-gradient Red12 job."""
import argparse
import csv
import hashlib
import itertools
import json
from pathlib import Path

RECEIVERS = ("receiver6", "joint_cwz")
CONFIGS = {
    "n1024-p025": (1024, 5, 2550, 10200),
    "n1024-p05": (1024, 5, 2550, 10200),
    "n1024-p075": (1024, 5, 2550, 10200),
    "n1024-p12": (1024, 5, 2550, 10200),
    "n1024-p15": (1024, 5, 2550, 10200),
    "n1024-p20": (1024, 5, 2550, 10200),
    "n1024-r05-p025": (1024, 5, 5100, 10200),
    "n1024-r05-p05": (1024, 5, 5100, 10200),
    "n1024-r05-p075": (1024, 5, 5100, 10200),
    "n1024-r05-p12": (1024, 5, 5100, 10200),
    "n1024-r05-p15": (1024, 5, 5100, 10200),
    "n1024-r05-p20": (1024, 5, 5100, 10200),
    "n1536-p025": (1536, 4, 3060, 12240),
    "n1536-p05": (1536, 4, 3060, 12240),
    "n1536-p075": (1536, 4, 3060, 12240),
    "n1536-p12": (1536, 4, 3060, 12240),
    "n1536-p15": (1536, 4, 3060, 12240),
    "n1536-p20": (1536, 4, 3060, 12240),
    "n1536-r05-p025": (1536, 4, 6120, 12240),
    "n1536-r05-p05": (1536, 4, 6120, 12240),
    "n1536-r05-p075": (1536, 4, 6120, 12240),
    "n1536-r05-p12": (1536, 4, 6120, 12240),
    "n1536-r05-p15": (1536, 4, 6120, 12240),
    "n1536-r05-p20": (1536, 4, 6120, 12240),
    "n2048-p025": (2048, 3, 3060, 12240),
    "n2048-p05": (2048, 3, 3060, 12240),
    "n2048-p075": (2048, 3, 3060, 12240),
    "n2048-p12": (2048, 3, 3060, 12240),
    "n2048-p15": (2048, 3, 3060, 12240),
    "n2048-p20": (2048, 3, 3060, 12240),
    "n2048-r05-p025": (2048, 3, 6120, 12240),
    "n2048-r05-p05": (2048, 3, 6120, 12240),
    "n2048-r05-p075": (2048, 3, 6120, 12240),
    "n2048-r05-p12": (2048, 3, 6120, 12240),
    "n2048-r05-p15": (2048, 3, 6120, 12240),
}
RUNTIME_KEYS = (
    "JunaCore/src/FixedPathChannel.jl",
    "JunaCore/src/Juna.jl",
    "JunaCore/src/JunaCore.jl",
    "JunaCore/src/LDPC.jl",
    "JunaCore/src/Modulations.jl",
    "JunaCore/src/juna/baseline_likelihood.jl",
    "JunaCore/src/juna/common.jl",
    "JunaCore/src/juna/joint_cwz.jl",
    "JunaCore/src/juna/receiver6_gradient.jl",
    "experiments/two_lfm/frontend.jl",
    "experiments/two_lfm/run.jl",
    "experiments/receiver_diagnostics/tracking.jl",
    "experiments/joint_gradient_red12/run.jl",
    "experiments/joint_gradient_red12/queue.py",
    "experiments/joint_gradient_red12/validate.py",
    "experiments/joint_gradient_red12/publish.py",
    "experiments/joint_gradient_red12/QUEUE.md",
    "experiments/joint_gradient_red12/N2048_RECEIVER6_QUEUE.md",
    "experiments/joint_gradient_red12/CWZ_QUEUE.md",
    "experiments/joint_gradient_red12/N2048_CWZ_QUEUE.md",
    "experiments/joint_gradient_red12/plan_n1024_joint_cwz.json",
    "experiments/joint_gradient_red12/plan_n2048_joint_cwz.json",
)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def rows(path):
    with Path(path).open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def normalized_sha(path):
    return hashlib.sha256(Path(path).read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def archived_runtime_path(folder, manifest, name):
    candidates = []
    if name.startswith("JunaCore/"):
        candidates.append("source/" + name)
    elif name.startswith("experiments/two_lfm/"):
        candidates.append("source/two_lfm/" + name.removeprefix("experiments/two_lfm/"))
        candidates.append("source/" + name)
    elif name.startswith("experiments/receiver_diagnostics/"):
        candidates.append("source/receiver_diagnostics/" + name.removeprefix("experiments/receiver_diagnostics/"))
        candidates.append("source/" + name)
    elif name.startswith("experiments/joint_gradient_red12/"):
        candidates.append("source/joint_gradient_red12/" + name.removeprefix("experiments/joint_gradient_red12/"))
        candidates.append("source/" + name)
    for archive in candidates:
        path = folder / archive
        if path.is_file():
            return path
    entries = manifest["source"]["files"] + manifest.get("frontend_source", [])
    for entry in entries:
        archive = str(entry.get("archive", "")).replace("\\", "/")
        source = str(entry.get("path", "")).replace("\\", "/")
        if archive.endswith(name) or source.endswith(name):
            path = folder / entry["archive"]
            if path.is_file():
                return path
    raise FileNotFoundError("archived runtime source not found: " + name)




def matching_plan(folder, manifest, config_id, receiver):
    directory = Path(__file__).resolve().parent
    names = (
        "plan.json",
        "plan_n1024_joint_cwz.json",
        "plan_n2048_receiver6.json",
        "plan_n2048_joint_cwz.json",
        "plan_n2048_p20_joint.json",
        "plan_n1024_rate05_receiver6.json",
        "plan_n1024_rate05_joint_cwz.json",
        "plan_n2048_rate05_receiver6.json",
        "plan_n2048_rate05_joint_cwz.json",
        "plan_n1536_10_20_joint.json",
    )
    for name in names:
        try:
            path = archived_runtime_path(folder, manifest, "experiments/joint_gradient_red12/" + name)
        except FileNotFoundError:
            continue
        plan = read_json(path)
        if config_id in plan.get("configurations", []) and receiver in plan.get("receivers", []):
            return plan
    candidates = [directory / name for name in names]
    for path in candidates:
        if not path.is_file():
            continue
        plan = read_json(path)
        if config_id in plan.get("configurations", []) and receiver in plan.get("receivers", []):
            return plan
    return read_json(directory / "plan.json")


def trace_has_receiver(path, receiver):
    trace = read_json(path)
    entries = trace if isinstance(trace, list) else [trace]
    for item in entries:
        if not isinstance(item, dict) or item.get("mode") != receiver:
            continue
        if receiver == "receiver6":
            return (
                item.get("receiver6_algorithm") == "joint_gradient"
                and item.get("fallback_used") is False
                and item.get("bp_input") == "conditional_channel_llrs"
                and item.get("selected_kind") == "joint_gradient"
                and item.get("parameter_updates") == "joint_gradient_descent"
                and int(item.get("selected_accepted_steps", 0)) > 0
                and float(item.get("selected_response_change", 0.0)) > 0
                and float(item.get("selected_bit_rms_change", 0.0)) > 0
            )
        if receiver == "joint_cwz":
            return (
                item.get("receiver6_algorithm") == "joint_gradient"
                and item.get("fallback_used") is False
                and item.get("bp_input") == "conditional_channel_llrs"
                and item.get("selected_kind") == "joint_gradient"
                and item.get("parameter_updates") == "joint_CWZ_gradient_descent"
                and item.get("combiner") == "per_symbol_segment_phase"
                and item.get("noise_model") == "unit_phase_full_fft_diagonal"
                and int(item.get("partial_fft_parts", 0)) == 4
                and int(item.get("selected_accepted_steps", 0)) > 0
                and float(item.get("selected_response_change", 0.0)) > 0
                and float(item.get("selected_bit_rms_change", 0.0)) > 0
                and float(item.get("selected_weight_phase_change", 0.0)) > 0
            )
        return (
            item.get("fallback_used") is False
            and item.get("bp_input") == "negative_optimized_logits"
        )
    return False


def validate(folder, *, compact=False):
    folder = Path(folder)
    manifest = read_json(folder / "manifest.json")
    done = read_json(folder / "completion.json")
    assert manifest["study"] == "joint_gradient_red12"
    assert manifest["scope"] in ("full", "smoke")
    assert manifest["environment"]["julia"] == "1.12.6"
    assert manifest["environment"]["threads"] == 1
    assert done["status"] == "complete"
    for stem in ("manifest", "frames", "aggregate"):
        ext = "json" if stem == "manifest" else "csv"
        assert sha(folder / f"{stem}.{ext}") == done[f"{stem}_sha256"], stem
    assert sha(folder / "config.toml") == manifest["configuration_sha256"]
    if not compact:
        for entry in manifest["source"]["files"] + manifest["frontend_source"] + manifest["environment"]["files"]:
            assert sha(folder / entry["archive"]) == entry["sha256"], entry["archive"]
    matrix = manifest["matrix"]
    config_id = matrix["configuration"]
    assert config_id in CONFIGS
    nfft, symbols, ldpc_k, ldpc_n = CONFIGS[config_id]
    receiver = matrix["receiver"]
    plan = matching_plan(folder, manifest, config_id, receiver)
    runtime = plan["source_sha256"]
    if not compact:
        for name in RUNTIME_KEYS:
            if name in runtime:
                archive = archived_runtime_path(folder, manifest, name)
                assert normalized_sha(archive) == runtime[name], "runtime differs: " + name
    assert receiver in RECEIVERS
    assert 1 <= int(matrix["capture"]) <= 4 and 1 <= int(matrix["hydrophone"]) <= 3
    expected_frames = list(range(1, 48)) if manifest["scope"] == "full" else [1]
    expected_snrs = (manifest["configuration"]["campaign"]["snr_db"]
                     if manifest["scope"] == "full" else [0, 10, 30])
    assert matrix["frame_indices"] == expected_frames
    assert matrix["snr_db"] == expected_snrs
    modem = manifest["configuration"]["modem"]
    expected_cp = 384 if nfft == 1536 else 512
    assert modem["nc"] == nfft and modem["np"] == expected_cp
    assert modem["frame_ofdm_symbols"] == symbols
    assert modem["ldpc_k"] == ldpc_k and modem["ldpc_n"] == ldpc_n and modem["ldpc_npc"] == 14
    assert modem["ldpc_scope"] == "frame" and modem["ldpc_method"] == "frame_sparse"
    assert modem["partial_fft_parts"] == 4 and modem["partial_fft_combiner"] == "anchored"
    assert modem["joint_ici_half_width"] == 1 and modem["pilot_placement"] == "before_encoding"
    assert modem["frame_duration_s"] == 1
    geometry = manifest["geometry"]
    assert geometry["packet_samples"] == 9600 and geometry["payload_samples"] == 7680
    assert geometry["frame_seconds"] == 1.0 and geometry["fs"] == 9600
    assert geometry["chirp_samples_each"] == 480 and geometry["guard_samples_each"] == 480
    assert manifest["configuration"]["campaign"]["modem_fc"] == 25000
    acquisition = manifest.get("acquisition", {})
    pilot_guarded = acquisition.get("candidate_selector") == "excluded_frequency_pilots"
    if pilot_guarded:
        assert acquisition["relative_margin"] == 0.0
        assert acquisition["uses_payload_decisions"] is False
        assert acquisition["uses_decoder_feedback"] is False
    code = manifest["ldpc_code"]
    assert code["k"] == ldpc_k and code["n"] == ldpc_n and code["npc"] == 14
    result_rows = rows(folder / "frames.csv")
    keys = [(int(row["frame"]), float(row["snr_db"]), row["receiver"]) for row in result_rows]
    expected = set(itertools.product(expected_frames, [float(x) for x in expected_snrs], [receiver]))
    assert len(keys) == len(set(keys)) == len(expected) == matrix["frame_rows"] == done["frame_rows"]
    assert set(keys) == expected
    bits = geometry["payload_bits"]
    evaluated_rows = [row for row in result_rows if row.get("evaluated", "true") == "true"]
    assumed_rows = [row for row in result_rows if row.get("evaluated", "true") == "false"]
    early_stop = manifest.get("early_stop", {})
    if assumed_rows:
        assert early_stop.get("enabled") is True
        assert done.get("evaluated_rows") == len(evaluated_rows)
        assert done.get("assumed_zero_ber_rows") == len(assumed_rows)
        stop_snr = float(done["zero_ber_snr"])
        assert stop_snr in expected_snrs
        for snr in expected_snrs:
            group = [row for row in result_rows if float(row["snr_db"]) == float(snr)]
            if snr <= stop_snr:
                assert all(row.get("evaluated", "true") == "true" for row in group)
            else:
                assert all(row.get("evaluated") == "false" for row in group)
                assert all(float(row["assumed_from_snr_db"]) == stop_snr for row in group)
        stop_group = [row for row in result_rows if float(row["snr_db"]) == stop_snr]
        assert all(row["status"] == "decoded" and int(row["decoded_bits"]) == bits
                   and int(row["bit_errors"]) == 0 and row["frame_success"] == "true"
                   for row in stop_group)
    else:
        assert len(evaluated_rows) == len(result_rows)
        if "evaluated_rows" in done:
            assert done["evaluated_rows"] == len(result_rows)
            assert done.get("assumed_zero_ber_rows") == 0
            assert done.get("zero_ber_snr") is None
    for row in result_rows:
        evaluated = row.get("evaluated", "true") == "true"
        assert row["configuration"] == config_id
        assert int(row["capture"]) == matrix["capture"] and int(row["hydrophone"]) == matrix["hydrophone"]
        assert row["receiver"] == receiver
        assert int(row["payload_bits"]) == bits
        assert int(row["transmit_samples"]) == 9600 and float(row["transmit_seconds"]) == 1.0
        assert int(row["snapshot"]) == manifest["schedule"]["starts"][int(row["frame"]) - 1]
        if pilot_guarded and evaluated:
            assert row["data_pilots_used"] == "true"
            assert row["selected_candidate_id"] in ("original_single", "best_single", "two_arrival")
        if not compact:
            for path_key, hash_key in (("trace_file", "trace_sha256"), ("receiver_trace", "receiver_trace_sha256")):
                assert sha(folder / row[path_key]) == row[hash_key]
            lfm = read_json(folder / row["trace_file"])
            if evaluated:
                assert not lfm["cp_used"]
                assert lfm["data_pilots_used"] is pilot_guarded
                if pilot_guarded:
                    assert lfm["pilot_guard"] is not None
                    assert lfm["selected_candidate_id"] == lfm["pilot_guard"]["selected_id"] == row["selected_candidate_id"]
                assert abs(lfm["frequency_offset_hz"] - lfm["carrier_frequency_hz"] * (1 / lfm["time_scale"] - 1)) < 1e-9
                assert lfm["acquired"] == (row["acquired"] == "true")
            else:
                receiver_trace = read_json(folder / row["receiver_trace"])
                assert lfm["status"] == receiver_trace["status"] == "assumed_zero_ber"
                assert lfm["evaluated"] is receiver_trace["evaluated"] is False
                assert float(lfm["assumed_from_snr_db"]) == float(row["assumed_from_snr_db"])
        if not evaluated:
            assert row["selected_candidate_id"] == "assumed_zero_ber"
            assert row["data_pilots_used"] == "true" and row["acquired"] == "true"
            assert row["received_sha256"] == row["corrected_sha256"] == row["noise_sha256"] == ""
            assert float(row["acquisition_seconds"]) == float(row["decode_seconds"]) == 0.0
        if row["status"] == "decoded":
            assert row["acquired"] == "true" and int(row["decoded_bits"]) == bits
            assert 0 <= int(row["bit_errors"]) <= bits
            assert (row["frame_success"] == "true") == (int(row["bit_errors"]) == 0)
            if not compact and evaluated:
                assert trace_has_receiver(folder / row["receiver_trace"], receiver)
        else:
            assert row["status"] in ("decode_error", "acquisition_error")
            assert row["decoded_bits"] == "0" and row["bit_errors"] == "" and row["frame_success"] == "false"
            if row["status"] == "acquisition_error":
                assert row["acquired"] == "false"
    aggregates = rows(folder / "aggregate.csv")
    aggregate_keys = {(float(row["snr_db"]), row["receiver"]) for row in aggregates}
    assert len(aggregates) == len(aggregate_keys) == len(expected_snrs) == done["aggregate_rows"]
    assert aggregate_keys == {(float(snr), receiver) for snr in expected_snrs}
    for agg in aggregates:
        group = [r for r in result_rows if float(r["snr_db"]) == float(agg["snr_db"]) and r["receiver"] == receiver]
        total = len(group) * bits
        returned = sum(int(r["decoded_bits"]) for r in group)
        errors = sum(int(r["bit_errors"] or 0) for r in group)
        exact = sum(r["frame_success"] == "true" for r in group)
        assert int(agg["frames"]) == len(group) and int(agg["total_bits"]) == total
        assert int(agg["decoded_bits"]) == returned and int(agg["bit_errors"]) == errors
        assert int(agg["exact_frames"]) == exact
        if "evaluated_frames" in agg:
            assert int(agg["evaluated_frames"]) == sum(row.get("evaluated", "true") == "true" for row in group)
            assert int(agg["assumed_zero_ber_frames"]) == sum(row.get("evaluated", "true") == "false" for row in group)
        assert abs(float(agg["ber_lower"]) - errors / total) < 1e-12
        assert abs(float(agg["ber_upper"]) - (errors + total - returned) / total) < 1e-12
    receipt = {
        "status": "validated",
        "scope": manifest["scope"],
        "configuration": config_id,
        "capture": matrix["capture"],
        "hydrophone": matrix["hydrophone"],
        "receiver": receiver,
        "receiver_evaluations": len(result_rows),
        "executed_receiver_evaluations": len(evaluated_rows),
        "assumed_zero_ber_rows": len(assumed_rows),
        "paired_cases": len(result_rows),
        "acquisition_failures": sum(r["acquired"] == "false" for r in result_rows),
        "frames_sha256": done["frames_sha256"],
        "completion_sha256": sha(folder / "completion.json"),
    }
    if compact:
        saved = read_json(folder / "validation.json")
        assert saved["status"] == "validated" and saved["completion_sha256"] == receipt["completion_sha256"]
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", help="job folder to validate")
    parser.add_argument(
        "--compact",
        action="store_true",
        help="validate retained CSV/JSON results without archived source and traces",
    )
    args = parser.parse_args()
    print(json.dumps(validate(args.folder, compact=args.compact), indent=2))
