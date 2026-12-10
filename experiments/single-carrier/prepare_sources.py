#!/usr/bin/env python3
"""Materialize and authenticate the upstream runtime from this repository's Git objects."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the prepared files without changing them")
    parser.add_argument("--repo", type=Path, default=ROOT.parents[1], help="Repository containing the pinned Git objects")
    args = parser.parse_args()
    manifest = json.loads((ROOT / "provenance/public_sources.json").read_text())
    for record in manifest["files"]:
        target = (ROOT / record["path"]).resolve()
        if not target.is_relative_to(ROOT):
            raise ValueError("Runtime path escapes package")
        raw = target.read_bytes() if args.check else subprocess.check_output(
            ["git", "-C", str(args.repo), "show", f"{manifest['revision']}:{record['source']}"])
        if hashlib.sha256(raw).hexdigest() != record["sha256"]:
            raise ValueError(f"Source hash mismatch: {record['path']}")
        if not args.check:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(raw)
    # All earlier adapters use exactly the same original numerical runtime.
    for baseline in sorted((ROOT / "provenance").glob("baseline_*/src")):
        link = baseline.parent / "vendor"
        if not link.exists() and not args.check:
            try:
                link.symlink_to("../../vendor", target_is_directory=True)
            except OSError:
                shutil.copytree(ROOT / "vendor", link)
        if not link.is_dir():
            raise ValueError(f"Missing baseline runtime: {link}")
        for record in manifest["files"]:
            file = link / Path(record["path"]).relative_to("vendor")
            if hashlib.sha256(file.read_bytes()).hexdigest() != record["sha256"]:
                raise ValueError(f"Baseline runtime mismatch: {file}")
    (ROOT / "results").mkdir(exist_ok=True)
    print(json.dumps(dict(verified_sources=len(manifest["files"]), network_used=False)))


if __name__ == "__main__":
    main()
