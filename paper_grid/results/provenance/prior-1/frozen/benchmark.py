#!/usr/bin/env python3
"""EXP-04: bounded replay of the frozen paper receiver's three retained anchors.

Run under an external memory-limited service. No receiver coefficients, source
files, stopping rules or historical result directories are modified.
"""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import time
import tomllib

SOURCE_COMMIT = "e3a994d5dcfdb78ba5eba14876b0e65b17f80735"
RUNNER_SHA = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
PLAN_SHA = "ce15720450b1896321e35d2aa8159df71cfff43a6f6c7dc8db52b79098d754d3"
ANCHORS = ("n1024-r05-p15-red1-h2", "n2048-p025-red1-h1", "n2048-r05-p15-red1-h3")
VARIABLE_FIELDS = {"decode_seconds", "allocated_bytes"}


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def write_json(path, value):
    temporary = path.with_suffix(path.suffix + ".tmp")
    with temporary.open("x") as f:
        json.dump(value, f, indent=2, allow_nan=False)
        f.write("\n")
        f.flush()
        os.fsync(f.fileno())
    os.replace(temporary, path)


def verify_anchor(path):
    receipt = tomllib.loads((path / "completion.toml").read_text())
    if (receipt["status"], receipt["stage"], receipt["cases"], receipt["maximum_updates"]) != ("complete", "measured_anchor", 1, 50):
        raise ValueError("Unexpected completion record: " + str(path))
    for name, sha in receipt["artifacts"].items():
        candidate = (path / name).resolve()
        if not candidate.is_relative_to(path.resolve()) or digest(candidate) != sha:
            raise ValueError("Artifact mismatch: " + name)
    with (path / "frames.csv").open(newline="") as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 1:
        raise ValueError("Anchor must contain exactly one row")
    row = rows[0]
    if row["numerical_status"] != "passed" or row["cache_valid"] != "true" or row["decoder_calls"] != "0":
        raise ValueError("Receiver correctness guard failed")
    return row


def compare_rows(expected, actual):
    if expected.keys() != actual.keys():
        raise ValueError("Frame schema changed")
    different = [k for k in expected if k not in VARIABLE_FIELDS and expected[k] != actual[k]]
    if different:
        raise ValueError("Retained anchor differs: " + ", ".join(different))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--historical-run", type=Path, required=True)
    parser.add_argument("--data-root", type=Path, required=True)
    parser.add_argument("--julia", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    source = args.source.resolve()
    runner = source / "scripts/run_paper_curve_completion.jl"
    plan = args.historical_run.resolve() / "plan/manifest.toml"
    if subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() != SOURCE_COMMIT:
        raise ValueError("Source commit changed")
    if subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True):
        raise ValueError("Source must be clean")
    if digest(runner) != RUNNER_SHA or digest(plan) != PLAN_SHA:
        raise ValueError("Frozen runner/plan changed")
    references = {key: verify_anchor(args.historical_run / "gates/anchors" / key) for key in ANCHORS}
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    report = dict(approval="EXP-04", stage="cold_anchor_replay", status="running",
                  host=platform.node(), source_commit=SOURCE_COMMIT, runner_sha256=RUNNER_SHA,
                  plan_sha256=PLAN_SHA, benchmark_script_sha256=digest(Path(__file__)),
                  full_grid_launched=False, anchors=[], started_unix=time.time())
    write_json(output / "report.json", report)
    env = os.environ.copy()
    env.update({key: "1" for key in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS", "MKL_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS")})
    env.update(PAPER_FILL_SOURCE_BASE=SOURCE_COMMIT, JULIA_PKG_PRECOMPILE_AUTO="0", LC_ALL="C")
    try:
        for key in ANCHORS:
            report["active_anchor"] = key
            write_json(output / "report.json", report)
            command = ["/usr/bin/time", "-v", "-o", str(output / (key + ".resources.txt")),
                       str(args.julia), "--startup-file=no", "--history-file=no", "--threads=1",
                       "--heap-size-hint=3G", "--project=" + str(source), str(runner), "run-anchor",
                       str(plan), key, str(args.data_root), str(output / key)]
            start = time.monotonic()
            print("Starting " + key, flush=True)
            with (output / (key + ".log")).open("x") as log:
                completed = subprocess.run(command, cwd=source, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=600)
            if completed.returncode:
                raise RuntimeError(f"{key}: process exit {completed.returncode}")
            actual = verify_anchor(output / key)
            compare_rows(references[key], actual)
            resource_text = (output / (key + ".resources.txt")).read_text()
            peak = next(int(line.rsplit(":", 1)[1]) for line in resource_text.splitlines() if "Maximum resident set size" in line)
            report["anchors"].append(dict(curve_id=key, exact_nontiming_match=True,
                cold_process_seconds=time.monotonic()-start, peak_rss_kib=peak,
                decode_seconds=float(actual["decode_seconds"]), allocated_bytes=int(actual["allocated_bytes"]),
                updates=int(actual["updates"]), payload_errors=int(actual["bit_errors"]),
                completion_sha256=digest(output / key / "completion.toml")))
            write_json(output / "report.json", report)
            print("Verified " + key, flush=True)
        report.update(status="passed", finished_unix=time.time(), active_anchor=None,
                      next_gate="warmed representative-SNR and repeated-frame memory benchmark")
        write_json(output / "report.json", report)
    except BaseException as error:
        report.update(status="failed", error=str(error), finished_unix=time.time())
        write_json(output / "report.json", report)
        raise


if __name__ == "__main__":
    main()
