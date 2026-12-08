"""Publish only optimized DARIA code and authenticated aggregate results."""

from __future__ import annotations

import argparse
import importlib.util
import json
import msvcrt
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import time


ORIGINAL_ROOT = Path(r"C:\DARIA_H23")
WORK_ROOT = Path(__file__).resolve().parent
RESULTS_ROOT = Path(
    os.environ.get("DARIA_OPT_RESULTS", r"C:\DARIA_H23_OPTGC_RESULTS")
)
CANDIDATE_SHA256 = (
    "d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a"
)
ATTEMPT_IDS = {
    2: "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-OPTGC-002",
    3: "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-OPTGC-002",
}
ARCHIVED_ATTEMPT_IDS = {
    2: "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-OPT-001",
    3: "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-OPT-001",
}

spec = importlib.util.spec_from_file_location(
    "daria_base_publisher", ORIGINAL_ROOT / "PUBLISH_COMPLETED_RUN.py"
)
if spec is None or spec.loader is None:
    raise RuntimeError("unable to load the authenticated base publisher")
base = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = base
spec.loader.exec_module(base)

base.runner.PACKAGE_ID = "DARIA_H23_OPTGC_WINDOWS_2CORE_002"
base.runner.CANDIDATE_SHA256 = CANDIDATE_SHA256
base.runner.ATTEMPT_IDS = ATTEMPT_IDS


CURATED_CODE = (
    (WORK_ROOT / "candidate_opt.jl", "candidate.jl"),
    (WORK_ROOT / "CREATE_PARTIAL_SNAPSHOT.py", "CREATE_PARTIAL_SNAPSHOT.py"),
    (WORK_ROOT / "OPTIMIZED_LINUX_RUN.py", "OPTIMIZED_LINUX_RUN.py"),
    (WORK_ROOT / "PIN_OPTIMIZED_DARIA_WORKERS.py", "PIN_OPTIMIZED_DARIA_WORKERS.py"),
    (WORK_ROOT / "PUBLISH_OPTIMIZED_RESULTS.py", "PUBLISH_OPTIMIZED_RESULTS.py"),
    (WORK_ROOT / "REPAIR_H3_INELIGIBLE.py", "REPAIR_H3_INELIGIBLE.py"),
    (WORK_ROOT / "opt_harness" / "campaign_aggregate.py", "harness/campaign_aggregate.py"),
    (WORK_ROOT / "opt_harness" / "cases-h2.toml", "harness/cases-h2.toml"),
    (WORK_ROOT / "opt_harness" / "cases-h3.toml", "harness/cases-h3.toml"),
    (WORK_ROOT / "opt_harness" / "prepare_campaign.py", "harness/prepare_campaign.py"),
    (WORK_ROOT / "opt_harness" / "receiver_adapter.jl", "harness/receiver_adapter.jl"),
    (WORK_ROOT / "opt_harness" / "run_campaign_worker.jl", "harness/run_campaign_worker.jl"),
    (WORK_ROOT / "opt_harness" / "run_profile.jl", "harness/run_profile.jl"),
    (
        ORIGINAL_ROOT / "app" / "scaffolds" / "h2" / "frozen" / "daria" /
        "runtime" / "src" / "current_routemap" / "joint_cbz_temporal_speed_s1.jl",
        "frozen/joint_cbz_temporal_speed_s1.jl",
    ),
)


def copy_file(source: Path, destination: Path) -> None:
    if not source.is_file():
        raise base.PublishError(f"curated source is absent: {source}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        destination.chmod(destination.stat().st_mode | stat.S_IWRITE)
    shutil.copy2(source, destination)
    destination.chmod(destination.stat().st_mode | stat.S_IWRITE)


def sync_code() -> None:
    root = base.REPO_ROOT / "code" / "optimized"
    for source, relative in CURATED_CODE:
        copy_file(source, root / relative)
    record = {
        "schema_version": 1,
        "candidate_sha256": CANDIDATE_SHA256,
        "h2_attempt_id": ATTEMPT_IDS[2],
        "h3_attempt_id": ATTEMPT_IDS[3],
        "scope": "optimized candidate, launcher, harness, and reused sparse-cache source",
    }
    (root / "OPTIMIZATION.json").write_text(
        json.dumps(record, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )


def completion_path(hydrophone: int) -> Path:
    return (
        RESULTS_ROOT / f"h{hydrophone}" / "campaign" / "aggregation" /
        "final" / "completion.json"
    )


def completion_digest(hydrophone: int) -> str | None:
    path = completion_path(hydrophone)
    return base.sha256_file(path) if path.is_file() else None


def sync_completed_run(hydrophone: int) -> tuple[int, str]:
    campaign = RESULTS_ROOT / f"h{hydrophone}" / "campaign"
    final = campaign / "aggregation" / "final"
    valid, code = base.runner.aggregate_complete(final, campaign, hydrophone)
    if not valid or code not in (0, 2):
        raise base.PublishError(
            f"optimized H{hydrophone} aggregate is not authenticated and terminal"
        )

    destination = base.REPO_ROOT / "results" / f"h{hydrophone}"
    destination.mkdir(parents=True, exist_ok=True)
    for name in (
        "summary.json", "frames.csv", "cells.csv", "diagnostics.json",
        "completion.json",
    ):
        copy_file(final / name, destination / name)
    copy_file(campaign / "campaign.toml", destination / "campaign.toml")
    gates = RESULTS_ROOT / f"h{hydrophone}" / "gates"
    for profile in ("anchor", "screen5"):
        for name in ("manifest.toml", "completion.toml"):
            copy_file(gates / profile / name, destination / "gates" / profile / name)

    base.write_ber_outputs(final / "cells.csv", destination)
    digest = base.sha256_file(final / "completion.json")
    metadata = {
        "schema_version": 1,
        "package_id": base.runner.PACKAGE_ID,
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "candidate_sha256": CANDIDATE_SHA256,
        "hydrophone": hydrophone,
        "aggregate_exit_code": code,
        "aggregate_completion_sha256": digest,
        "published_utc": base.utc_now(),
        "scope": "curated aggregate and BER-vs-SNR results; per-case binaries excluded",
    }
    (destination / "publication.json").write_text(
        json.dumps(metadata, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    base.write_export_checksums(destination)
    return code, digest


def marker_path(hydrophone: int) -> Path:
    return RESULTS_ROOT / f"published-h{hydrophone}.json"


def marker_matches(hydrophone: int) -> bool:
    digest = completion_digest(hydrophone)
    marker = marker_path(hydrophone)
    if digest is None or not marker.is_file():
        return False
    try:
        record = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return False
    return record.get("aggregate_completion_sha256") == digest


def publish(hydrophone: int) -> str:
    base.validate_repo()
    dirty = base.git("status", "--porcelain").stdout.strip()
    if dirty:
        # A failed validation can leave only the curated copy staged for the
        # next retry. Resume it when main has not moved underneath us.
        base.git("fetch", "origin", "main")
        local = base.git("rev-parse", "HEAD").stdout.strip()
        remote = base.git("rev-parse", "origin/main").stdout.strip()
        if local != remote:
            raise base.PublishError(
                "dirty optimized export cannot be resumed after remote main changed"
            )
    else:
        base.pull_if_initialized()
    sync_code()
    _, digest = sync_completed_run(hydrophone)
    commit = base.commit_and_push(
        f"Publish optimized authenticated H{hydrophone} BER-vs-SNR results"
    )
    marker_path(hydrophone).write_text(
        json.dumps(
            {
                "hydrophone": hydrophone,
                "aggregate_completion_sha256": digest,
                "git_commit": commit,
                "published_utc": base.utc_now(),
                "repository": "GabrielARL/daria-h23-results",
                "branch": "main",
            },
            indent=2,
            sort_keys=True,
        ) + "\n",
        encoding="utf-8",
    )
    return commit


def publish_code() -> str:
    base.validate_repo()
    base.pull_if_initialized()
    sync_code()
    return base.commit_and_push("Add algorithm- and allocation-optimized DARIA code")


def validate_partial_snapshot(source: Path, hydrophone: int) -> dict:
    manifest = source / "snapshot.json"
    if not manifest.is_file():
        raise base.PublishError(f"partial snapshot manifest is absent: {manifest}")
    try:
        record = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise base.PublishError(f"invalid partial snapshot manifest: {error}") from error
    required = {
        "status": "authenticated_partial_nonterminal",
        "terminal": False,
        "hydrophone": hydrophone,
        "candidate_sha256": CANDIDATE_SHA256,
        "campaign_expected_cases": 9024,
    }
    for name, expected in required.items():
        if record.get(name) != expected:
            raise base.PublishError(
                f"partial snapshot {name} differs: {record.get(name)!r}"
            )
    if record.get("attempt_id") not in {
        ATTEMPT_IDS[hydrophone], ARCHIVED_ATTEMPT_IDS[hydrophone]
    }:
        raise base.PublishError(
            f"partial snapshot attempt is not current or archived: "
            f"{record.get('attempt_id')!r}"
        )
    artifacts = record.get("artifact_sha256")
    if not isinstance(artifacts, dict) or not artifacts:
        raise base.PublishError("partial snapshot artifact hashes are absent")
    for name, expected in artifacts.items():
        path = source / name
        if not path.is_file() or base.sha256_file(path) != expected:
            raise base.PublishError(f"partial snapshot artifact differs: {name}")
    cases = record.get("atomic_cases_in_snapshot")
    if not isinstance(cases, int) or not 0 < cases < 9024:
        raise base.PublishError("partial snapshot case count is not non-terminal")
    return record


def publish_partial(hydrophone: int, source: Path) -> str:
    source = source.resolve(strict=True)
    record = validate_partial_snapshot(source, hydrophone)
    base.validate_repo()
    dirty = base.git("status", "--porcelain").stdout.strip()
    if dirty:
        # A prior interrupted copy may leave a recoverable partial export.
        # Continue only when the local commit still exactly matches remote main.
        base.git("fetch", "origin", "main")
        local = base.git("rev-parse", "HEAD").stdout.strip()
        remote = base.git("rev-parse", "origin/main").stdout.strip()
        if local != remote:
            raise base.PublishError(
                "dirty partial export cannot be resumed after remote main changed"
            )
    else:
        base.pull_if_initialized()
    sync_code()
    destination = base.REPO_ROOT / "results" / f"h{hydrophone}" / "partial"
    destination.mkdir(parents=True, exist_ok=True)
    for name in (*record["artifact_sha256"], "snapshot.json"):
        copy_file(source / name, destination / name)
    base.write_export_checksums(destination)
    cases = int(record["atomic_cases_in_snapshot"])
    return base.commit_and_push(
        f"Publish authenticated partial H{hydrophone} snapshot ({cases}/9024 cases)"
    )


def watch(interval: int) -> int:
    RESULTS_ROOT.mkdir(parents=True, exist_ok=True)
    lock_path = RESULTS_ROOT / ".optimized-publisher.lock"
    lock = lock_path.open("a+b")
    if lock_path.stat().st_size == 0:
        lock.write(b"0")
        lock.flush()
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        print("Another optimized result publisher is already watching.", flush=True)
        return 0
    print(f"Watching optimized runs for {base.REMOTE} main", flush=True)
    while True:
        pending = [hydrophone for hydrophone in (2, 3) if not marker_matches(hydrophone)]
        if not pending:
            print("Optimized H2 and H3 are published; watcher complete.", flush=True)
            return 0
        for hydrophone in pending:
            if completion_digest(hydrophone) is None:
                continue
            try:
                print(f"Published optimized H{hydrophone} at {publish(hydrophone)}", flush=True)
            except Exception as error:
                print(f"Optimized H{hydrophone} publication deferred: {error}", flush=True)
        time.sleep(interval)


def main() -> int:
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--watch", action="store_true")
    action.add_argument("--code", action="store_true")
    action.add_argument("--hydrophone", type=int, choices=(2, 3))
    action.add_argument("--partial-hydrophone", type=int, choices=(2, 3))
    parser.add_argument("--interval", type=int, default=60)
    parser.add_argument("--partial-path", type=Path)
    args = parser.parse_args()
    if args.code:
        print(publish_code())
        return 0
    if args.partial_hydrophone is not None:
        if args.partial_path is None:
            parser.error("--partial-path is required with --partial-hydrophone")
        print(publish_partial(args.partial_hydrophone, args.partial_path))
        return 0
    if args.hydrophone is not None:
        print(publish(args.hydrophone))
        return 0
    return watch(max(30, args.interval))


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, base.PublishError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise SystemExit(1)
