"""Publish curated, authenticated DARIA results to a small Git repository.

This intentionally excludes the Julia/Python runtimes, depots, received data,
old-DARIA inputs, per-case binary traces, and the rest of the portable package.
"""

from __future__ import annotations

import argparse
import csv
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time


PACKAGE_ROOT = Path(__file__).resolve().parent
REPO_ROOT = Path(os.environ.get("DARIA_RESULTS_REPO", r"C:\DARIA_H23_PUBLISH"))
REMOTE = "https://github.com/GabrielARL/daria-h23-results.git"
PAYLOAD_BITS_BY_PILOT = {
    "p025": 2284,
    "p05": 2024,
    "p15": 1004,
}

sys.path.insert(0, str(PACKAGE_ROOT / "app"))
import portable_runner as runner  # noqa: E402


COMMON_FILES = (
    "EXPERIMENT_CARD.md",
    "README_FIRST.md",
    "RUNTIME_PROVENANCE.md",
    "LOW_MEMORY_LINUX_RUN.py",
    "PUBLISH_COMPLETED_RUN.py",
    "START_RESULT_PUBLISHER.bat",
    "app/portable_runner.py",
    "app/harness/campaign_aggregate.py",
    "app/harness/candidate.jl",
    "app/harness/cases-h2.toml",
    "app/harness/cases-h3.toml",
    "app/harness/prepare_campaign.py",
    "app/harness/receiver_adapter.jl",
    "app/harness/run_campaign_worker.jl",
    "app/harness/run_profile.jl",
    "app/scaffolds/h2/campaign.toml",
    "app/scaffolds/h2/frozen_sha256.csv",
    "app/scaffolds/h2/frozen/evidence/reference_index.csv",
    "app/scaffolds/h2/frozen/evidence/reference_receipt.toml",
    "app/scaffolds/h2/frozen/environment/Project.toml",
    "app/scaffolds/h2/frozen/environment/Manifest.toml",
    "app/scaffolds/h3/campaign.toml",
    "app/scaffolds/h3/frozen_sha256.csv",
    "app/scaffolds/h3/frozen/evidence/reference_index.csv",
    "app/scaffolds/h3/frozen/evidence/reference_receipt.toml",
    "app/scaffolds/h3/frozen/environment/Project.toml",
    "app/scaffolds/h3/frozen/environment/Manifest.toml",
)


class PublishError(RuntimeError):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def git(*args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["GCM_INTERACTIVE"] = "Never"
    completed = subprocess.run(
        ["git", "-C", str(REPO_ROOT), *args],
        check=False,
        capture_output=True,
        text=True,
        env=env,
    )
    if check and completed.returncode:
        detail = completed.stderr.strip() or completed.stdout.strip()
        raise PublishError(f"git {' '.join(args)} failed: {detail}")
    return completed


def validate_repo() -> None:
    if not (REPO_ROOT / ".git").is_dir():
        raise PublishError(f"results repository is absent: {REPO_ROOT}")
    actual = git("remote", "get-url", "origin").stdout.strip().rstrip("/")
    if actual.removesuffix(".git").lower() != REMOTE.removesuffix(".git").lower():
        raise PublishError(f"unexpected origin remote: {actual}")
    branch = git("branch", "--show-current").stdout.strip()
    if branch != "main":
        raise PublishError(f"results repository is not on main: {branch}")


def pull_if_initialized() -> None:
    if git("rev-parse", "--verify", "HEAD", check=False).returncode == 0:
        git("pull", "--rebase", "origin", "main")


def copy_file(source: Path, destination: Path) -> None:
    if not source.is_file():
        raise PublishError(f"curated source is absent: {source}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)


def sync_common_files() -> None:
    for relative in COMMON_FILES:
        copy_file(PACKAGE_ROOT / relative, REPO_ROOT / "code" / relative)


def bool_value(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes"}


def write_ber_outputs(cells_path: Path, destination: Path) -> None:
    by_cell: list[dict[str, object]] = []
    by_snr: dict[int, dict[str, object]] = {}
    with cells_path.open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            snr = int(float(row["snr_db"]))
            pilot = row["pilot"]
            try:
                payload_bits = PAYLOAD_BITS_BY_PILOT[pilot]
            except KeyError as error:
                raise PublishError(
                    f"unsupported pilot ratio in aggregate: {pilot!r}"
                ) from error
            scored = int(row["candidate_frames_scored"])
            expected = int(row["expected_frames"])
            errors = int(row["candidate_errors"])
            old_errors = int(row["old_errors"])
            candidate_bits = scored * payload_bits
            old_bits = expected * payload_bits
            cell = {
                "pilot": pilot,
                "capture": int(row["capture"]),
                "snr_db": snr,
                "payload_bits_per_frame": payload_bits,
                "candidate_frames_scored": scored,
                "candidate_total_bits": candidate_bits,
                "candidate_errors": errors,
                "candidate_ber": errors / candidate_bits if candidate_bits else "",
                "old_frames": expected,
                "old_total_bits": old_bits,
                "old_errors": old_errors,
                "old_ber": old_errors / old_bits if old_bits else "",
                "candidate_ineligible": int(row["candidate_ineligible"]),
                "all_outputs_eligible": bool_value(row["all_outputs_eligible"]),
            }
            by_cell.append(cell)
            aggregate = by_snr.setdefault(
                snr,
                {
                    "snr_db": snr,
                    "candidate_frames_scored": 0,
                    "candidate_total_bits": 0,
                    "candidate_errors": 0,
                    "old_frames": 0,
                    "old_total_bits": 0,
                    "old_errors": 0,
                    "candidate_ineligible": 0,
                },
            )
            for key in (
                "candidate_frames_scored",
                "candidate_total_bits",
                "candidate_errors",
                "old_frames",
                "old_total_bits",
                "old_errors",
                "candidate_ineligible",
            ):
                aggregate[key] = int(aggregate[key]) + int(cell[key])

    for aggregate in by_snr.values():
        candidate_bits = int(aggregate["candidate_total_bits"])
        old_bits = int(aggregate["old_total_bits"])
        aggregate["candidate_ber"] = (
            int(aggregate["candidate_errors"]) / candidate_bits
            if candidate_bits
            else ""
        )
        aggregate["old_ber"] = (
            int(aggregate["old_errors"]) / old_bits if old_bits else ""
        )

    def write_csv(path: Path, rows: list[dict[str, object]]) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
            writer.writeheader()
            writer.writerows(rows)

    write_csv(destination / "ber_vs_snr_by_cell.csv", by_cell)
    write_csv(destination / "ber_vs_snr.csv", [by_snr[key] for key in sorted(by_snr)])


def write_export_checksums(destination: Path) -> None:
    checksum = destination / "SHA256SUMS.txt"
    rows: list[str] = []
    for path in sorted(destination.rglob("*")):
        if path.is_file() and path != checksum:
            relative = path.relative_to(destination).as_posix()
            rows.append(f"{sha256_file(path)}  {relative}")
    checksum.write_text("\n".join(rows) + "\n", encoding="utf-8")


def completion_digest(hydrophone: int) -> str | None:
    path = (
        PACKAGE_ROOT
        / "results"
        / f"h{hydrophone}"
        / "campaign"
        / "aggregation"
        / "final"
        / "completion.json"
    )
    return sha256_file(path) if path.is_file() else None


def sync_completed_run(hydrophone: int) -> tuple[int, str]:
    campaign = PACKAGE_ROOT / "results" / f"h{hydrophone}" / "campaign"
    final = campaign / "aggregation" / "final"
    valid, code = runner.aggregate_complete(final, campaign, hydrophone)
    if not valid or code not in (0, 2):
        raise PublishError(f"H{hydrophone} aggregate is not authenticated and terminal")

    destination = REPO_ROOT / "results" / f"h{hydrophone}"
    destination.mkdir(parents=True, exist_ok=True)
    for name in (
        "summary.json",
        "frames.csv",
        "cells.csv",
        "diagnostics.json",
        "completion.json",
    ):
        copy_file(final / name, destination / name)
    copy_file(campaign / "campaign.toml", destination / "campaign.toml")

    gates = PACKAGE_ROOT / "results" / f"h{hydrophone}" / "gates"
    for profile in ("anchor", "screen5"):
        for name in ("manifest.toml", "completion.toml"):
            copy_file(gates / profile / name, destination / "gates" / profile / name)
        log = gates / f"{profile}.log"
        if log.is_file():
            copy_file(log, destination / "gates" / f"{profile}.log")

    write_ber_outputs(final / "cells.csv", destination)
    digest = sha256_file(final / "completion.json")
    metadata = {
        "schema_version": 1,
        "package_id": runner.PACKAGE_ID,
        "attempt_id": runner.ATTEMPT_IDS[hydrophone],
        "hydrophone": hydrophone,
        "aggregate_exit_code": code,
        "aggregate_completion_sha256": digest,
        "published_utc": utc_now(),
        "scope": "curated aggregate results; per-case binary traces excluded",
    }
    (destination / "publication.json").write_text(
        json.dumps(metadata, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    write_export_checksums(destination)
    return code, digest


def commit_and_push(message: str) -> str:
    git("add", "-A")
    staged = git("diff", "--cached", "--quiet", check=False)
    if staged.returncode not in (0, 1):
        raise PublishError("unable to inspect staged publication changes")
    if staged.returncode == 1:
        git("commit", "-m", message)
    git("push", "origin", "main")
    return git("rev-parse", "HEAD").stdout.strip()


def bootstrap() -> str:
    validate_repo()
    pull_if_initialized()
    sync_common_files()
    return commit_and_push("Add curated DARIA H2/H3 experiment code")


def publish(hydrophone: int) -> tuple[str, str]:
    validate_repo()
    pull_if_initialized()
    sync_common_files()
    _, digest = sync_completed_run(hydrophone)
    commit = commit_and_push(
        f"Publish authenticated H{hydrophone} aggregate and BER-vs-SNR results"
    )
    marker = PACKAGE_ROOT / "results" / f"published-h{hydrophone}.json"
    marker.write_text(
        json.dumps(
            {
                "hydrophone": hydrophone,
                "aggregate_completion_sha256": digest,
                "git_commit": commit,
                "published_utc": utc_now(),
                "repository": "GabrielARL/daria-h23-results",
                "branch": "main",
            },
            indent=2,
            sort_keys=True,
        )
        + "\n",
        encoding="utf-8",
    )
    return commit, digest


def marker_matches(hydrophone: int) -> bool:
    digest = completion_digest(hydrophone)
    marker = PACKAGE_ROOT / "results" / f"published-h{hydrophone}.json"
    if digest is None or not marker.is_file():
        return False
    try:
        record = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return False
    return record.get("aggregate_completion_sha256") == digest


def watch(interval: int) -> int:
    import msvcrt

    lock_path = PACKAGE_ROOT / "results" / ".publisher.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    lock = lock_path.open("a+b")
    lock.seek(0)
    if lock.tell() == 0 and lock_path.stat().st_size == 0:
        lock.write(b"0")
        lock.flush()
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        print("Another result publisher is already watching.", flush=True)
        return 0

    print(f"Watching completed runs for {REMOTE} main", flush=True)
    while True:
        pending = [h for h in (2, 3) if not marker_matches(h)]
        if not pending:
            print("H2 and H3 are published; watcher complete.", flush=True)
            return 0
        for hydrophone in pending:
            if completion_digest(hydrophone) is None:
                continue
            try:
                commit, _ = publish(hydrophone)
                print(f"Published H{hydrophone} at {commit}", flush=True)
            except Exception as error:  # retry external/transient failures
                print(f"H{hydrophone} publication deferred: {error}", flush=True)
        time.sleep(interval)


def main() -> int:
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--bootstrap", action="store_true")
    action.add_argument("--hydrophone", type=int, choices=(2, 3))
    action.add_argument("--watch", action="store_true")
    parser.add_argument("--interval", type=int, default=60)
    args = parser.parse_args()
    if args.bootstrap:
        print(bootstrap())
    elif args.hydrophone:
        print(publish(args.hydrophone)[0])
    else:
        return watch(max(30, args.interval))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, PublishError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise SystemExit(1)
