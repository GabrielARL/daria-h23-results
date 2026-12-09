#!/usr/bin/env python3
"""Run the 18-case EXP-04 resource benchmark after exact cold replays pass."""
import argparse
from collections import defaultdict
import json
import os
from pathlib import Path
import platform
import signal
import statistics
import subprocess
import time
import tomllib

from benchmark import ANCHORS, SOURCE_COMMIT, RUNNER_SHA, PLAN_SHA, digest, write_json, verify_anchor


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "historical-run", "data-root", "julia", "cold-output", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    cold = json.loads((args.cold_output / "report.json").read_text())
    if (cold["status"], cold["source_commit"], cold["runner_sha256"], cold["plan_sha256"]) != (
            "passed", SOURCE_COMMIT, RUNNER_SHA, PLAN_SHA):
        raise ValueError("Cold benchmark gate has not passed")
    if {r["curve_id"] for r in cold["anchors"]} != set(ANCHORS):
        raise ValueError("Cold benchmark population changed")
    for key in ANCHORS:
        verify_anchor(args.cold_output / key)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    adapter = Path(__file__).with_suffix(".jl")
    report = dict(approval="EXP-04", stage="warm_resource_benchmark", status="running",
                  host=platform.node(), source_commit=SOURCE_COMMIT,
                  runner_sha256=RUNNER_SHA, plan_sha256=PLAN_SHA,
                  adapter_sha256=digest(adapter), launcher_sha256=digest(Path(__file__)),
                  cold_report_sha256=digest(args.cold_output / "report.json"),
                  started_unix=time.time(), expected_cases=18, full_grid_launched=False)
    write_json(output / "report.json", report)
    env = os.environ.copy()
    env.update({key: "1" for key in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS", "MKL_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS")})
    env.update(PAPER_FILL_SOURCE_BASE=SOURCE_COMMIT, JULIA_PKG_PRECOMPILE_AUTO="0", LC_ALL="C")
    command = ["/usr/bin/time", "-v", "-o", str(output / "resources.txt"), str(args.julia),
               "--startup-file=no", "--history-file=no", "--threads=1", "--heap-size-hint=3G",
               "--project=" + str(args.source.resolve()), str(adapter.resolve()),
               str(args.source.resolve()), str(args.historical_run.resolve()),
               str(args.data_root.resolve()), str(output / "cases")]
    try:
        with (output / "run.log").open("x") as log:
            process = subprocess.Popen(command, cwd=args.source, env=env, stdout=log,
                                       stderr=subprocess.STDOUT, start_new_session=True)
            try:
                code = process.wait(timeout=1200)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
                raise
        if code:
            raise RuntimeError(f"Warm benchmark exited {code}")
        receipt = tomllib.loads((output / "cases/completion.toml").read_text())
        if (receipt["status"], receipt["cases"], receipt["adapter_sha256"]) != ("complete", 18, report["adapter_sha256"]):
            raise ValueError("Unexpected completion receipt")
        groups = defaultdict(list)
        artifacts = {}
        for path in sorted((output / "cases").glob("*/*/completion.toml")):
            row = tomllib.loads(path.read_text())
            trace = path.with_name("trace.json")
            if digest(trace) != row["trace_sha256"]:
                raise ValueError("Trace digest mismatch")
            if row["maximum_updates"] != 50 or row["decoder_calls"] != 0 or not row["cache_valid"]:
                raise ValueError("Numerical integrity guard failed")
            groups[row["curve_id"]].append(row)
            artifacts[str(path.relative_to(output))] = digest(path)
            artifacts[str(trace.relative_to(output))] = digest(trace)
        expected = {(1, 18.), (1, 0.), (1, 30.), (2, 0.), (2, 18.), (2, 30.)}
        if set(groups) != set(ANCHORS):
            raise ValueError("Unexpected configuration coverage")
        summary = []
        for key, rows in sorted(groups.items()):
            if len(rows) != 6 or {(r["frame"], r["snr_db"]) for r in rows} != expected:
                raise ValueError("Unexpected case coverage")
            if sum(r["historical_anchor_verified"] for r in rows) != 1:
                raise ValueError("Anchor was not verified")
            warm = [r for r in rows if not r["warmup"]]
            summary.append(dict(curve_id=key, cases=6, warm_cases=5,
                warm_decode_seconds_median=statistics.median(r["decode_seconds"] for r in warm),
                warm_decode_seconds_min=min(r["decode_seconds"] for r in warm),
                warm_decode_seconds_max=max(r["decode_seconds"] for r in warm),
                warm_case_seconds_median=statistics.median(r["case_seconds"] for r in warm),
                max_rss_after_gc_kib=max(r["rss_after_gc_kib"] for r in rows),
                numerical_passes=sum(r["numerical_status"] == "passed" for r in rows),
                updates=[r["updates"] for r in warm]))
        resource = (output / "resources.txt").read_text()
        peak = next(int(line.rsplit(":", 1)[1]) for line in resource.splitlines() if "Maximum resident set size" in line)
        eligible = sum(row["numerical_passes"] for row in summary)
        report.update(status="passed" if eligible == 18 else "completed_with_numerical_failures",
                      cases=18, numerical_passes=eligible, peak_rss_kib=peak,
                      summaries=summary, artifacts=artifacts, finished_unix=time.time(),
                      next_gate="full-grid checkpoint runner validation and execution-host selection")
        write_json(output / "report.json", report)
    except BaseException as error:
        report.update(status="failed", error=str(error), finished_unix=time.time())
        write_json(output / "report.json", report)
        raise


if __name__ == "__main__":
    main()
