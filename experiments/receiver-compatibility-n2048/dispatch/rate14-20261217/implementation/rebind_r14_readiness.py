"""Rebind preserved R14 preflight evidence to a source-migrated run manifest."""
import argparse
import hashlib
import json
import os
from pathlib import Path


def sha(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def write_atomic(path, text):
    path = Path(path)
    temp = path.with_suffix(path.suffix + ".tmp")
    temp.write_text(text, encoding="utf-8", newline="\n")
    os.replace(temp, path)


def main(root):
    root = Path(root).resolve()
    run_sha = sha(root / "run.toml")
    registration = json.loads((root / "registration.json").read_text(encoding="utf-8"))
    readiness_path = root / "readiness.json"
    readiness = json.loads(readiness_path.read_text(encoding="utf-8"))
    if registration.get("run_sha256") != run_sha:
        raise ValueError("registration does not bind current run manifest")
    if readiness.get("status") != "passed":
        raise ValueError("preflight evidence is not passed")
    parent = readiness.get("run_sha256")
    if parent != registration.get("parent_run_sha256"):
        raise ValueError("readiness is not bound to the registered parent run")
    readiness["run_sha256"] = run_sha
    readiness["parent_run_sha256"] = parent
    readiness["source_migration"] = "source-migration.json"
    write_atomic(readiness_path, json.dumps(readiness, indent=2, sort_keys=True) + "\n")
    print(json.dumps({"status": "readiness_rebound", "parent_run_sha256": parent, "run_sha256": run_sha}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    main(parser.parse_args().root)
