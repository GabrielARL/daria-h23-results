#!/usr/bin/env python3
"""Authenticate EXP-04 memory experiments and compare paired resource measurements."""
import argparse
import json
import math
from pathlib import Path
import re
import statistics
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from benchmark import ANCHORS, digest, write_json  # noqa: E402
from grid_common import read_case  # noqa: E402

VARIABLE_FIELDS = frozenset({
    "decode_seconds", "allocated_bytes", "case_seconds", "rss_after_case_kib",
    "rss_after_gc_kib", "worker_sha256", "job_sha256", "memory_overlay_sha256",
})
CANONICAL_CASES = {(curve, frame, snr) for curve in ANCHORS
                   for frame, snr in ((1, 18), (1, 0), (1, 30), (2, 0), (2, 18), (2, 30))}


def key(row):
    return row["curve_id"], row["frame"], row["snr_db"]


def label(case):
    return f"{case[0]}/f{case[1]}_s{int(case[2])}"


def numeric(value, name):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        raise ValueError("Invalid resource measurement: " + name)
    return value


def load_run(case_root, profile_root, resource_file):
    report_path = profile_root / "report.toml"
    report = tomllib.loads(report_path.read_text())
    if report["status"] != "complete":
        raise ValueError("Incomplete profile: " + str(profile_root))
    profiles = {key(row): row for row in report["case_metrics"]}
    if len(profiles) != len(report["case_metrics"]):
        raise ValueError("Duplicate profile case")
    rows, paths, artifacts = {}, {}, {"report.toml": digest(report_path)}
    for receipt in sorted(case_root.glob("*/*/completion.toml")):
        row = read_case(receipt.parent, worker_sha=report["worker_sha256"])
        case = key(row)
        if case in rows:
            raise ValueError("Duplicate native receipt: " + label(case))
        if row["numerical_status"] != "passed" or row["job_sha256"] != report["job_sha256"]:
            raise ValueError("Numerical/provenance guard failed: " + label(case))
        relative = label(case)
        if str(receipt.parent.relative_to(case_root)) != relative:
            raise ValueError("Receipt directory differs: " + str(receipt))
        profile_file = profile_root / (relative + ".toml")
        profile = tomllib.loads(profile_file.read_text())
        if case not in profiles or profile != profiles[case]:
            raise ValueError("Per-case profile differs from final report: " + relative)
        if profile["worker_sha256"] != report["worker_sha256"] or profile["profiler_sha256"] != report["profiler_sha256"]:
            raise ValueError("Profile provenance differs: " + relative)
        if profile["configuration"] != row["configuration"]:
            raise ValueError("Profile configuration differs: " + relative)
        index = profile["case_index_for_configuration"]
        if not isinstance(index, int) or index < 1 or profile["warmup"] != (index == 1):
            raise ValueError("Warmup classification differs: " + relative)
        expected_sampling = index == report["profile_case_index"] and report["sample_rate"] > 0
        if profile["allocation_sampling_enabled"] != expected_sampling:
            raise ValueError("Sampling classification differs: " + relative)
        for phase in ("before_case", "after_case", "after_full_gc"):
            for field in ("heap_live_bytes", "VmRSS_kib", "VmHWM_kib", "VmStk_kib", "VmSwap_kib"):
                numeric(profile[phase][field], phase + "." + field)
            if profile[phase]["VmSwap_kib"] != 0:
                raise ValueError("Swapped memory observed: " + relative)
        for field in ("full_case_seconds", "full_case_allocated_bytes", "full_case_gc_seconds", "full_case_allocation_count"):
            numeric(profile[field], field)
        rows[case], paths[case] = row, receipt.parent
        artifacts["cases/" + relative + "/completion.toml"] = digest(receipt)
        artifacts["cases/" + relative + "/trace.json"] = row["trace_sha256"]
        artifacts["profile/" + relative + ".toml"] = digest(profile_file)
    if set(rows) != set(profiles) or len(rows) != report["cases"]:
        raise ValueError("Native/profile population differs")
    for config in {row["configuration"] for row in profiles.values()}:
        indices = sorted(row["case_index_for_configuration"] for row in profiles.values()
                         if row["configuration"] == config)
        if indices != list(range(1, len(indices)+1)):
            raise ValueError("Configuration case indices differ: " + config)
    all_profiles = {str(path.relative_to(profile_root)) for path in profile_root.glob("*/*.toml")}
    if all_profiles != {label(case) + ".toml" for case in profiles}:
        raise ValueError("Unexpected per-case profile files")
    resources = {}
    for line in resource_file.read_text().splitlines():
        match = re.match(r"\s*(.+?):\s+(.+)$", line)
        if match:
            resources[match[1]] = match[2]
    for name in ("Exit status", "Swaps"):
        if int(resources[name]) != 0:
            raise ValueError("Nonzero resource guard: " + name)
    numeric(int(resources["Maximum resident set size (kbytes)"]), "process_peak_rss_kib")
    artifacts["resources.txt"] = digest(resource_file)
    return dict(rows=rows, paths=paths, profiles=profiles, report=report,
                resources=resources, artifacts=artifacts)


def scientific_row(row):
    return {field: value for field, value in row.items() if field not in VARIABLE_FIELDS}


def trend(profiles):
    ordered = sorted(profiles, key=lambda row: row["case_index_for_configuration"])
    xs = [row["case_index_for_configuration"] for row in ordered]
    ys = [row["after_full_gc"]["VmRSS_kib"] for row in ordered]
    mean_x, mean_y = statistics.mean(xs), statistics.mean(ys)
    variance = sum((x - mean_x)**2 for x in xs)
    slope = sum((x - mean_x)*(y - mean_y) for x, y in zip(xs, ys)) / variance if variance else 0
    return dict(case_indices=xs, rss_kib=ys, first_kib=ys[0], last_kib=ys[-1],
                first_to_last_growth_kib=ys[-1]-ys[0], range_kib=max(ys)-min(ys),
                slope_kib_per_case=slope, strictly_increasing=all(b > a for a, b in zip(ys, ys[1:])))


def summary(run, selected):
    result = {}
    configs = sorted({row["configuration"] for row in run["rows"].values()})
    for config in configs:
        cases = sorted(case for case in selected if run["rows"][case]["configuration"] == config)
        if not cases:
            raise ValueError("No paired warm unsampled cases: " + config)
        rows = [run["rows"][case] for case in cases]
        profiles = [run["profiles"][case] for case in cases]
        metrics = {
            "solver_allocated_bytes": [row["allocated_bytes"] for row in rows],
            "solver_seconds": [row["decode_seconds"] for row in rows],
            "full_case_allocated_bytes": [row["full_case_allocated_bytes"] for row in profiles],
            "full_case_allocation_count": [row["full_case_allocation_count"] for row in profiles],
            "full_case_seconds": [row["full_case_seconds"] for row in profiles],
            "full_case_gc_seconds": [row["full_case_gc_seconds"] for row in profiles],
            "post_gc_live_heap_bytes": [row["after_full_gc"]["heap_live_bytes"] for row in profiles],
            "post_gc_rss_kib": [row["after_full_gc"]["VmRSS_kib"] for row in profiles],
            "stack_mapping_kib": [row["after_full_gc"]["VmStk_kib"] for row in profiles],
            "process_hwm_after_case_kib": [row["after_case"]["VmHWM_kib"] for row in profiles],
        }
        result[config] = dict(cases=[label(case) for case in cases], count=len(cases),
            medians={name: statistics.median(values) for name, values in metrics.items()},
            post_gc_rss_trend=trend(profiles))
    return result


def compare(baseline, candidate, extended_grid=False, max_post_gc_growth_mib=None):
    if baseline["report"]["profiler_sha256"] != candidate["report"]["profiler_sha256"]:
        raise ValueError("Profiling implementation differs")
    if set(baseline["rows"]) != set(candidate["rows"]):
        raise ValueError("Baseline/candidate case populations differ")
    population = set(baseline["rows"])
    if (not extended_grid and population != CANONICAL_CASES) or (extended_grid and not CANONICAL_CASES <= population):
        raise ValueError("Canonical 18-case gate coverage differs")
    selected, excluded = set(), []
    for case in sorted(population):
        left, right = scientific_row(baseline["rows"][case]), scientific_row(candidate["rows"][case])
        changed = sorted(field for field in left.keys() | right.keys()
                         if field not in left or field not in right or left[field] != right[field])
        if changed:
            raise ValueError("Scientific receipt differs: " + label(case) + ": " + ", ".join(changed))
        if (baseline["paths"][case] / "trace.json").read_bytes() != (candidate["paths"][case] / "trace.json").read_bytes():
            raise ValueError("Trace bytes differ: " + label(case))
        bp, cp = baseline["profiles"][case], candidate["profiles"][case]
        if bp["case_index_for_configuration"] != cp["case_index_for_configuration"]:
            raise ValueError("Case order differs: " + label(case))
        reasons = []
        if bp["warmup"] or cp["warmup"]:
            reasons.append("warmup")
        if bp["allocation_sampling_enabled"] or cp["allocation_sampling_enabled"]:
            reasons.append("allocation_sampling_overhead")
        if reasons:
            excluded.append(dict(case=label(case), reasons=reasons))
        else:
            selected.add(case)
    before, after = summary(baseline, selected), summary(candidate, selected)
    changes = {}
    for config in before:
        changes[config] = {}
        for name, old in before[config]["medians"].items():
            new = after[config]["medians"][name]
            changes[config][name] = dict(baseline=old, candidate=new,
                change=new-old, change_percent=100*(new-old)/old if old else None)
        if max_post_gc_growth_mib is not None and after[config]["post_gc_rss_trend"]["first_to_last_growth_kib"] > max_post_gc_growth_mib*1024:
            raise ValueError("Candidate post-GC RSS growth exceeds supplied limit: " + config)
    return dict(status="passed", cases=len(population), full_trace_byte_identity=True,
        exact_scientific_receipts=True, variable_receipt_fields=sorted(VARIABLE_FIELDS),
        warm_unsampled_paired_cases=len(selected), excluded_from_medians=excluded,
        baseline=before, candidate=after, changes=changes,
        post_gc_growth_limit_mib=max_post_gc_growth_mib,
        notes=["Medians exclude warmup and any case sampled in either run.",
               "Profile instrumentation remains present; compare separate plain-worker runs for production throughput.",
               "Post-GC trends describe this finite sequence and do not establish long-run memory stability.",
               "VmStk is the Linux main-thread stack mapping. VmHWM includes process warmup and sampled cases.",
               "All observed VmSwap and GNU-time Swaps values are zero."])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for phase in ("baseline", "candidate"):
        for item in ("cases", "profile", "resources"):
            parser.add_argument(f"--{phase}-{item}", type=Path, required=True)
    parser.add_argument("--extended-grid", action="store_true", help="Permit matching populations larger than the canonical 18 cases")
    parser.add_argument("--max-post-gc-growth-mib", type=float)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output already exists")
    if args.max_post_gc_growth_mib is not None and (not math.isfinite(args.max_post_gc_growth_mib) or args.max_post_gc_growth_mib < 0):
        parser.error("RSS growth limit must be nonnegative")
    runs = {phase: load_run(getattr(args, phase+"_cases"), getattr(args, phase+"_profile"),
        getattr(args, phase+"_resources")) for phase in ("baseline", "candidate")}
    report = compare(runs["baseline"], runs["candidate"], args.extended_grid, args.max_post_gc_growth_mib)
    report["comparison_script_sha256"] = digest(Path(__file__))
    report["verifier_dependency_sha256"] = {name: digest(ROOT / name) for name in ("grid_common.py", "benchmark.py", "prepare.py")}
    report["provenance"] = {phase: {
        "source": run["report"]["source"],
        "worker_sha256": run["report"]["worker_sha256"],
        "profiler_sha256": run["report"]["profiler_sha256"],
        "job_sha256": run["report"]["job_sha256"],
        "memory_overlay_sha256": sorted({row.get("memory_overlay_sha256", "") for row in run["rows"].values()}),
        "resources": run["resources"], "artifacts": run["artifacts"],
    } for phase, run in runs.items()}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    write_json(args.output, report)
    print(f"Verified {report['cases']} exact cases; compared {report['warm_unsampled_paired_cases']} paired warm unsampled cases: {args.output}")


if __name__ == "__main__":
    main()
