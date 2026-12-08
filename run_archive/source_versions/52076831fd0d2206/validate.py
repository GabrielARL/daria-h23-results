#!/usr/bin/env python3
"""Validate a Red 1 repair result against its archived acquisition cases."""
import argparse
from collections import Counter
import csv
import hashlib
import itertools
import json
import math
from pathlib import Path
import statistics
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare

reference = prepare.reference
require, sha = reference.require, reference.sha


def check_row(row, archived, *, cross_platform=False, allow_cross_platform=False):
    require(row["receiver"] in prepare.RECEIVERS, "unexpected repair receiver")
    require(all(row.get("reference_" + f) == archived[f] for f in reference.HASH_FIELDS),
            "reference sample identity changed")
    surrogate = dict(row, receiver="receiver5")
    reference.check_result_row(surrogate, archived,
                               cross_platform=cross_platform and allow_cross_platform)


def check_gradient_trace(entries, receiver):
    require(isinstance(entries, list) and len(entries) == 1, "expected one frame gradient trace")
    trace = entries[0]
    require(trace.get("mode") == receiver, "gradient trace identifies another receiver")
    require(trace.get("fallback_used") is False, "joint receiver used fallback")
    require(trace.get("bp_input") == "negative_optimized_logits", "wrong joint decoder input")
    require(trace.get("ldpc_scope") == "frame" and trace.get("codewords") == 1
            and trace.get("ofdm_symbols") == 5 and trace.get("decoder_calls") == 1,
            "wrong gradient frame geometry")
    require(isinstance(trace.get("steps_attempted"), int) and trace["steps_attempted"] > 0,
            "gradient optimization did not run")
    initial, final = trace.get("initial_objective"), trace.get("final_objective")
    require(isinstance(initial, (float, int)) and isinstance(final, (float, int))
            and math.isfinite(initial) and math.isfinite(final)
            and final <= initial + 1e-9 * max(1.0, abs(initial)),
            "invalid gradient objective evidence")


def artifact(folder, name):
    path = folder / name
    require(not path.is_symlink() and path.is_file() and folder.resolve() in path.resolve().parents,
            "missing or invalid result artifact: " + name)
    return path


def check_requested_policy(manifest, expected_policy=None, expected_source=None):
    for name, value in (expected_policy or {}).items():
        require(manifest.get(name) is value, "completed panel does not satisfy requested policy: " + name)
    if expected_source is not None:
        def fingerprint(document):
            entries = document["source"]["files"] + document["frontend_source"] + document["environment"]["files"]
            return {entry["archive"]: entry["sha256"] for entry in entries}
        require(fingerprint(manifest) == fingerprint(expected_source),
                "completed panel uses another runtime source or environment")


def validate(folder, *, reference_root, compact=False, verify_inputs=False,
             expected_frames=None, expected_snrs=None, expected_policy=None, expected_source=None):
    folder, reference_root = Path(folder), Path(reference_root)
    manifest = reference.read_json(artifact(folder, "manifest.json"))
    done = reference.read_json(artifact(folder, "completion.json"))
    require(manifest["study"] == "joint_gradient_red1_repair", "wrong result study")
    require(manifest["scope"] in ("full", "partial"), "wrong result scope")
    check_requested_policy(manifest, expected_policy, expected_source)
    require(done["status"] == "complete", "result is incomplete")
    for stem, extension in (("manifest", "json"), ("frames", "csv"), ("aggregate", "csv"),
                            ("receiver_traces", "jsonl")):
        require(sha(artifact(folder, stem + "." + extension)) == done[stem + "_sha256"],
                "result hash differs: " + stem)
    matrix = manifest["matrix"]
    require(folder.name == f'{matrix["configuration"]}-red1-h{matrix["hydrophone"]}',
            "result folder identifies another panel")
    job, cases, original = prepare.load_reference(reference_root, matrix["configuration"], matrix["hydrophone"])
    require(matrix["capture"] == 1 and matrix["receivers"] == list(prepare.RECEIVERS), "wrong repair matrix")
    require(manifest["reference_job"] == job["reference_job"] and manifest["reference_hashes"] == job["reference_hashes"],
            "result uses another reference")
    require(sha(artifact(folder, "config.toml")) == manifest["configuration_sha256"] == job["reference_hashes"]["config.toml"],
            "configuration differs from archived reference")
    require(manifest["configuration"] == original["configuration"], "configuration content differs")
    require(sha(artifact(folder, "reference_cases.toml")) == manifest["reference_cases_sha256"], "reference cases changed")
    prepared = tomllib.loads((folder / "reference_cases.toml").read_text())
    expected_document = tomllib.loads(prepare.case_document(job, cases, original, reference_root))
    for field in ("cases", "reference_hashes", "reference_input", "reference_code", "configuration", "reference_job"):
        require(prepared[field] == expected_document[field], "prepared reference differs: " + field)
    require(manifest["environment"]["julia"] == "1.12.6" and manifest["environment"]["threads"] == 1,
            "wrong Julia runtime")
    require(manifest["reference_kernel"] == original["environment"]["kernel"], "wrong reference platform")
    cross_platform = manifest["environment"]["kernel"] != manifest["reference_kernel"]
    require(manifest["cross_platform"] == cross_platform and isinstance(manifest["allow_cross_platform"], bool),
            "platform policy is missing or inconsistent")
    require(len(manifest["inputs"]) == 1 and manifest["inputs"][0]["capture"] == 1
            and manifest["inputs"][0]["sha256"] == prepared["reference_input"]["sha256"], "input identity differs")
    if verify_inputs:
        require(sha(Path(manifest["inputs"][0]["path"])) == prepared["reference_input"]["sha256"], "input bytes differ")
    if not compact:
        for entry in manifest["source"]["files"] + manifest["frontend_source"] + manifest["environment"]["files"]:
            require(sha(artifact(folder, entry["archive"])) == entry["sha256"], "archived source or environment differs")
    for receiver in prepare.RECEIVERS:
        code = manifest["ldpc_codes"][receiver]
        require(all(code[k] == v for k, v in prepared["reference_code"].items()), "LDPC identity differs")
    frames, snrs = matrix["frame_indices"], matrix["snr_db"]
    if expected_frames is not None:
        require(frames == expected_frames, "completed frame selection differs from requested run")
    if expected_snrs is not None:
        require(snrs == expected_snrs, "completed SNR selection differs from requested run")
    require(frames == sorted(set(frames)) and set(frames) <= set(range(1, 48)) and frames,
            "invalid frame selection")
    require(snrs == sorted(set(snrs)) and set(snrs) <= set(range(0, 31, 2)) and snrs,
            "invalid SNR selection")
    full = frames == list(range(1, 48)) and snrs == list(range(0, 31, 2))
    require((manifest["scope"] == "full") == full, "scope does not describe the selected matrix")
    selected = {(int(r["frame"]), float(r["snr_db"])): r for r in cases
                if int(r["frame"]) in frames and float(r["snr_db"]) in snrs}
    expected = set(itertools.product(frames, snrs, prepare.RECEIVERS))
    rows = reference.read_rows(folder / "frames.csv")
    keys = [(int(r["frame"]), float(r["snr_db"]), r["receiver"]) for r in rows]
    require(len(keys) == len(set(keys)) == len(expected) == matrix["frame_rows"] == done["frame_rows"]
            and set(keys) == expected, "missing, duplicate, or extra receiver evaluations")
    raw_traces = (folder / "receiver_traces.jsonl").read_bytes().splitlines()
    require(len(raw_traces) == len(rows), "trace count differs")
    for index, row in enumerate(rows, 1):
        key = (int(row["frame"]), float(row["snr_db"]))
        require(row["configuration"] == matrix["configuration"], "wrong row configuration")
        check_row(row, selected[key], cross_platform=cross_platform,
                  allow_cross_platform=manifest["allow_cross_platform"])
        require(int(row["receiver_trace_record_line"]) == index
                and hashlib.sha256(raw_traces[index-1]).hexdigest() == row["receiver_trace_record_sha256"],
                "receiver trace record differs")
        record = json.loads(raw_traces[index-1])
        require((record["frame"], record["snr_db"], record["receiver"], record["status"]) ==
                (*key, row["receiver"], row["status"]), "receiver trace record identifies another case")
        if row["status"] == "decoded":
            check_gradient_trace(record["entries"], row["receiver"])
        if record.get("full_trace_file") and not compact:
            require(sha(artifact(folder, record["full_trace_file"])) == record["full_trace_sha256"], "full trace differs")
    counts = Counter((r["frame"], r["snr_db"]) for r in rows)
    require(set(counts.values()) == {3}, "a replay does not contain all three receivers")
    for key in counts:
        group = [r for r in rows if (r["frame"], r["snr_db"]) == key]
        for field in reference.PAIR_FIELDS:
            actual = "reference_trace_sha256" if field == "trace_sha256" else field
            require(len({r[actual] for r in group}) == 1, "receivers do not share acquisition: " + actual)
    aggregates = reference.read_rows(folder / "aggregate.csv")
    require(len(aggregates) == len(snrs) * 3 == done["aggregate_rows"], "aggregate count differs")
    require({(float(a["snr_db"]), a["receiver"]) for a in aggregates} == set(itertools.product(snrs, prepare.RECEIVERS)),
            "aggregate matrix differs")
    for agg in aggregates:
        group = [r for r in rows if float(r["snr_db"]) == float(agg["snr_db"]) and r["receiver"] == agg["receiver"]]
        total = sum(int(r["payload_bits"]) for r in group)
        returned = sum(int(r["decoded_bits"]) for r in group)
        errors = sum(int(r["bit_errors"] or 0) for r in group)
        exact = sum(r["frame_success"] == "true" for r in group)
        delivered = sum(int(r["payload_bits"]) for r in group if r["frame_success"] == "true")
        seconds = sum(float(r["transmit_seconds"]) for r in group)
        times = [float(r["decode_seconds"]) for r in group]
        expected_fields = {"frames": len(group), "total_bits": total, "decoded_bits": returned,
                           "bit_errors": errors, "exact_frames": exact, "ber_lower": errors/total,
                           "ber_upper": (errors+total-returned)/total, "psr": exact/len(group),
                           "delivered_bits": delivered, "transmit_seconds": seconds,
                           "configured_rate_bps": total/seconds, "payload_goodput_bps": delivered/seconds,
                           "decoded_frames": sum(r["status"] == "decoded" for r in group),
                           "decode_errors": sum(r["status"] != "decoded" for r in group),
                           "decode_seconds_mean": statistics.mean(times),
                           "decode_seconds_median": statistics.median(times), "decode_seconds_max": max(times)}
        if returned:
            expected_fields["decoded_ber"] = errors/returned
        else:
            require(agg["decoded_ber"] == "", "erasure-only decoded BER must be absent")
        for field, value in expected_fields.items():
            require(math.isclose(float(agg[field]), value, rel_tol=1e-12, abs_tol=1e-12), "aggregate differs: " + field)
    if manifest["baseline_check"]:
        require(sha(artifact(folder, "baseline_check.csv")) == done["baseline_check_sha256"], "baseline check changed")
        baseline = reference.read_rows(folder / "baseline_check.csv")
        require(len(baseline) == len(selected), "baseline check is incomplete")
        require({(int(r["frame"]), float(r["snr_db"])) for r in baseline} == set(selected), "baseline cases differ")
        for row in baseline:
            original_row = selected[int(row["frame"]), float(row["snr_db"])]
            for field in ("status", "bit_errors", "decoded_bits", "frame_success"):
                require(row[field] == original_row[field], "Standard baseline changed: " + field)
    exact = sum(r["sample_hashes_match"] == "true" for r in rows)
    exact_cases = sum(all(r["sample_hashes_match"] == "true" for r in rows
                          if (int(r["frame"]), float(r["snr_db"])) == key) for key in selected)
    return {"status": "validated", "study": manifest["study"], "scope": manifest["scope"],
            "configuration": matrix["configuration"], "capture": 1, "hydrophone": matrix["hydrophone"],
            "receivers": list(prepare.RECEIVERS), "receiver_evaluations": len(rows),
            "selected_cases": len(selected), "paired_cases": exact_cases, "exact_sample_rows": exact,
            "cross_platform_sample_mismatches": len(rows)-exact, "frames_sha256": done["frames_sha256"]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--reference-root", required=True, type=Path)
    parser.add_argument("--compact", action="store_true")
    parser.add_argument("--verify-inputs", action="store_true")
    parser.add_argument("--frames", help="require these comma-separated frame indices")
    parser.add_argument("--snrs", help="require these comma-separated SNR values")
    for name in ("baseline-check", "full-traces", "allow-cross-platform"):
        parser.add_argument("--expected-" + name, choices=("true", "false"))
    parser.add_argument("--expected-source", type=Path)
    args = parser.parse_args()
    print(json.dumps(validate(args.folder, reference_root=args.reference_root,
                              compact=args.compact, verify_inputs=args.verify_inputs,
                              expected_frames=[int(x) for x in args.frames.split(",")] if args.frames else None,
                              expected_snrs=[int(x) for x in args.snrs.split(",")] if args.snrs else None,
                              expected_policy={name: getattr(args, "expected_" + name) == "true"
                                  for name in ("baseline_check", "full_traces", "allow_cross_platform")
                                  if getattr(args, "expected_" + name) is not None},
                              expected_source=reference.read_json(args.expected_source) if args.expected_source else None), indent=2))
