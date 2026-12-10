#!/usr/bin/env python3
"""Package a validated DARIA speed comparison without logs, captures, or Git writes.

Example (from the repository root):
  python -B tools/publish_speed_comparison.py --input RUNROOT \
    --output results/daria-speed-n1024 --source-git-head FULL_COMMIT_SHA

The pinned analyzer is imported to revalidate all 36 receipts in memory. Input
files are never rewritten. Incomplete or changed results leave existing output
untouched. Python 3.11+ and the standard library are sufficient.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import tarfile
import tempfile
import tomllib

REPO = Path(__file__).resolve().parents[1]
ANALYZER = REPO / "experiments/receiver-compatibility-n1024/speed_analysis.py"
MANAGED_FILES = {"plan.toml", "summary.json", "README.md", "receipts.tar.gz",
                 "hardware.json", "SHA256.json"}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def commit_hash(value):
    if not re.fullmatch(r"[0-9a-fA-F]{40}|[0-9a-fA-F]{64}", value):
        raise ValueError("Source Git head must be a full hexadecimal commit hash")
    return value.lower()


def checkout_head(repo=REPO):
    """Read local Git administrative files without running any Git commands."""
    gitdir = repo / ".git"
    if gitdir.is_file():
        marker = gitdir.read_text(encoding="utf-8").strip()
        if not marker.startswith("gitdir: "):
            raise ValueError("Unrecognized .git file; supply --source-git-head")
        gitdir = (repo / marker[8:]).resolve()
    head = (gitdir / "HEAD").read_text(encoding="utf-8").strip()
    if not head.startswith("ref: "):
        return commit_hash(head)
    reference = head[5:]
    common = gitdir
    if (gitdir / "commondir").exists():
        common = (gitdir / (gitdir / "commondir").read_text(encoding="utf-8").strip()).resolve()
    for directory in dict.fromkeys((gitdir, common)):
        loose = directory / reference
        if loose.exists():
            return commit_hash(loose.read_text(encoding="utf-8").strip())
        packed = directory / "packed-refs"
        if packed.exists():
            for line in packed.read_text(encoding="utf-8").splitlines():
                parts = line.split()
                if len(parts) == 2 and parts[1] == reference:
                    return commit_hash(parts[0])
    raise ValueError("Cannot resolve checkout HEAD; supply --source-git-head")


def deterministic_archive(receipts):
    result = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=result, mtime=0, compresslevel=9) as zipped:
        with tarfile.open(mode="w", fileobj=zipped, format=tarfile.USTAR_FORMAT) as archive:
            for name, data in sorted(receipts.items()):
                info = tarfile.TarInfo(name)
                info.size = len(data)
                info.mode = 0o644
                info.uid = info.gid = info.mtime = 0
                info.uname = info.gname = ""
                archive.addfile(info, io.BytesIO(data))
    return result.getvalue()


def load_verified_run(root):
    plan_bytes = (root / "plan.toml").read_bytes()
    summary_bytes = (root / "summary.json").read_bytes()
    report_bytes = (root / "REPORT.md").read_bytes()
    plan = tomllib.loads(plan_bytes.decode("utf-8"))
    summary = json.loads(summary_bytes)
    if summary.get("winner_eligible") is not True or summary.get("valid_complete_cases") != 36:
        raise ValueError("Only a validated, winner-eligible 36-case run can be published")
    if summary.get("plan_sha256") != digest(plan_bytes):
        raise ValueError("Summary belongs to a different plan")
    analyzer_hash = digest(ANALYZER.read_bytes())
    if (plan.get("source_hashes", {}).get("speed_analysis.py") != analyzer_hash
            or summary.get("analysis_source_sha256") != analyzer_hash):
        raise ValueError("Current analyzer differs from the pinned run analyzer")
    specification = importlib.util.spec_from_file_location("daria_speed_publish_analysis", ANALYZER)
    analyzer = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(analyzer)
    receipts = {}
    records = []
    for path in sorted((root / "cases").glob("*.toml")):
        if path.is_symlink():
            raise ValueError(f"Receipt must be a regular local file: {path}")
        raw = path.read_bytes()
        record = tomllib.loads(raw.decode("utf-8"))
        if path.stem != record.get("case_id"):
            raise ValueError(f"Receipt filename differs from case ID: {path}")
        name = "cases/" + path.name
        receipts[name] = raw
        records.append((name, record))
    if len(receipts) != 36:
        raise ValueError("Exactly 36 raw case receipts are required")
    plan["_analysis_plan_sha256"] = digest(plan_bytes)
    verified = analyzer.analyze(plan, records)
    if verified.get("winner_eligible") is not True or verified.get("valid_complete_cases") != 36:
        raise ValueError("Receipt revalidation rejected coverage or numerical equivalence")
    changed = [key for key, value in verified.items() if summary.get(key) != value]
    if changed:
        raise ValueError("Stored summary differs from recomputed receipts: " + ", ".join(changed))
    if report_bytes.decode("utf-8").replace("\r\n", "\n") != analyzer.markdown(summary).replace("\r\n", "\n"):
        raise ValueError("Stored report differs from the validated summary")
    artifacts = {"plan.toml": plan_bytes, "summary.json": summary_bytes,
                 "README.md": report_bytes, "receipts.tar.gz": deterministic_archive(receipts)}
    if (root / "hardware.json").exists():
        hardware = (root / "hardware.json").read_bytes()
        if not isinstance(json.loads(hardware), dict):
            raise ValueError("hardware.json must contain an object")
        artifacts["hardware.json"] = hardware
    return artifacts, receipts, summary


def reproduction_note(output):
    try:
        published = output.relative_to(REPO).as_posix()
    except ValueError:
        published = "PUBLISHED_DIRECTORY"
    # The destination is text in an example, never executed by this script.
    return f"""

## Reproduce this report

`receipts.tar.gz` contains exactly 36 original `cases/*.toml` receipts, including
warm-ups and measured repetitions. The archive uses sorted entries, zero
timestamps, and normalized ownership. Logs and received capture data are omitted.
`SHA256.json` records artifact hashes (excluding itself), receipt hashes, and the
source commit. The immutable plan's file hashes identify the executed source bytes.

From the repository root, extract into a new directory and rerun the analyzer:

```sh
mkdir replay-speed
tar -xzf {published}/receipts.tar.gz -C replay-speed
python -c "import shutil; shutil.copyfile('{published}/plan.toml', 'replay-speed/plan.toml')"
python -B experiments/receiver-compatibility-n1024/speed_analysis.py --input replay-speed
```

This recreates `replay-speed/summary.json` and `replay-speed/REPORT.md` without
Julia, raw captures, or internet access. Use the analyzer revision pinned in
`plan.toml`; the report creation timestamp will change when regenerated.
"""


def publish(source, output, source_git_head=None):
    source = source.resolve()
    output = output.resolve()
    if source == output or source.is_relative_to(output) or output.is_relative_to(source):
        raise ValueError("Input and output directories must not overlap")
    artifacts, receipts, summary = load_verified_run(source)
    head = commit_hash(source_git_head) if source_git_head else checkout_head()
    if output.exists():
        if not output.is_dir():
            raise ValueError("Output path must be a directory")
        unknown = [path.name for path in output.iterdir()
                   if path.name not in MANAGED_FILES or not path.is_file() or path.is_symlink()]
        if unknown:
            raise ValueError("Output contains unmanaged entries: " + ", ".join(sorted(unknown)))
        if (output / "hardware.json").exists() and "hardware.json" not in artifacts:
            raise ValueError("Existing output has hardware.json; replacement run must provide it")
    artifacts["README.md"] += reproduction_note(output).encode("utf-8")
    manifest = dict(schema_version=1, algorithm="sha256", run_id=summary["run_id"],
                    source_git_head=head, plan_source_hashes_are_authoritative=True,
                    valid_complete_cases=36, measured_rows=576,
                    files={name: digest(data) for name, data in sorted(artifacts.items())},
                    receipts={name: digest(data) for name, data in sorted(receipts.items())})
    artifacts["SHA256.json"] = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode("utf-8")
    # All validation and rendering have completed before the output is touched.
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".speed-publish-", dir=output.parent) as staging_name:
        staging = Path(staging_name)
        for name, data in artifacts.items():
            with (staging / name).open("wb") as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
        output.mkdir(exist_ok=True)
        # Publish the manifest last so its hashes identify the completed bundle.
        for name in sorted(set(artifacts) - {"SHA256.json"}) + ["SHA256.json"]:
            os.replace(staging / name, output / name)
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--source-git-head", help="full source commit; defaults to local checkout HEAD")
    args = parser.parse_args()
    manifest = publish(args.input, args.output, args.source_git_head)
    print(json.dumps(dict(output=str(args.output.resolve()), run_id=manifest["run_id"],
                          valid_complete_cases=36, artifacts=sorted(manifest["files"]))))


if __name__ == "__main__":
    main()
