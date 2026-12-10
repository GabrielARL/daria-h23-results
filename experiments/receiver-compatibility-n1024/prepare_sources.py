#!/usr/bin/env python3
"""Verify and materialize the offline source cache from local Git blobs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tomllib

ROOT = Path(__file__).resolve().parent

def records():
    for family, name in (("daria", "manifest.toml"), ("decoder", "manifest.json"), ("rebecca", "source_manifest.json"),
                         ("runtime", "manifest.json"), ("iris", "manifest.json")):
        directory = ROOT / "sources" / family
        contents = (directory / name).read_text(encoding="utf-8")
        data = tomllib.loads(contents) if name.endswith(".toml") else json.loads(contents)
        revision = data.get("revision", data.get("git_head", "HEAD"))
        for item in data.get("sources", data.get("files", [])):
            target = (directory / item.get("file", item.get("path"))).resolve()
            if not target.is_relative_to(directory.resolve()):
                raise ValueError("Source cache path escapes family directory")
            yield revision, item, target

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=os.environ.get("DARIA_REPO_ROOT"))
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--verify-git", action="store_true")
    args = parser.parse_args()
    repo = args.repo or ROOT.parents[1]
    count = size = 0
    for revision, item, target in records():
        data = target.read_bytes() if args.check else subprocess.check_output(
            ["git", "-C", str(repo), "show", f"{revision}:{item['source']}"])
        if hashlib.sha256(data).hexdigest() != item["sha256"]:
            raise ValueError(f"Pinned source hash mismatch: {item['source']}")
        if not (args.check or args.verify_git):
            target.parent.mkdir(parents=True, exist_ok=True)
            temporary = target.with_name(target.name + ".tmp")
            temporary.write_bytes(data)
            temporary.replace(target)
        count += 1
        size += len(data)
    print(json.dumps(dict(verified_sources=count, bytes=size, network_used=False)))

if __name__ == "__main__":
    main()
