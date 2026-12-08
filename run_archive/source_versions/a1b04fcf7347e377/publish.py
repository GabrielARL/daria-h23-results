#!/usr/bin/env python3
"""Copy complete Red 1 repair panels after checking the archived samples."""
import argparse
import datetime as dt
import json
from pathlib import Path
import shutil
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare
import validate

FILES = ("config.toml", "reference_cases.toml", "frames.csv", "aggregate.csv",
         "manifest.json", "completion.json", "receiver_traces.jsonl")
EXPECTED = [f"{configuration}-red1-h{hydrophone}"
            for configuration in prepare.CONFIGS for hydrophone in (1, 2, 3)]


def accepted(folder, reference_root, *, compact):
    receipt = validate.validate(folder, reference_root=reference_root, compact=compact)
    validate.require(receipt["scope"] == "full", "partial repair cannot be published")
    validate.require(receipt["exact_sample_rows"] == receipt["receiver_evaluations"] == 2256,
                     "repair contains sample hash differences")
    manifest = prepare.reference.read_json(Path(folder) / "manifest.json")
    validate.require(manifest["allow_cross_platform"] is False,
                     "publication requires strict sample hash checks")
    return receipt, manifest


def publish(results, package, reference_root):
    results, package, reference_root = Path(results), Path(package), Path(reference_root)
    validate.require(results.is_dir(), "result directory does not exist")
    destinations = package / "jobs"
    destinations.mkdir(parents=True, exist_ok=True)
    added, pending = [], []
    for job_id in EXPECTED:
        source = results / job_id
        if not (source / "completion.json").is_file():
            pending.append(job_id)
            continue
        receipt, manifest = accepted(source, reference_root, compact=False)
        names = FILES + (("baseline_check.csv",) if manifest["baseline_check"] else ())
        target = destinations / job_id
        if target.exists():
            accepted(target, reference_root, compact=True)
            validate.require(all(validate.sha(source / name) == validate.sha(target / name) for name in names),
                             "completed published panel differs: " + job_id)
            continue
        with tempfile.TemporaryDirectory(prefix="." + job_id + "-", dir=destinations) as temporary:
            staged = Path(temporary) / job_id
            staged.mkdir()
            for name in names:
                shutil.copyfile(source / name, staged / name)
            copied, _ = accepted(staged, reference_root, compact=True)
            validate.require(copied == receipt, "copied repair differs from validated result")
            (staged / "validation.json").write_text(json.dumps(copied, indent=2) + "\n", encoding="utf-8")
            staged.rename(target)
        added.append(job_id)
    jobs = []
    for folder in sorted(destinations.iterdir()):
        if folder.name.startswith("."):
            continue
        validate.require(folder.is_dir() and folder.name in EXPECTED, "unexpected package panel")
        receipt, _ = accepted(folder, reference_root, compact=True)
        jobs.append({"id": folder.name, **receipt})
    package_info = {"study": "joint_gradient_red1_repair", "updated_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
                    "expected_panels": 15, "expected_job_ids": EXPECTED, "complete_panels": len(jobs),
                    "receivers": list(prepare.RECEIVERS), "receiver_evaluations": sum(j["receiver_evaluations"] for j in jobs),
                    "jobs": jobs}
    prepare.reference.write_json(package / "package.json", package_info)
    sums = [f"{validate.sha(path)}  {path.relative_to(package).as_posix()}"
            for path in sorted(package.rglob("*")) if path.is_file() and path.name != "SHA256SUMS"
            and not any(part.startswith(".") for part in path.relative_to(package).parts)]
    (package / "SHA256SUMS").write_text("\n".join(sums) + "\n", encoding="utf-8")
    return {"added_panels": added, "complete_panels": len(jobs), "expected_panels": 15,
            "pending_source_panels": pending, "package": str(package)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--results", type=Path, required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--reference-root", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(publish(args.results, args.package, args.reference_root), indent=2))
