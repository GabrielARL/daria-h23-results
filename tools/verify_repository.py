#!/usr/bin/env python3
"""Verify the maintained experiment layout without loading frozen archives."""
from __future__ import annotations

from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tomllib

ROOT = Path(__file__).resolve().parents[1]
EXPERIMENT = ROOT / "experiments/normalized-error-n2048"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def inside(root, relative):
    target = (root / relative).resolve()
    require(target.is_relative_to(root.resolve()), f"Path escapes root: {relative}")
    return target


def repository_paths():
    output = subprocess.check_output(
        ["git", "-C", str(ROOT), "ls-files", "-c", "-o", "--exclude-standard", "-z"]
    ).decode("utf-8")
    return set(filter(None, output.split("\0")))


def verify():
    paths = repository_paths()
    exists = lambda path: path in paths or any(p.startswith(path.rstrip("/") + "/") for p in paths)
    for retired in ("code/n2048", "results/n2048"):
        require(not exists(retired), f"Retired layout has returned: {retired}")
    for collection in read_json(ROOT / "catalog.json")["collections"]:
        require(exists(collection["path"]), f"Missing collection: {collection['path']}")
        require(collection["entrypoint"] in paths, f"Missing entrypoint: {collection['entrypoint']}")

    current = read_json(EXPERIMENT / "current.json")
    active = current["active_attempt"]
    require(re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", active), "Unsafe active attempt")
    manifests = sorted((EXPERIMENT / "attempts").glob("*/manifest.json"))
    require(any(p.parent.name == active for p in manifests), "Active attempt lacks a source manifest")
    result_count = 0
    for path in manifests:
        manifest = read_json(path)
        for name, record in manifest["files"].items():
            source = inside(EXPERIMENT, record["path"])
            require(source.is_file(), f"Missing {name} for {path.parent.name}")
            require(digest(source) == record["sha256"], f"Source hash changed: {source}")
        candidate = manifest["files"]["candidate.jl"]
        require(candidate["sha256"] == manifest["candidate_sha256"], "Candidate identity mismatch")
        if path.parent.name == active:
            require(manifest["attempt_id_suffix"] == current["attempt_id_suffix"], "Active attempt identity mismatch")
        for completion in sorted((path.parent / "results").glob("h*/*/completion.json")):
            result_count += 1
            directory = completion.parent
            receipt = read_json(completion)
            publication = directory / "publication.json"
            if publication.is_file():
                published = read_json(publication)
                pin = "partial_completion_sha256" if directory.name == "partial" else "aggregate_completion_sha256"
                require(published[pin] == digest(completion), f"Publication receipt changed: {directory}")
                require(published["attempt_id"] == receipt["attempt_id"], f"Publication attempt mismatch: {directory}")
                require(published["candidate_sha256"] == manifest["candidate_sha256"], f"Publication candidate mismatch: {directory}")
            checksums = directory / "SHA256SUMS.txt"
            if checksums.is_file():
                expected = dict(line.split("  ", 1)[::-1] for line in checksums.read_text().splitlines())
                actual = {p.relative_to(directory).as_posix(): digest(p) for p in directory.rglob("*") if p.is_file() and p != checksums}
                require(expected == actual, f"Export inventory changed: {directory}")
            hydrophone = int(directory.parent.name[1:])
            expected_attempt = manifest.get("attempt_ids", {}).get(str(hydrophone), f"DARIA-SIMP-NORMALIZED-ERROR-RED-H{hydrophone}-{manifest['attempt_id_suffix']}")
            require(receipt["attempt_id"] == expected_attempt, f"Mixed attempt: {completion}")
            for name, sha in receipt["artifact_sha256"].items():
                artifact = inside(directory, name)
                require(artifact.is_file() and digest(artifact) == sha, f"Result hash changed: {artifact}")
            record = read_json(directory / ("snapshot.json" if directory.name == "partial" else "summary.json"))
            require(record["candidate_sha256"] == manifest["candidate_sha256"], f"Result/candidate mismatch: {directory}")
            require(record["attempt_id"] == expected_attempt, f"Summary attempt mismatch: {directory}")
            require(digest(directory / "campaign.toml") == record["campaign_manifest_sha256"], f"Campaign hash changed: {directory}")
            campaign = tomllib.loads((directory / "campaign.toml").read_text())
            require(campaign["attempt_id"] == expected_attempt, "Campaign attempt mismatch")
            require(campaign["candidate"]["sha256"] == manifest["candidate_sha256"], "Campaign candidate mismatch")
            for filename, key in (("receiver_adapter.jl", "adapter"), ("run_campaign_worker.jl", "campaign_worker"), ("campaign_aggregate.py", "campaign_aggregate"), ("cases.toml", "cases")):
                require(manifest["files"][filename]["sha256"] == campaign["harness"][key + "_sha256"], f"Campaign harness mismatch: {filename}")
            require(not ((directory.parent / "partial/completion.json").exists() and (directory.parent / "final/completion.json").exists()), f"Superseded partial retained: {directory.parent}")

    groups = defaultdict(list)
    for file in EXPERIMENT.rglob("*"):
        if file.is_file() and "__pycache__" not in file.parts and "results" not in file.relative_to(EXPERIMENT).parts:
            if file.suffix in (".py", ".jl", ".ps1", ".sh", ".toml"):
                groups[digest(file)].append(str(file.relative_to(EXPERIMENT)))
    duplicates = [group for group in groups.values() if len(group) > 1]
    require(not duplicates, f"Duplicate maintained implementation files: {duplicates}")

    # Links to sparse historical packages are checked against Git's full index.
    docs = [ROOT / "README.md", ROOT / "docs/RESULTS_GUIDE.md", ROOT / "docs/REPOSITORY_LAYOUT.md", EXPERIMENT / "README.md"]
    for doc in docs:
        for target in re.findall(r"\]\(([^)]+)\)", doc.read_text(encoding="utf-8")):
            if target.startswith(("https://", "http://", "#")):
                continue
            target = target.split("#", 1)[0]
            link = inside(ROOT, str((doc.parent / target).relative_to(ROOT)))
            relative = link.relative_to(ROOT).as_posix().rstrip("/")
            require(exists(relative), f"Broken link in {doc.name}: {target}")
    print(f"Verified catalog, links, {len(manifests)} source manifests and {result_count} result exports; no duplicate maintained source files.")


if __name__ == "__main__":
    verify()
