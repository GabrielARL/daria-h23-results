#!/usr/bin/env python3
"""Reuse complete curves only from the exact, hash-verified paper-fill source."""
import argparse
import csv
import json
from pathlib import Path
import shutil
import tomllib

from benchmark import SOURCE_COMMIT, RUNNER_SHA, PLAN_SHA, digest, write_json
from grid_common import ROOT, INTEGER_FIELDS, FLOAT_FIELDS, BOOL_FIELDS, case_name, validate_row
from prepare import jobs


def verify_curve(path, job):
    receipt = tomllib.loads((path / "completion.toml").read_text())
    manifest = tomllib.loads((path / "manifest.toml").read_text())
    if (receipt["status"], receipt["stage"], receipt["cases"], receipt["maximum_updates"]) != ("complete", "measured_curve", 752, 50):
        raise ValueError("Historical curve is incomplete or has another budget")
    if receipt["plan_manifest_sha256"] != PLAN_SHA:
        raise ValueError("Historical plan differs")
    source = manifest["source"]
    if (source["commit"], source["runner_sha256"], source["base_runner_sha256"], source["cajode_commit"]) != (
        SOURCE_COMMIT, RUNNER_SHA, "5d3aaf471457dd319c4acdc9bb92b90daa5c88475bd0dab56a2a856e92614708",
        "37bec8a345896e5660b0d715f7465430402d7877"):
        raise ValueError("Historical source differs")
    for key in ("configuration", "curve_id", "capture", "hydrophone", "configuration_sha256"):
        if manifest[key] != job[key]:
            raise ValueError("Historical identity differs: " + key)
    if digest(path / "config.toml") != job["configuration_sha256"]:
        raise ValueError("Historical configuration differs")
    for name, sha in receipt["artifacts"].items():
        artifact = (path / name).resolve()
        if not artifact.is_relative_to(path.resolve()) or digest(artifact) != sha:
            raise ValueError("Historical artifact changed: " + name)
    with (path / "frames.csv").open(newline="") as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 752 or {(int(r["frame"]), float(r["snr_db"])) for r in rows} != {
            (f, s) for f in range(1, 48) for s in range(0, 31, 2)}:
        raise ValueError("Historical case coverage differs")
    normalized = []
    receipt_sha = digest(path / "completion.toml")
    for native in rows:
        row = native.copy()
        for key in INTEGER_FIELDS:
            row[key] = int(row[key])
        for key in FLOAT_FIELDS:
            row[key] = float(row[key])
        for key in BOOL_FIELDS:
            if row[key] not in ("true", "false"):
                raise ValueError("Invalid Boolean field")
            row[key] = row[key] == "true"
        row.update(status="complete", origin="import", curve_id=job["curve_id"],
            configuration_sha256=job["configuration_sha256"], source_commit=SOURCE_COMMIT,
            source_runner_sha256=RUNNER_SHA, original_receipt_sha256=receipt_sha)
        trace = (path / row["trace"]).resolve()
        if not trace.is_relative_to(path.resolve()):
            raise ValueError("Unsafe trace path")
        validate_row(row, trace)
        normalized.append((row, trace))
    return normalized


def import_history(historical, output):
    if output.exists():
        raise ValueError("Import destination must be new")
    output.mkdir(parents=True)
    records = []
    for job in jobs():
        path = historical / "jobs" / job["curve_id"]
        if not (path / "completion.toml").exists():
            continue
        rows = verify_curve(path, job)
        for row, trace in rows:
            case = output / "cases" / job["curve_id"] / case_name(row["frame"], row["snr_db"])
            case.mkdir(parents=True)
            shutil.copyfile(trace, case / "trace.json")
            write_json(case / "completion.json", row)
        evidence = output / "original_receipts" / job["curve_id"]
        evidence.mkdir(parents=True)
        for name in ("completion.toml", "manifest.toml", "config.toml", "frames.csv"):
            shutil.copyfile(path / name, evidence / name)
        records.append(dict(curve_id=job["curve_id"], cases=752,
            original_receipt_sha256=digest(path / "completion.toml"),
            source=str(path), status="verified_import"))
    report = dict(approval="EXP-04", source_commit=SOURCE_COMMIT, curves=records,
        imported_cases=sum(r["cases"] for r in records),
        excluded="Other attempts and rate-half records have different source/configuration pins or budgets; retained separately and not reused here.")
    write_json(output / "imports.json", report)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--historical-run", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(import_history(args.historical_run, args.output), indent=2))
