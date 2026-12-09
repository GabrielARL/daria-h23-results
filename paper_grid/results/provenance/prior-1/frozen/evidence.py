#!/usr/bin/env python3
"""Export/verify EXP-04 derived benchmark records; never export recordings."""
import argparse
import json
from pathlib import Path
import shutil
import statistics
import tomllib

from benchmark import ANCHORS, compare_rows, digest, verify_anchor, write_json

ROOT = Path(__file__).resolve().parent


def copy_file(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with source.open("rb") as src, destination.open("xb") as dst:
        shutil.copyfileobj(src, dst)


def export_anchor(source, destination):
    verify_anchor(source)
    receipt = tomllib.loads((source / "completion.toml").read_text())
    for name in ["completion.toml", *receipt["artifacts"]]:
        copy_file(source / name, destination / name)


def verify(root):
    index = json.loads((root / "SHA256.json").read_text())
    actual_files = {str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()
                    and p.name != "SHA256.json"}
    if actual_files != set(index):
        raise ValueError("Evidence file population changed")
    for name, sha in index.items():
        path = (root / name).resolve()
        if not path.is_relative_to(root.resolve()) or digest(path) != sha:
            raise ValueError("Evidence hash mismatch: " + name)
    cold = json.loads((root / "benchmark-001/report.json").read_text())
    if cold["status"] != "passed" or cold["full_grid_launched"]:
        raise ValueError("Unexpected cold benchmark status")
    if digest(ROOT / "executed/benchmark-001.py") != cold["benchmark_script_sha256"]:
        raise ValueError("Executed cold launcher differs")
    for key in ANCHORS:
        row = verify_anchor(root / "benchmark-001" / key)
        compare_rows(verify_anchor(root / "references" / key), row)
        entry = next(r for r in cold["anchors"] if r["curve_id"] == key)
        if entry["completion_sha256"] != digest(root / "benchmark-001" / key / "completion.toml"):
            raise ValueError("Cold receipt mismatch")
        if entry["decode_seconds"] != float(row["decode_seconds"]):
            raise ValueError("Cold timing mismatch")
    warm = root / "benchmark-002"
    if warm.exists():
        report = json.loads((warm / "report.json").read_text())
        if report["status"] not in ("passed", "completed_with_numerical_failures"):
            raise ValueError("Warm benchmark is incomplete")
        if (digest(ROOT / "warm_benchmark.py") != report["launcher_sha256"] or
                digest(ROOT / "warm_benchmark.jl") != report["adapter_sha256"]):
            raise ValueError("Warm benchmark implementation differs")
        if report["cold_report_sha256"] != digest(root / "benchmark-001/report.json"):
            raise ValueError("Warm benchmark cold gate differs")
        for key in ANCHORS:
            rows = [tomllib.loads(p.read_text()) for p in (warm / "cases" / key).glob("*/completion.toml")]
            expected = {(1, 18.), (1, 0.), (1, 30.), (2, 0.), (2, 18.), (2, 30.)}
            if len(rows) != 6 or {(r["frame"], r["snr_db"]) for r in rows} != expected:
                raise ValueError("Warm coverage differs")
            reference = verify_anchor(root / "references" / key)
            anchor = next(r for r in rows if r["historical_anchor_verified"])
            for field, value in anchor.items():
                if field in reference and field not in ("decode_seconds", "allocated_bytes"):
                    actual = str(value).lower() if isinstance(value, bool) else str(value)
                    if actual != reference[field]:
                        raise ValueError("Warm anchor differs: " + field)
            item = next(r for r in report["summaries"] if r["curve_id"] == key)
            timed = [r for r in rows if not r["warmup"]]
            if item["warm_decode_seconds_median"] != statistics.median(r["decode_seconds"] for r in timed):
                raise ValueError("Warm timing summary differs")
            for row in rows:
                path = warm / "cases" / key / f'f{row["frame"]}_s{int(row["snr_db"])}' / "trace.json"
                if digest(path) != row["trace_sha256"]:
                    raise ValueError("Warm trace mismatch")
        for name, sha in report["artifacts"].items():
            path = (warm / name).resolve()
            if not path.is_relative_to(warm.resolve()) or digest(path) != sha:
                raise ValueError("Warm artifact mismatch")
    print(f"Verified {len(index)} derived evidence files; three exact historical replays" +
          (" and 18 consecutive cases." if warm.exists() else "."))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--output", type=Path, default=ROOT / "evidence")
    parser.add_argument("--run-root", type=Path)
    parser.add_argument("--historical-run", type=Path)
    parser.add_argument("--include-warm", action="store_true")
    args = parser.parse_args()
    if args.check:
        verify(args.output)
        return
    if not args.run_root or not args.historical_run:
        parser.error("Export requires --run-root and --historical-run")
    args.output.mkdir(parents=True, exist_ok=False)
    cold = args.run_root / "benchmark-001"
    if json.loads((cold / "report.json").read_text())["status"] != "passed":
        raise ValueError("Cold benchmark not passed")
    copy_file(cold / "report.json", args.output / "benchmark-001/report.json")
    for key in ANCHORS:
        export_anchor(cold / key, args.output / "benchmark-001" / key)
        export_anchor(args.historical_run / "gates/anchors" / key, args.output / "references" / key)
        copy_file(cold / (key + ".resources.txt"), args.output / "benchmark-001" / (key + ".resources.txt"))
    if args.include_warm:
        warm = args.run_root / "benchmark-002"
        report = json.loads((warm / "report.json").read_text())
        if report["status"] not in ("passed", "completed_with_numerical_failures"):
            raise ValueError("Warm benchmark incomplete")
        for name in ["report.json", "resources.txt", "cases/completion.toml", *report["artifacts"]]:
            copy_file(warm / name, args.output / "benchmark-002" / name)
    index = {str(p.relative_to(args.output)): digest(p) for p in sorted(args.output.rglob("*")) if p.is_file()}
    write_json(args.output / "SHA256.json", index)
    verify(args.output)


if __name__ == "__main__":
    main()
