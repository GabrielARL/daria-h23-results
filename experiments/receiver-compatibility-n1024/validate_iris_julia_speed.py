#!/usr/bin/env python3
"""Check the saved IRIS speed evidence without running any Julia receiver."""
from __future__ import annotations

import argparse
import hashlib
import itertools
import json
import math
from pathlib import Path
import statistics

try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

HERE = Path(__file__).resolve().parent
OUTPUT = HERE / "validation/iris_julia_speed_20261213.json"
ARTIFACTS = {
    "revision": ("iris_speed_revision_20261213.toml", "4fe69d787bbd499632e72863c66c5ab2f13506362027be8006d10b548cc6d41e"),
    "followup": ("iris_speed_followup_20261213.toml", "eedaa5b2a7e8004f88c836bc6823e2015a3713361761b39b0e7c67f33580f612"),
    "allocation": ("iris_speed_allocation_20261213.toml", "4702a9f7d38e34990bbbcebd0bffdc0bef41faeb0606af55b38f340f905ff54f"),
    "rates": ("iris_speed_rates_20261213.toml", "fdea4c7f5bfa543de97e29ae4266621b3a2ba7f8379599e30eb48020f88c760f"),
    "receiver": ("iris_speed_receiver_20261213.toml", "bbfed355175e1df69663a48c580294beb7ed0c2a5a80b39c4fe24e17a3f981fa"),
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def inventory(pins, root):
    for name, expected in pins.items():
        require(Path(name).name == name, "Unsafe source inventory member")
        require(digest(root / name) == expected, f"Source changed: {root / name}")


def verify_measurements(condition, repeats):
    arms = ("native_reference", "before_optimized", "current_optimized")
    require(condition["triplets"] == repeats and condition["all_candidate_fields_words_payloads_exact"]
            and condition["all_bp_scratch_fields_exact"], "Incomplete equivalence evidence")
    orders = condition["orders"]
    require(len(orders) == repeats and all(tuple(order) in set(itertools.permutations(arms)) for order in orders),
            "Unbalanced or foreign arm order")
    for order in itertools.permutations(arms):
        require(sum(tuple(row) == order for row in orders) == repeats//6, "Order coverage changed")
    require(set(condition["measurements"]) == set(arms), "Unexpected timing arms")
    for arm, saved in condition["measurements"].items():
        samples = saved["samples"]
        require(len(samples) == repeats, "Incomplete timing samples")
        for sample in samples:
            require(all(math.isfinite(v) and v >= 0 for v in sample.values()), "Invalid timing sample")
            require(sample["seconds"] > 0 and sample["compile_seconds"] == sample["recompile_seconds"] == 0,
                    "Timed compilation or nonpositive wall time")
        for saved_key, raw_key in (("median_seconds", "seconds"), ("median_allocated_bytes", "allocated_bytes"),
                                   ("median_allocation_count", "allocation_count"), ("median_gc_seconds", "gc_seconds")):
            require(saved[saved_key] == statistics.median(sample[raw_key] for sample in samples),
                    f"Saved median differs: {arm}/{saved_key}")
    before, current, native = (condition["measurements"][key] for key in
                              ("before_optimized", "current_optimized", "native_reference"))
    require(condition["current_vs_before_speedup"] == before["median_seconds"]/current["median_seconds"]
            and condition["current_vs_native_speedup"] == native["median_seconds"]/current["median_seconds"],
            "Speed ratio differs")


def collect():
    documents = {}
    for key, (name, expected) in ARTIFACTS.items():
        path = HERE / "validation" / name
        require(digest(path) == expected, f"Evidence changed: {name}")
        documents[key] = tomllib.loads(path.read_text())
    revision, followup, allocation, rates, receiver = (documents[k] for k in ARTIFACTS)
    for document in (revision, followup):
        require(document["julia_version"] == "1.12.6" and document["julia_threads"] == document["blas_threads"] == 1,
                "Benchmark platform/thread settings differ")
        before, current = document["before_sources"], document["current_sources"]
        require(before["native"] == current["native"], "Native references differ")
        inventory(before["helpers"], Path(before["root"]))
        inventory(before["native"], Path(before["root"]) / "sources/iris")
        inventory(current["helpers"], HERE)
        inventory(current["native"], HERE / "sources/iris")
    require(revision["current_sources"] == followup["current_sources"], "Revision/followup implementation differs")
    require(digest(HERE/"iris_speed_revision_benchmark.jl") == revision["benchmark_sha256"]
            == followup["original_benchmark_sha256"], "Benchmark script changed")
    require(digest(HERE/"iris_speed_revision_followup.jl") == followup["followup_sha256"], "Followup script changed")
    require(digest(HERE/"iris_speed_receiver_fixture.jl") == revision["fixture_sha256"]
            == followup["fixture_sha256"] == rates["fixture_source_sha256"], "Fixture changed")
    expected = {f"rate_1_{denominator}_{case}_{likelihood}" for denominator in (4, 2)
                for case in ("round0_accept", "three_updates") for likelihood in ("legacy", "pilot_variance")}
    require(set(revision["conditions"]) == expected, "Benchmark condition coverage changed")
    for name, condition in revision["conditions"].items():
        verify_measurements(condition, 6)
        k = 2550 if name.startswith("rate_1_4_") else 5100
        require(condition["code_n"] == 10200 and condition["code_k"] == k
                and condition["known_message_pilot_bits"] == 510 and condition["payload_bits"] == k-526,
                "Benchmark geometry differs")
        schedule = condition["schedule"]
        stress = "three_updates" in name
        require(schedule["feedback_updates"] == (3 if stress else 0)
                and schedule["channel_fits"] == (45 if stress else 0)
                and schedule["accepted_gradient_steps"] == (360 if stress else 0)
                and schedule["decoder_calls"] == (4 if stress else 1)
                and schedule["decoder_iterations"] == (32 if stress else 1), "Unequal/excluded work")
    verify_measurements(followup["condition"], 18)
    require(followup["condition"]["waveform_sha256"] == revision["conditions"]["rate_1_4_three_updates_legacy"]["waveform_sha256"],
            "Followup changed its waveform")
    require(rates["passed"] and rates["native_sources_unchanged"] and rates["retained_results_unchanged"]
            and rates["three_feedback_updates_exercised_at_both_rates"]
            and len(rates["all_pilot_geometries"]) == 6 and len(rates["rows"]) == 14
            and receiver["passed"], "Incomplete receiver checks")
    inventory(allocation["source_pin_inventory"]["helpers"], HERE)
    inventory(allocation["source_pin_inventory"]["native"], HERE / "sources/iris")
    hot = ("objective_gradient_derivative_and_curvature", "objective_gradient_derivative_only",
           "objective_gradient_final_loss_only", "channel_metrics_reusing_output", "metrics_block_reusing_output",
           "effective_soft_reusing_workspace", "fit_workspace_reusing_existing", "native_three_term_tuple_sum")
    for fixture in allocation["fixtures"].values():
        require(fixture["objective_and_metric_results_exact"] and fixture["workspace_array_identities_reused"]
                and fixture["loss_only_derivative_buffers_untouched"], "Allocation audit changed results")
        for name, record in fixture["measurements"].items():
            require(record["inferred_return_is_concrete"] and record["inferred_return_equals_actual_type"],
                    f"Inference audit failed: {name}")
            if name in hot:
                require(record["warmed_allocated_bytes_samples"] == [0]*5, f"Warm heap allocation: {name}")
    scripts = sorted(HERE.glob("iris*.jl")) + [HERE/"validate_iris_julia_speed.py"]
    return dict(status="pass", date="2026-12-13", julia_assertions=5938, python_controller_tests=6,
                receiver_runs_in_this_check=0, validation_scope="Authenticate saved implementation/timing evidence; no population BER or peak-RSS claim.",
                source_sha256={p.name: digest(p) for p in scripts},
                evidence_sha256={name: expected for name, expected in ARTIFACTS.values()},
                benchmark_conditions=8, benchmark_timed_calls=144, followup_timed_calls=54,
                warmed_hot_kernel_bytes=0,
                quarter_legacy_stress="Initial unfavorable timing retained; 18-triplet followup approximately similar and noisy, not a claimed speedup.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    summary = collect()
    serialized = json.dumps(summary, indent=2, sort_keys=True) + "\n"
    if args.check:
        require(OUTPUT.read_text() == serialized, "Saved validation summary changed")
    else:
        with OUTPUT.open("x") as stream:
            stream.write(serialized)
    print(json.dumps(dict(status="pass", check_only=args.check, receiver_runs=0, benchmark_conditions=8,
                          julia_assertions=5938, warmed_hot_kernel_bytes=0)))
