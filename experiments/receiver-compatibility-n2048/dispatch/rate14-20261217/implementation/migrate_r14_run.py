"""Migrate a preserved R14 run to a new source-bound implementation.

Only the registered source closure and run manifest are changed. Existing
receiver receipts/states are never rewritten or deleted; the migration report
records the parent run hash and every source byte that changed.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import tomllib
from datetime import datetime, timezone


ALLOWED_CHANGED = {
    "experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/implementation/r14_controller.py",
    "experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/implementation/r14_input_bundle.jl",
    "experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/implementation/r14_receiver_worker.jl",
}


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


def require(condition, message):
    if not condition:
        raise ValueError(message)


def migrate(root, repo, source_commit):
    root = Path(root).resolve()
    repo = Path(repo).resolve()
    run_path = root / "run.toml"
    registration_path = root / "registration.json"
    require(run_path.is_file() and registration_path.is_file(), "R14 run metadata is missing")
    old_run_sha = sha(run_path)
    run_text = run_path.read_text(encoding="utf-8")
    run = tomllib.loads(run_text)
    registration = json.loads(registration_path.read_text(encoding="utf-8"))
    require(registration["run_sha256"] == old_run_sha, "Existing registration hash differs")
    require(run["N"] == 2048 and run["rate"] == "1/4" and run["hydrophone"] == 2,
            "This migration is only for the preserved BIIA H2 R14 run")
    require(run["source_commit"] == "13e42da3ca28834ecfdc5238d1858807f8ad658c",
            "Unexpected parent source commit")

    replacements = {"source_commit": (run["source_commit"], source_commit)}
    changed = []
    updated_lines = run_text.splitlines(keepends=True)
    current_path = None
    for index, line in enumerate(updated_lines):
        if line.startswith("source_commit = "):
            updated_lines[index] = f'source_commit = "{source_commit}"\n'
        elif line.startswith("path = "):
            current_path = json.loads(line.split("=", 1)[1].strip())
        elif line.startswith("sha256 = ") and current_path:
            path = Path(current_path)
            require(path.is_file(), f"Registered source missing: {path}")
            actual = sha(path)
            expected = json.loads(line.split("=", 1)[1].strip())
            if actual != expected:
                relative = path.relative_to(repo).as_posix()
                require(relative in ALLOWED_CHANGED,
                        f"Unapproved source changed: {relative}")
                updated_lines[index] = f'sha256 = "{actual}"\n'
                changed.append({"path": relative, "old_sha256": expected, "new_sha256": actual})
            current_path = None

    require(set(item["path"] for item in changed) == ALLOWED_CHANGED,
            "Expected exactly the three R14 adapter source changes")
    for item in changed:
        target = root / "source_snapshot" / item["new_sha256"]
        if not target.exists():
            target.write_bytes((repo / item["path"]).read_bytes())
        require(sha(target) == item["new_sha256"], "New source snapshot hash differs")

    new_run_text = "".join(updated_lines)
    write_atomic(run_path, new_run_text)
    new_run_sha = sha(run_path)
    registration["run_sha256"] = new_run_sha
    registration["source_commit"] = source_commit
    registration["parent_run_sha256"] = old_run_sha
    registration["source_migration"] = {
        "kind": "non_numerical_adapter_source_migration",
        "parent_source_commit": "13e42da3ca28834ecfdc5238d1858807f8ad658c",
        "source_commit": source_commit,
        "changed_files": changed,
        "outputs_preserved": {
            "daria_completion_files": len(list((root / "daria" / "completion").glob("*.toml"))),
            "iris_completion_files": len(list((root / "iris" / "completion").glob("*.toml"))),
        },
    }
    write_atomic(registration_path, json.dumps(registration, indent=2, sort_keys=True) + "\n")
    report = {
        "status": "migrated_source_binding_only",
        "hostname": socket.gethostname(),
        "updated_utc": datetime.now(timezone.utc).isoformat(),
        "parent_run_sha256": old_run_sha,
        "run_sha256": new_run_sha,
        "source_commit": source_commit,
        "changed_files": changed,
        "outputs_preserved": registration["source_migration"]["outputs_preserved"],
        "queue_or_launch_flags_changed": False,
    }
    write_atomic(root / "source-migration.json", json.dumps(report, indent=2, sort_keys=True) + "\n")
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    args = parser.parse_args()
    migrate(args.root, args.repo, args.source_commit)
