#!/usr/bin/env python3
"""Analyze paired DARIA timing receipts without counting repeats as BER frames.

Usage: python speed_analysis.py --input RUNROOT
Only RUNROOT/summary.json and RUNROOT/REPORT.md are written. This program has
no Julia, network, campaign-control, or third-party package dependency.
"""
from __future__ import annotations

import argparse
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import random
import statistics
import tempfile
from datetime import datetime, timezone

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10, matching the repository plot tools.
    import tomli as tomllib

VARIANTS = ("speed_s1", "speed_s2", "speed_s5", "speed_s6")
PILOTS = ("p025", "p05", "p15")
SNRS = (0, 18, 30)
BITS = {"p025": 2284, "p05": 2024, "p15": 1004}
REPETITIONS = 4
TARGET_CASES = 36
BOOTSTRAP_SAMPLES = 10_000
BOOTSTRAP_SEED = 20261210
GC_POLICY = "full_gc_and_allocator_trim_before_each_arm"
IMPLEMENTATION_REVISIONS = {variant: ("s6_owned_cholmod_workspaces" if variant == "speed_s6" else "archived") for variant in VARIANTS}
WORKSPACE_REVISION = "decode_owned_julia_workspaces"
HELPER_PREFIX = "experiments/receiver-compatibility-n1024/"
ALLOWED_IMPLEMENTATION_REVISIONS = {
    variant: ({"archived", WORKSPACE_REVISION} if variant in ("speed_s1", "speed_s2") else {revision})
    for variant, revision in IMPLEMENTATION_REVISIONS.items()
}
IMPLEMENTATION_PINS = {
    "archive_source_sha256": "variant_source_hashes",
    "implementation_source_sha256": "variant_implementation_source_hashes",
    "effective_source_sha256": "variant_effective_source_hashes",
    "implementation_revision": "variant_implementation_revisions",
}


def variant_label(variant, revision=None):
    if revision == WORKSPACE_REVISION:
        return f"{variant.replace('speed_', '').upper()} (Julia workspace reuse)"
    return "S6 / SPEED-02 (workspace ownership fix)" if variant == "speed_s6" else variant


def workspace_helpers(inventory, *, plan_relative=False):
    """Select the same top-level helper inventory used by controller and adapter."""
    if not isinstance(inventory, dict):
        return {}
    prefix = "" if plan_relative else HELPER_PREFIX
    result = {}
    for name, value in inventory.items():
        if not isinstance(name, str) or not name.startswith(prefix):
            continue
        basename = name[len(prefix):]
        if "/" not in basename and "\\" not in basename and basename.startswith("daria_speed_") and basename.endswith(".jl"):
            result[HELPER_PREFIX + basename] = value
    return result


def workspace_digest(archive_sha, helpers):
    """Hash archival SHA followed by sorted helper path/SHA pairs, without separators."""
    if not valid_sha256(archive_sha) or not helpers or any(not valid_sha256(value) for value in helpers.values()):
        raise ValueError("invalid or empty workspace helper inventory")
    digest = hashlib.sha256(archive_sha.encode())
    for name, value in sorted(helpers.items()):
        digest.update(name.encode())
        digest.update(value.encode())
    return digest.hexdigest()


def report_variant_label(summary, variant):
    revision = summary.get("implementation_pins_in_plan", {}).get("variant_implementation_revisions", {}).get(variant)
    return variant_label(variant, revision)


def quantile(values, probability):
    ordered = sorted(values)
    position = (len(ordered) - 1) * probability
    low = math.floor(position)
    high = math.ceil(position)
    return ordered[low] + (ordered[high] - ordered[low]) * (position - low)


def finite_number(row, key, *, positive=False):
    value = row.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{key} must be numeric")
    if not math.isfinite(value) or value < 0 or (positive and value <= 0):
        raise ValueError(f"invalid {key}: {value}")
    return float(value)


def integer(row, key, minimum=0):
    value = row.get(key)
    if isinstance(value, bool) or not isinstance(value, int) or value < minimum:
        raise ValueError(f"invalid integer {key}: {value}")
    return value


def expected_sources(plan):
    """Accept either a TOML table or an array of source records."""
    sources = plan.get("variant_source_hashes", plan.get("sources", plan.get("source_hashes", {})))
    result = {}
    if isinstance(sources, dict):
        for variant, value in sources.items():
            result[variant] = value.get("sha256", value.get("source_sha256")) if isinstance(value, dict) else value
    elif isinstance(sources, list):
        for value in sources:
            variant = value.get("variant_id", value.get("id", value.get("variant")))
            result[variant] = value.get("sha256", value.get("source_sha256"))
    return {key: value for key, value in result.items() if key in VARIANTS and value}


def valid_sha256(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value.lower())


def source_closure(row):
    closure = row.get("source_closure")
    if not isinstance(closure, dict) or not closure or any(not valid_sha256(sha) for sha in closure.values()):
        raise ValueError("missing or invalid source_closure")
    if closure.get(row.get("source_path")) != row.get("source_sha256"):
        raise ValueError("primary source is absent from source_closure")
    if not valid_sha256(row.get("parity_source_sha256")) or not row.get("parity_backend"):
        raise ValueError("missing parity backend identity")
    for field in ("archive_source_sha256", "implementation_source_sha256", "effective_source_sha256"):
        if not valid_sha256(row.get(field)):
            raise ValueError(f"missing or invalid {field}")
    if row["archive_source_sha256"] != row["source_sha256"]:
        raise ValueError("archive provenance differs from primary source")
    revision = row.get("implementation_revision")
    if revision not in ALLOWED_IMPLEMENTATION_REVISIONS.get(row.get("variant_id"), set()):
        raise ValueError("unexpected implementation revision")
    if revision == WORKSPACE_REVISION:
        digest = workspace_digest(row["archive_source_sha256"], workspace_helpers(closure))
        if row["implementation_source_sha256"] != digest or row["effective_source_sha256"] != digest:
            raise ValueError("workspace implementation digest differs from archive/helper closure")
    elif row["variant_id"] == "speed_s6":
        if closure.get("experiments/receiver-compatibility-n1024/speed_s6_owned.jl") != row["implementation_source_sha256"]:
            raise ValueError("S6 workspace ownership helper is absent from source_closure")
        if closure.get("derived:JointCBZTemporalSpeedS6Owned") != row["effective_source_sha256"]:
            raise ValueError("S6 transformed implementation is absent from source_closure")
    elif any(row[field] != row["archive_source_sha256"] for field in ("implementation_source_sha256", "effective_source_sha256")):
        raise ValueError("an archived implementation differs from its archival source")
    return json.dumps({"closure": closure, "parity_backend": row["parity_backend"],
                       "parity_source_sha256": row["parity_source_sha256"],
                       **{field:row[field] for field in IMPLEMENTATION_PINS}}, sort_keys=True)


def validate_implementation_pins(row, plan):
    for field, mapping in IMPLEMENTATION_PINS.items():
        pins = plan.get(mapping)
        if not isinstance(pins, dict) or row.get(field) != pins.get(row.get("variant_id")):
            raise ValueError(f"{field} differs from plan")
    if row.get("implementation_revision") == WORKSPACE_REVISION:
        expected = workspace_helpers(plan.get("source_hashes"), plan_relative=True)
        actual = workspace_helpers(row.get("source_closure"))
        if not expected or actual != expected:
            raise ValueError("workspace helper closure differs from complete plan helper inventory")


def validate_memory_diagnostics(row):
    finite_number(row, "outside_timer_gc_reset_seconds")
    finite_number(row, "rss_mib_before", positive=True)
    if integer(row, "allocator_trim_result") not in (0, 1):
        raise ValueError("allocator_trim_result must be 0 or 1 on the Linux benchmark")
    for field in ("gc_live_bytes_before", "jit_bytes_before", "timed_gc_pauses",
                  "timed_gc_full_sweeps", "timed_heap_limit_full_sweeps"):
        integer(row, field)


def validate_case(record, source_pins, plan):
    if record.get("status") != "complete":
        raise ValueError(f"receipt status is {record.get('status', 'missing')}: {record.get('error', '')}")
    if record.get("schema_version") != 1:
        raise ValueError("unsupported receipt schema")
    h = integer(record, "hydrophone", 1)
    capture = integer(record, "capture", 1)
    pilot = record.get("pilot")
    snr = record.get("snr_db")
    if h not in (1, 2, 3) or capture not in (1, 2, 3, 4) or pilot not in PILOTS or snr not in SNRS:
        raise ValueError("case is outside the declared channel/pilot/SNR screen")
    if record.get("frame") != 1 or record.get("iterations") != 50 or record.get("early_stop_on_accepted") is not False:
        raise ValueError("expected frame1, fixed50 updates, early_stop_on_accepted=false")
    if not record.get("case_id") or not record.get("run_id"):
        raise ValueError("missing case/run identity")
    if record.get("gc_policy") != GC_POLICY or record.get("gc_policy") != plan.get("gc_policy"):
        raise ValueError("GC policy differs from the planned isolated warm-decode protocol")
    if record.get("julia_heap_size_hint") != plan.get("heap_size_hint"):
        raise ValueError("Julia heap hint differs from plan")
    for field in ("julia_threads", "blas_threads", "fftw_threads"):
        if integer(record, field, 1) != 1 or record[field] != plan.get(field):
            raise ValueError(f"{field} differs from the single-thread plan")
    if integer(record, "retained_pilot_contexts", 1) != 1:
        raise ValueError("expected exactly one retained pilot context")
    rows = record.get("rows", [])
    expected = set(itertools.product(VARIANTS, range(1, REPETITIONS + 1)))
    grouped = {variant: [] for variant in VARIANTS}
    seen = set()
    hashes = set()
    for row in rows:
        key = (row.get("variant_id"), row.get("repetition"))
        if key not in expected or key in seen:
            raise ValueError(f"unexpected or duplicated measured row {key}")
        seen.add(key)
        for flag in ("known_bits_valid", "numerically_valid", "budget_complete", "equivalence_passed"):
            if row.get(flag) is not True:
                raise ValueError(f"{key}: {flag} is not true")
        if row.get("iterations_run") != 50 or row.get("requested_iterations") != 50 or row.get("early_stop_on_accepted") is not False:
            raise ValueError(f"{key}: native stopping/update budget differs")
        source_closure(row)
        validate_implementation_pins(row, plan)
        validate_memory_diagnostics(row)
        for field in ("complete_adapter_seconds", "decode_seconds", "frontend_seconds", "solve_seconds", "gc_seconds", "max_abs_difference"):
            finite_number(row, field, positive=field == "complete_adapter_seconds")
        elapsed = float(row["complete_adapter_seconds"])
        components = float(row["decode_seconds"]) + float(row["frontend_seconds"])
        if not math.isclose(elapsed, components, rel_tol=1e-9, abs_tol=1e-12):
            raise ValueError(f"{key}: complete timing differs from frontend + decode")
        integer(row, "allocated_bytes")
        payload_bits = integer(row, "payload_bits", 1)
        errors = integer(row, "payload_errors")
        if payload_bits != BITS[pilot] or errors > payload_bits:
            raise ValueError(f"{key}: invalid payload denominator/errors")
        integer(row, "syndrome")
        if not isinstance(row.get("crc_valid"), bool) or not isinstance(row.get("bitwise_equal"), bool):
            raise ValueError(f"{key}: missing Boolean CRC/bitwise diagnostic")
        if integer(row, "order_position", 1) not in range(1, 5):
            raise ValueError(f"{key}: invalid measurement order position")
        for field in ("input_sha256", "source_sha256"):
            value = row.get(field, "")
            if not valid_sha256(value):
                raise ValueError(f"{key}: invalid {field}")
        hashes.add(row["input_sha256"])
        if source_pins.get(key[0], row["source_sha256"]) != row["source_sha256"]:
            raise ValueError(f"{key}: source differs from plan")
        grouped[key[0]].append(row)
    if seen != expected:
        raise ValueError(f"missing measured rows: {sorted(expected - seen)}")
    if len(hashes) != 1:
        raise ValueError("variants/repetitions did not receive identical inputs")
    for repetition in range(1, 5):
        if {row["order_position"] for row in rows if row["repetition"] == repetition} != {1, 2, 3, 4}:
            raise ValueError("measurement order is not a permutation in each repetition")
    scores = set()
    for variant, variant_rows in grouped.items():
        if {row["order_position"] for row in variant_rows} != {1, 2, 3, 4}:
            raise ValueError(f"{variant}: Latin order positions are not balanced")
        if len({row["source_sha256"] for row in variant_rows}) != 1:
            raise ValueError(f"{variant}: source changed between repetitions")
        if len({source_closure(row) for row in variant_rows}) != 1:
            raise ValueError(f"{variant}: source closure changed between repetitions")
        scores.update((row["payload_errors"], row["payload_bits"], row["syndrome"], row["crc_valid"]) for row in variant_rows)
    if len(scores) != 1:
        raise ValueError("scores differ despite a passed scientific-equivalence gate")
    warmups = record.get("warmups", [])
    if len(warmups) != len(VARIANTS) or {row.get("variant_id") for row in warmups} != set(VARIANTS):
        raise ValueError("expected exactly one excluded warmup per variant")
    for row in warmups:
        validate_memory_diagnostics(row)
        validate_implementation_pins(row, plan)
        if row.get("repetition") != 0 or row.get("input_sha256") not in hashes:
            raise ValueError("warmup input or repetition differs")
        if any(row.get(flag) is not True for flag in ("known_bits_valid", "numerically_valid", "budget_complete", "equivalence_passed")):
            raise ValueError("warmup failed a correctness gate")
        if source_closure(row) != source_closure(grouped[row["variant_id"]][0]):
            raise ValueError("warmup source closure differs from measured source")
    return {"record": record, "grouped": grouped, "channel": (h, capture), "cell": (h, capture, pilot)}


def bootstrap_pairs(cases, medians, samples=BOOTSTRAP_SAMPLES, seed=BOOTSTRAP_SEED):
    channels = sorted({case["channel"] for case in cases})
    if len(channels) < 2:
        return []
    pairs = list(itertools.combinations(VARIANTS, 2))
    block_values = {}
    for pair in pairs:
        block_values[pair] = []
        for channel in channels:
            selected = [case for case in cases if case["channel"] == channel]
            values = [math.log(medians[pair[0]][c["record"]["case_id"]] / medians[pair[1]][c["record"]["case_id"]]) for c in selected]
            block_values[pair].append((sum(values), len(values)))
    rng = random.Random(seed)
    draws = {pair: [] for pair in pairs}
    for _ in range(samples):
        indices = [rng.randrange(len(channels)) for _ in channels]
        for pair in pairs:
            blocks = [block_values[pair][index] for index in indices]
            draws[pair].append(math.exp(sum(b[0] for b in blocks) / sum(b[1] for b in blocks)))
    result = []
    # Six pairwise intervals receive a Bonferroni family-wise 95% safeguard.
    adjusted_tail = 0.05 / (2 * len(pairs))
    for (left, right), values in draws.items():
        point = math.exp(statistics.fmean(math.log(medians[left][c["record"]["case_id"]] / medians[right][c["record"]["case_id"]]) for c in cases))
        result.append({"numerator": left, "denominator": right, "elapsed_ratio": point,
                       "ci95": [quantile(values, 0.025), quantile(values, 0.975)],
                       "ci_familywise95": [quantile(values, adjusted_tail), quantile(values, 1 - adjusted_tail)]})
    return result


def oriented_ratio(pairs, numerator, denominator):
    if numerator == denominator:
        return 1.0, [1.0, 1.0], [1.0, 1.0]
    for pair in pairs:
        if (pair["numerator"], pair["denominator"]) == (numerator, denominator):
            return pair["elapsed_ratio"], pair["ci95"], pair["ci_familywise95"]
        if (pair["denominator"], pair["numerator"]) == (numerator, denominator):
            invert = lambda interval: [1 / interval[1], 1 / interval[0]]
            return 1 / pair["elapsed_ratio"], invert(pair["ci95"]), invert(pair["ci_familywise95"])
    return None, None, None


def analyze(plan, records, *, samples=BOOTSTRAP_SAMPLES, seed=BOOTSTRAP_SEED):
    source_pins = expected_sources(plan)
    valid, invalid = [], []
    seen_ids, seen_cells = set(), set()
    for filename, record in records:
        try:
            case = validate_case(record, source_pins, plan)
            case_id = record["case_id"]
            if case_id in seen_ids or case["cell"] in seen_cells:
                raise ValueError("duplicate case ID or channel/pilot cell")
            seen_ids.add(case_id)
            seen_cells.add(case["cell"])
            valid.append(case)
        except (ValueError, TypeError, KeyError) as error:
            invalid.append({"file": filename, "case_id": record.get("case_id"), "reason": str(error)})
    valid.sort(key=lambda case: case["record"]["case_id"])
    errors = []
    for key, expected in (("iterations", 50), ("repetitions", REPETITIONS), ("target_cases", TARGET_CASES)):
        if plan.get(key) != expected:
            errors.append(f"plan {key} does not match the declared screen")
    if plan.get("variants") != list(VARIANTS) or plan.get("early_stop_on_accepted") is not False:
        errors.append("plan variants or stopping policy differ from the declared screen")
    if plan.get("gc_policy") != GC_POLICY or plan.get("heap_size_hint") != "1600M":
        errors.append("plan GC policy or heap hint differs from the isolated warm-decode protocol")
    if any(plan.get(field) != 1 for field in ("julia_threads", "blas_threads", "fftw_threads")):
        errors.append("plan must use one Julia, BLAS, and FFTW thread")
    if set(source_pins) != set(VARIANTS):
        errors.append("plan does not pin all four variant source hashes")
    for field, mapping in IMPLEMENTATION_PINS.items():
        pins = plan.get(mapping, {})
        if not isinstance(pins, dict) or set(pins) != set(VARIANTS):
            errors.append(f"plan does not pin all four variants in {mapping}")
        elif field == "implementation_revision":
            if any(revision not in ALLOWED_IMPLEMENTATION_REVISIONS[variant] for variant, revision in pins.items()):
                errors.append("plan contains an unsupported implementation revision")
        elif any(not valid_sha256(value) for value in pins.values()):
            errors.append(f"plan contains an invalid SHA256 in {mapping}")
    revision_pins = plan.get("variant_implementation_revisions", {})
    for variant, revision in (revision_pins.items() if isinstance(revision_pins, dict) else ()):
        if revision == WORKSPACE_REVISION:
            try:
                digest = workspace_digest(source_pins.get(variant), workspace_helpers(plan.get("source_hashes"), plan_relative=True))
                if any(plan.get(mapping, {}).get(variant) != digest for mapping in ("variant_implementation_source_hashes", "variant_effective_source_hashes")):
                    raise ValueError("composite digest differs from plan source inventory")
            except ValueError as error:
                errors.append(f"{variant}: {error}")
    run_ids = {case["record"]["run_id"] for case in valid}
    if len(run_ids) > 1 or (run_ids and plan.get("run_id") and run_ids != {plan["run_id"]}):
        errors.append("receipt run IDs differ or do not match plan")
    planned_cases = plan.get("cases", [])
    planned = {}
    if isinstance(planned_cases, list) and planned_cases:
        planned = {case["case_id"]: case for case in planned_cases if isinstance(case, dict) and "case_id" in case}
        for case in valid:
            identity = case["record"]
            wanted = planned.get(identity["case_id"])
            if wanted is None:
                errors.append(f"unplanned case: {identity['case_id']}")
            elif any(field in wanted and identity[field] != wanted[field] for field in ("hydrophone", "capture", "pilot", "snr_db", "frame")):
                errors.append(f"case identity differs from plan: {identity['case_id']}")
        if len(planned) != TARGET_CASES:
            errors.append("plan does not contain 36 unique case identities")
    else:
        errors.append("plan case identities are missing")
    expected_ids = plan.get("expected_case_ids")
    if expected_ids is not None and (len(expected_ids) != TARGET_CASES or set(expected_ids) != set(planned)):
        errors.append("plan expected_case_ids differs from its case identities")
    expected_cells = set(itertools.product(range(1, 4), range(1, 5), PILOTS))
    complete_grid = len(valid) == TARGET_CASES and seen_cells == expected_cells
    if complete_grid:
        for pilot, snr in itertools.product(PILOTS, SNRS):
            if sum(c["record"]["pilot"] == pilot and c["record"]["snr_db"] == snr for c in valid) != 4:
                errors.append("pilot/SNR Latin screen is not balanced")
    sources = {variant: sorted({row["source_sha256"] for c in valid for row in c["grouped"][variant]}) for variant in VARIANTS}
    if any(len(hashes) > 1 for hashes in sources.values()):
        errors.append("a variant source hash changed across cases")
    closures = {variant: sorted({source_closure(row) for c in valid for row in c["grouped"][variant]}) for variant in VARIANTS}
    if any(len(values) > 1 for values in closures.values()):
        errors.append("a variant source closure or parity backend changed across cases")
    plan_digest = plan.get("_analysis_plan_sha256")
    if plan_digest is not None and any(c["record"].get("plan_sha256") != plan_digest for c in valid):
        errors.append("receipt plan hash differs from the analyzed plan")
    medians = {variant: {} for variant in VARIANTS}
    statistics_by_variant = {}
    for variant in VARIANTS:
        if not valid:
            continue
        for case in valid:
            medians[variant][case["record"]["case_id"]] = statistics.median(row["complete_adapter_seconds"] for row in case["grouped"][variant])
        times = list(medians[variant].values())
        allocations = [statistics.median(row["allocated_bytes"] for row in c["grouped"][variant]) for c in valid]
        gc_times = [statistics.median(row["gc_seconds"] for row in c["grouped"][variant]) for c in valid]
        once = [c["grouped"][variant][0] for c in valid]
        bits = sum(row["payload_bits"] for row in once)
        bit_errors = sum(row["payload_errors"] for row in once)
        statistics_by_variant[variant] = {
            "display_name": variant_label(variant, once[0]["implementation_revision"]),
            "implementation_provenance": {field:once[0][field] for field in IMPLEMENTATION_PINS},
            "cases": len(valid), "measured_decodes": len(valid) * REPETITIONS,
            "geometric_mean_case_median_seconds": math.exp(statistics.fmean(math.log(x) for x in times)),
            "mean_case_median_seconds": statistics.fmean(times),
            "median_case_median_seconds": statistics.median(times),
            "p90_case_median_seconds": quantile(times, 0.9),
            "median_case_allocated_bytes": statistics.median(allocations),
            "median_case_gc_seconds": statistics.median(gc_times),
            "unique_ber_frames": len(valid), "payload_bits": bits, "payload_errors": bit_errors,
            "ber": bit_errors / bits, "exact_payload_frames": sum(row["payload_errors"] == 0 for row in once),
            "crc_valid_frames": sum(row["crc_valid"] for row in once),
            "case_median_seconds": medians[variant], "source_sha256": sources[variant],
            "source_closures": [json.loads(value) for value in closures[variant]],
            "median_case_decode_seconds": statistics.median(statistics.median(row["decode_seconds"] for row in c["grouped"][variant]) for c in valid),
            "median_case_frontend_seconds": statistics.median(statistics.median(row["frontend_seconds"] for row in c["grouped"][variant]) for c in valid),
            "median_case_solve_seconds": statistics.median(statistics.median(row["solve_seconds"] for row in c["grouped"][variant]) for c in valid),
            "median_case_outside_timer_gc_reset_seconds": statistics.median(statistics.median(row["outside_timer_gc_reset_seconds"] for row in c["grouped"][variant]) for c in valid),
            "median_case_gc_live_bytes_before": statistics.median(statistics.median(row["gc_live_bytes_before"] for row in c["grouped"][variant]) for c in valid),
            "median_case_jit_bytes_before": statistics.median(statistics.median(row["jit_bytes_before"] for row in c["grouped"][variant]) for c in valid),
            "median_case_rss_mib_before": statistics.median(statistics.median(row["rss_mib_before"] for row in c["grouped"][variant]) for c in valid),
            "measured_timed_gc_pauses": sum(row["timed_gc_pauses"] for c in valid for row in c["grouped"][variant]),
            "measured_timed_gc_full_sweeps": sum(row["timed_gc_full_sweeps"] for c in valid for row in c["grouped"][variant]),
            "measured_timed_heap_limit_full_sweeps": sum(row["timed_heap_limit_full_sweeps"] for c in valid for row in c["grouped"][variant]),
            "allocator_trim_result_counts": {str(outcome):sum(row["allocator_trim_result"] == outcome for c in valid for row in c["grouped"][variant]) for outcome in (0, 1)},
        }
    pairs = bootstrap_pairs(valid, medians, samples, seed) if valid else []
    complete = complete_grid and not invalid and not errors
    observed = min(statistics_by_variant, key=lambda v: statistics_by_variant[v]["geometric_mean_case_median_seconds"]) if statistics_by_variant else None
    winner = None
    joint_best = []
    if complete:
        faster = lambda a, b: oriented_ratio(pairs, a, b)[2][1] < 1.0
        winners = [v for v in VARIANTS if all(v == other or faster(v, other) for other in VARIANTS)]
        winner = winners[0] if len(winners) == 1 else None
        joint_best = [v for v in VARIANTS if not any(v != other and faster(other, v) for other in VARIANTS)]
    return {
        "schema_version": 1, "run_id": plan.get("run_id"),
        "status": "complete" if complete else "partial_or_invalid",
        "scope": "36-case representative N=1024, rate=1/4 isolated warm-decode latency screen; fixed 50 updates; early exit disabled; not continuous campaign throughput or a full BER campaign",
        "gc_policy": plan.get("gc_policy"), "heap_size_hint": plan.get("heap_size_hint"),
        "expected_cases": TARGET_CASES, "valid_complete_cases": len(valid),
        "valid_case_ids": [c["record"]["case_id"] for c in valid],
        "measured_rows_used": len(valid) * len(VARIANTS) * REPETITIONS,
        "unique_ber_frames_per_variant": len(valid), "repetitions": REPETITIONS,
        "channels_used": [list(x) for x in sorted({c["channel"] for c in valid})],
        "invalid_or_incomplete_receipts": invalid, "analysis_errors": errors,
        "sources_pinned_in_plan": source_pins, "variants": statistics_by_variant,
        "implementation_pins_in_plan": {mapping:plan.get(mapping, {}) for mapping in IMPLEMENTATION_PINS.values()},
        "fastest_observed": observed, "unique_winner": winner, "joint_best": joint_best,
        "winner_eligible": complete,
        "winner_rule": "all 36 cases pass; upper family-wise 95% paired elapsed-ratio CI below 1 against every competitor",
        "bootstrap": {"unit": "hydrophone/capture channel block, preserving its pilot cases and paired variants",
                      "blocks": len({c["channel"] for c in valid}), "samples": samples, "seed": seed,
                      "pairwise_comparisons": 6, "multiplicity": "Bonferroni family-wise 95% intervals"},
        "pairwise_elapsed_ratios": pairs,
        "limitations": ["Warmups are excluded; four timing repeats contribute one BER frame per case.",
                        "Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. This measures isolated warm-decode latency, not continuous campaign throughput.",
                        "Pretrial GC/trim duration is reported separately; natural GC during the timed frontend and decoder remains included.",
                        "S6 / SPEED-02 includes the workspace ownership fix for CHOLMOD handles while preserving the archived objective and equations. Its timing describes that pinned implementation, not the earlier implementation with lost native handles.",
                        "The three SNRs are Latin-assigned across channel/pilot cases, not a full channel×pilot×SNR grid.",
                        "Channel-block bootstrap is conditional on this screen; hydrophones within a Red capture may be correlated.",
                        "Elapsed time describes the recorded machine/load; the existing campaign can cause contention.",
                        "Allocation totals measure bytes allocated, not peak resident memory."],
    }


def markdown(summary):
    lines = ["# DARIA S1/S2/S5/S6 isolated warm-decode latency", "",
             f"**Coverage: {summary['valid_complete_cases']}/{TARGET_CASES} valid complete cases.** Four measured repeats per variant/case; warmups excluded.", "",
             "N=1024, rate=1/4; Red1–4 × H1–3 × pilots 2.5%, 5%, 15%. SNR 0, 18, 30 dB are Latin-assigned. Every solve uses 50 updates with early exit disabled. This is a representative screen, not a full BER campaign.", "",
             "The primary timing includes the common frontend and complete decoder adapter. Capture reconstruction, source loading, immutable plans, scoring, and validation are excluded.", ""]
    lines += ["**This measures isolated warm-decode latency, not continuous campaign throughput.** Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. Their duration is recorded separately; natural GC inside the timed calls remains included.", "",
              f"The plan uses a `{summary['heap_size_hint']}` Julia heap hint and one Julia, BLAS, and FFTW thread. Each receipt must match these settings and the `{GC_POLICY}` policy.", ""]
    lines += ["**S6 / SPEED-02 (workspace ownership fix)** is registered as `speed_s6` in this run. It preserves the archived cost function and numerical equations while owning and releasing the CHOLMOD solve workspaces. The archive, ownership helper, and effective transformed source have separate pinned hashes. These timings do not describe the earlier implementation that lost native workspace handles.", ""]
    workspace_variants = [variant for variant, revision in summary.get("implementation_pins_in_plan", {}).get("variant_implementation_revisions", {}).items() if revision == WORKSPACE_REVISION]
    if workspace_variants:
        names = ", ".join(report_variant_label(summary, variant) for variant in workspace_variants)
        lines += [f"**{names}** use the plan's newer workspace implementations. Their implementation and effective-source hashes are composite digests of the archival source hash and the complete sorted helper path/hash inventory. Every helper must match the pinned plan. These results do not reuse the archived S1/S2 implementation timings from run006.", ""]
    if not summary["winner_eligible"]:
        lines += ["**No winner is declared:** coverage or validation is incomplete. The values below are descriptive results on the same valid cases for every variant.", ""]
    elif summary["unique_winner"]:
        lines += [f"**Fastest with statistical separation on this screen: {report_variant_label(summary, summary['unique_winner'])}.** Its paired elapsed-ratio upper confidence bound is below 1 against all three competitors.", ""]
    else:
        names = ", ".join(report_variant_label(summary, x) for x in summary["joint_best"])
        lines += [f"**No unique speed winner.** The statistically unresolved leading set is {names}.", ""]
    if summary["variants"]:
        lines += ["| Variant | Geometric mean of case medians (ms) | Median (ms) | P90 (ms) | Speedup vs S1 [95% CI] | Allocated MiB | BER |",
                  "|---|---:|---:|---:|---|---:|---:|"]
        ranked = sorted(summary["variants"], key=lambda v: summary["variants"][v]["geometric_mean_case_median_seconds"])
        for variant in ranked:
            row = summary["variants"][variant]
            ratio, interval, _ = oriented_ratio(summary["pairwise_elapsed_ratios"], "speed_s1", variant)
            speed = "pending" if ratio is None else f"{ratio:.3f}× [{interval[0]:.3f}, {interval[1]:.3f}]"
            lines.append(f"| {row['display_name']} | {1000*row['geometric_mean_case_median_seconds']:.3f} | {1000*row['median_case_median_seconds']:.3f} | {1000*row['p90_case_median_seconds']:.3f} | {speed} | {row['median_case_allocated_bytes']/2**20:.3f} | {100*row['ber']:.6f}% |")
        one = next(iter(summary["variants"].values()))
        lines += ["", f"Each variant's BER uses **{one['unique_ber_frames']} unique frames and {one['payload_bits']:,} payload bits**. Timing repetitions are never counted as additional BER observations.", ""]
        lines += ["| Variant | Frontend median (ms) | Decoder median (ms) | Solver median (ms) | GC median (ms) |",
                  "|---|---:|---:|---:|---:|"]
        for variant in ranked:
            row = summary["variants"][variant]
            lines.append(f"| {row['display_name']} | {1000*row['median_case_frontend_seconds']:.3f} | {1000*row['median_case_decode_seconds']:.3f} | {1000*row['median_case_solve_seconds']:.3f} | {1000*row['median_case_gc_seconds']:.3f} |")
        lines += ["", "Component medians are computed separately and need not sum to the median total. Solver time is contained within decoder time; GC time is contained within total time.", ""]
        lines += ["| Variant | Excluded pretrial GC/trim median (ms) | Live GC heap before (MiB) | JIT before (MiB) | RSS before (MiB) | Timed GC pauses / full sweeps / heap-limit full sweeps |",
                  "|---|---:|---:|---:|---:|---|"]
        for variant in ranked:
            row = summary["variants"][variant]
            lines.append(f"| {row['display_name']} | {1000*row['median_case_outside_timer_gc_reset_seconds']:.3f} | {row['median_case_gc_live_bytes_before']/2**20:.3f} | {row['median_case_jit_bytes_before']/2**20:.3f} | {row['median_case_rss_mib_before']:.3f} | {row['measured_timed_gc_pauses']} / {row['measured_timed_gc_full_sweeps']} / {row['measured_timed_heap_limit_full_sweeps']} |")
        lines += ["", "Pretrial memory values are medians of per-case medians. GC event counts sum all measured repeats and exclude warmups. RSS before a trial is not peak RSS. Allocator trim return values are retained in `summary.json` and the receipts; zero means no memory was released by that call.", ""]
    lines += [f"Confidence intervals use {summary['bootstrap']['samples']:,} paired channel-block resamples (seed {summary['bootstrap']['seed']}). The displayed intervals are nominal 95%; winner selection uses conservative family-wise 95% intervals across all six pairs.", ""]
    if summary["invalid_or_incomplete_receipts"] or summary["analysis_errors"]:
        lines += ["## Pending or failed checks", ""]
        lines += [f"- `{item['file']}`: {item['reason']}" for item in summary["invalid_or_incomplete_receipts"]]
        lines += [f"- {error}" for error in summary["analysis_errors"]]
        lines.append("")
    lines += ["## Interpretation", ""] + [f"- {text}" for text in summary["limitations"]]
    lines += ["", "Source hashes, per-case medians, paired ratios, and coverage diagnostics are retained in `summary.json`.", ""]
    return "\n".join(lines)


def atomic_write(path, text):
    path = Path(path)
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent, prefix=path.name + ".", suffix=".tmp", delete=False) as handle:
        temporary = Path(handle.name)
        handle.write(text)
    try:
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def synthetic_test():
    records = []
    factors = dict(zip(VARIANTS, (1.0, 0.8, 0.6, 0.4)))
    for h, capture, pilot in itertools.product(range(1, 4), range(1, 5), PILOTS):
        snr = SNRS[(capture + h + PILOTS.index(pilot)) % 3]
        identity = f"{pilot}-snr{snr:02d}-red{capture}-h{h}-f01"
        rows = []
        for repetition, variant in itertools.product(range(1, 5), VARIANTS):
            total = (1 + h / 10 + capture / 100) * factors[variant] * (1 + repetition / 1000)
            archive_sha = str(VARIANTS.index(variant))*64
            implementation_sha = "b"*64 if variant == "speed_s6" else archive_sha
            effective_sha = "c"*64 if variant == "speed_s6" else archive_sha
            closure = {variant + ".jl": archive_sha}
            if variant == "speed_s6":
                closure.update({"experiments/receiver-compatibility-n1024/speed_s6_owned.jl":implementation_sha,
                                "derived:JointCBZTemporalSpeedS6Owned":effective_sha})
            rows.append(dict(variant_id=variant, repetition=repetition,
                order_position=(VARIANTS.index(variant) + repetition - 1) % 4 + 1,
                complete_adapter_seconds=total, decode_seconds=total*.9, frontend_seconds=total*.1,
                solve_seconds=total*.8, gc_seconds=0.0, allocated_bytes=1000,
                payload_errors=2, payload_bits=BITS[pilot], syndrome=0, crc_valid=False,
                known_bits_valid=True, numerically_valid=True, budget_complete=True,
                iterations_run=50, requested_iterations=50, early_stop_on_accepted=False,
                outside_timer_gc_reset_seconds=.02, allocator_trim_result=1,
                gc_live_bytes_before=1000000, jit_bytes_before=2000000, rss_mib_before=100.0,
                timed_gc_pauses=2, timed_gc_full_sweeps=1, timed_heap_limit_full_sweeps=0,
                equivalence_passed=True, bitwise_equal=True, max_abs_difference=0.0,
                input_sha256="a"*64, source_sha256=archive_sha,
                archive_source_sha256=archive_sha, implementation_source_sha256=implementation_sha,
                effective_source_sha256=effective_sha, implementation_revision=IMPLEMENTATION_REVISIONS[variant],
                source_path=variant + ".jl", source_closure=closure,
                parity_backend="synthetic_exact", parity_source_sha256="f"*64))
        warmups = [dict(row, repetition=0) for row in rows[:4]]
        records.append((identity + ".toml", dict(schema_version=1,run_id="synthetic",case_id=identity,
            status="complete",hydrophone=h,capture=capture,pilot=pilot,snr_db=snr,frame=1,
            iterations=50,early_stop_on_accepted=False,rows=rows,warmups=warmups,
            gc_policy=GC_POLICY,julia_heap_size_hint="1600M",retained_pilot_contexts=1,
            julia_threads=1,blas_threads=1,fftw_threads=1)))
    plan = {"run_id":"synthetic", "iterations":50, "repetitions":4, "target_cases":36,
            "variants":list(VARIANTS), "early_stop_on_accepted":False,
            "gc_policy":GC_POLICY, "heap_size_hint":"1600M",
            "julia_threads":1,"blas_threads":1,"fftw_threads":1,
            "variant_source_hashes":{v:str(i)*64 for i,v in enumerate(VARIANTS)},
            "variant_implementation_source_hashes":{v:"b"*64 if v=="speed_s6" else str(i)*64 for i,v in enumerate(VARIANTS)},
            "variant_effective_source_hashes":{v:"c"*64 if v=="speed_s6" else str(i)*64 for i,v in enumerate(VARIANTS)},
            "variant_implementation_revisions":dict(IMPLEMENTATION_REVISIONS),
            "cases":[{key:record[key] for key in ("case_id","hydrophone","capture","pilot","snr_db","frame")} for _,record in records]}
    result = analyze(plan, records, samples=300)
    assert result["unique_winner"] == "speed_s6" and result["winner_eligible"]
    assert result["variants"]["speed_s1"]["payload_bits"] == 63_744
    assert result["variants"]["speed_s1"]["payload_errors"] == 72
    assert result["measured_rows_used"] == 576
    assert result["variants"]["speed_s1"]["measured_timed_gc_pauses"] == 288
    assert result["variants"]["speed_s1"]["median_case_outside_timer_gc_reset_seconds"] == .02
    assert "63,744 payload bits" in markdown(result)
    assert "speed_s6" in markdown(result)
    assert "not continuous campaign throughput" in markdown(result)
    assert "S6 / SPEED-02 (workspace ownership fix)" in markdown(result)
    assert result["variants"]["speed_s6"]["implementation_provenance"]["implementation_revision"] == "s6_owned_cholmod_workspaces"
    assert not analyze(plan, records[:-1], samples=100)["winner_eligible"]
    assert not analyze(plan, records + records[:1], samples=100)["winner_eligible"]
    assert not analyze({}, records, samples=100)["winner_eligible"]
    broken = json.loads(json.dumps(records))
    broken[0][1]["rows"][0]["equivalence_passed"] = False
    assert not analyze(plan, broken, samples=100)["winner_eligible"]
    for field, value in (("gc_policy", "legacy_natural_gc"), ("julia_heap_size_hint", "1000M"),
                         ("julia_threads", 2), ("retained_pilot_contexts", 2)):
        broken = json.loads(json.dumps(records))
        broken[0][1][field] = value
        assert not analyze(plan, broken, samples=100)["winner_eligible"], field
    for field, value in (("outside_timer_gc_reset_seconds", -1), ("allocator_trim_result", -1),
                         ("gc_live_bytes_before", None), ("timed_gc_full_sweeps", 1.5)):
        broken = json.loads(json.dumps(records))
        broken[0][1]["rows"][0][field] = value
        assert not analyze(plan, broken, samples=100)["winner_eligible"], field
    for field in IMPLEMENTATION_PINS:
        broken = json.loads(json.dumps(records))
        broken[0][1]["rows"][3][field] = "archived" if field=="implementation_revision" else "d"*64
        assert not analyze(plan, broken, samples=100)["winner_eligible"], field
    for key in ("experiments/receiver-compatibility-n1024/speed_s6_owned.jl", "derived:JointCBZTemporalSpeedS6Owned"):
        broken = json.loads(json.dumps(records))
        del broken[0][1]["warmups"][3]["source_closure"][key]
        assert not analyze(plan, broken, samples=100)["winner_eligible"], key
    missing_pin_plan = dict(plan)
    missing_pin_plan.pop("variant_effective_source_hashes")
    assert not analyze(missing_pin_plan, records, samples=100)["winner_eligible"]
    altered = json.loads(json.dumps(records))
    for row in altered[0][1]["rows"] + altered[0][1]["warmups"]:
        if row["variant_id"] == "speed_s6":
            row["source_closure"]["dependency.jl"] = "e"*64
    assert "a variant source closure or parity backend changed across cases" in analyze(plan, altered, samples=100)["analysis_errors"]
    tied = json.loads(json.dumps(records))
    for _, receipt in tied:
        for row in receipt["rows"]:
            scale = factors[row["variant_id"]]
            for metric in ("complete_adapter_seconds","decode_seconds","frontend_seconds","solve_seconds"):
                row[metric] /= scale
    tie_result = analyze(plan, tied, samples=100)
    assert tie_result["unique_winner"] is None and len(tie_result["joint_best"]) == 4
    synthetic_workspace_test(plan, records)
    print("SPEED_ANALYSIS_TEST_PASS: paired statistics, coverage/gates, GC diagnostics, historical revisions, S1/S2 composite workspace provenance and tamper rejection")


def synthetic_workspace_test(historical_plan, historical_records):
    plan = json.loads(json.dumps(historical_plan))
    records = json.loads(json.dumps(historical_records))
    plan["source_hashes"] = {"daria_speed_backend.jl":"4"*64,
                             "daria_speed_workspace.jl":"5"*64,
                             "daria_speed_channel_numeric.jl":"6"*64}
    helpers = workspace_helpers(plan["source_hashes"], plan_relative=True)
    for variant in ("speed_s1", "speed_s2"):
        digest = workspace_digest(plan["variant_source_hashes"][variant], helpers)
        plan["variant_implementation_revisions"][variant] = WORKSPACE_REVISION
        for mapping in ("variant_implementation_source_hashes", "variant_effective_source_hashes"):
            plan[mapping][variant] = digest
        for _, case in records:
            for row in case["rows"] + case["warmups"]:
                if row["variant_id"] == variant:
                    row["implementation_revision"] = WORKSPACE_REVISION
                    row["implementation_source_sha256"] = digest
                    row["effective_source_sha256"] = digest
                    row["source_closure"].update(helpers)
                    assert digest not in row["source_closure"].values()
    result = analyze(plan, records, samples=100)
    assert result["winner_eligible"] and result["unique_winner"] == "speed_s6"
    assert result["variants"]["speed_s1"]["display_name"] == "S1 (Julia workspace reuse)"
    assert "S2 (Julia workspace reuse)" in markdown(result)
    assert "complete sorted helper path/hash inventory" in markdown(result)
    assert not analyze(plan, records[:-1], samples=100)["winner_eligible"]

    # A helper modification invalidates the aggregate, even though the plan's
    # aggregate SHA was copied verbatim into the measured row.
    broken = json.loads(json.dumps(records))
    broken[0][1]["rows"][0]["source_closure"][HELPER_PREFIX+"daria_speed_workspace.jl"] = "7"*64
    assert not analyze(plan, broken, samples=100)["winner_eligible"]

    # Recomputing a consistent aggregate after omitting a helper is insufficient:
    # the full plan source inventory still requires that omitted file.
    omitted_records = json.loads(json.dumps(records))
    omitted_plan = json.loads(json.dumps(plan))
    omitted_helpers = dict(helpers)
    omitted_helpers.pop(HELPER_PREFIX+"daria_speed_workspace.jl")
    variant = "speed_s1"
    digest = workspace_digest(plan["variant_source_hashes"][variant], omitted_helpers)
    for mapping in ("variant_implementation_source_hashes", "variant_effective_source_hashes"):
        omitted_plan[mapping][variant] = digest
    for _, case in omitted_records:
        for row in case["rows"] + case["warmups"]:
            if row["variant_id"] == variant:
                row["source_closure"].pop(HELPER_PREFIX+"daria_speed_workspace.jl")
                row["implementation_source_sha256"] = digest
                row["effective_source_sha256"] = digest
    assert not analyze(omitted_plan, omitted_records, samples=100)["winner_eligible"]

    # The same digest rules apply to excluded warmups and cannot be relaxed by
    # inventing a revision label, changing helper names, or removing plan pins.
    broken = json.loads(json.dumps(records))
    broken[0][1]["warmups"][1]["effective_source_sha256"] = "e"*64
    assert not analyze(plan, broken, samples=100)["winner_eligible"]
    unsupported = json.loads(json.dumps(plan))
    unsupported["variant_implementation_revisions"]["speed_s1"] = "unregistered_workspace"
    assert not analyze(unsupported, records, samples=100)["winner_eligible"]
    missing = json.loads(json.dumps(plan))
    missing.pop("source_hashes")
    assert not analyze(missing, records, samples=100)["winner_eligible"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, help="run directory containing plan.toml and cases/*.toml")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        synthetic_test()
        return
    if args.input is None:
        parser.error("--input is required unless --self-test is selected")
    root = args.input.resolve()
    plan_path = root / "plan.toml"
    plan_bytes = plan_path.read_bytes()
    plan = tomllib.loads(plan_bytes.decode("utf-8"))
    plan["_analysis_plan_sha256"] = hashlib.sha256(plan_bytes).hexdigest()
    records = []
    for path in sorted((root / "cases").glob("*.toml")):
        try:
            record = tomllib.loads(path.read_text(encoding="utf-8"))
        except (ValueError, UnicodeError) as error:
            record = {"status":"unreadable", "error":str(error)}
        records.append((str(path.relative_to(root)), record))
    summary = analyze(plan, records)
    summary.update(created_utc=datetime.now(timezone.utc).isoformat(),
                   plan_sha256=hashlib.sha256(plan_bytes).hexdigest(),
                   analysis_source_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest())
    atomic_write(root / "summary.json", json.dumps(summary, indent=2, allow_nan=False) + "\n")
    atomic_write(root / "REPORT.md", markdown(summary))
    print(json.dumps({key:summary[key] for key in ("status","valid_complete_cases","expected_cases","fastest_observed","unique_winner","joint_best")}))


if __name__ == "__main__":
    main()
