#!/usr/bin/env python3
"""Publish curated N=2048 code and each authenticated H1-H3 aggregate."""

from __future__ import annotations

import argparse
import csv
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


PACKAGE_ROOT = Path(r"C:\DARIA_H23")
WORK_ROOT = Path(__file__).resolve().parent
RESULTS_ROOT = Path(r"C:\DARIA_N2048_ALGOPT2_RESULTS")
EXPERIMENT_PATH = Path("experiments") / "normalized-error-n2048"
ACTIVE_ATTEMPT = "active-set-005"
ATTEMPT_SUFFIX = "N2048-ALGOPT-ACTIVESET-SINGLE-005"
IMPLEMENTATION_PATH = Path("attempts") / ACTIVE_ATTEMPT / "implementation"
CANDIDATE_SHA256 = (
    "7b037d402c10d364520f4075c2da403a0def39fe20e489de4b605b738676e42c"
)
ATTEMPT_IDS = {
    hydrophone: (
        f"DARIA-SIMP-NORMALIZED-ERROR-RED-H{hydrophone}-"
        f"{ATTEMPT_SUFFIX}"
    )
    for hydrophone in (1, 2, 3)
}
AGGREGATE_ARTIFACTS = {
    "summary.json",
    "frames.csv",
    "cells.csv",
    "ber_vs_snr.csv",
    "diagnostics.json",
}
PARTIAL_ARTIFACTS = {
    "snapshot.json",
    "frames.csv",
    "cells.csv",
    "ber_vs_snr.csv",
    "diagnostics.json",
    "campaign.toml",
}

spec = importlib.util.spec_from_file_location(
    "daria_n2048_base_publisher", PACKAGE_ROOT / "PUBLISH_COMPLETED_RUN.py"
)
if spec is None or spec.loader is None:
    raise RuntimeError("unable to load the authenticated base publisher")
base = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = base
spec.loader.exec_module(base)


CURATED_CODE = (
    ("candidate_opt.jl", IMPLEMENTATION_PATH / "candidate.jl"),
    ("N2048_CAMPAIGN.py", "scripts/N2048_CAMPAIGN.py"),
    ("PUBLISH_N2048_RESULTS.py", "scripts/PUBLISH_N2048_RESULTS.py"),
    ("WATCH_N2048_CAMPAIGN.sh", "scripts/WATCH_N2048_CAMPAIGN.sh"),
    (
        "SUPERVISE_N2048_CAMPAIGN.ps1",
        "scripts/SUPERVISE_N2048_CAMPAIGN.ps1",
    ),
    (
        "SUPERVISE_N2048_PUBLISHER.ps1",
        "scripts/SUPERVISE_N2048_PUBLISHER.ps1",
    ),
    (
        "VALIDATE_N2048_ENDPOINT.jl",
        "scripts/VALIDATE_N2048_ENDPOINT.jl",
    ),
    (
        "n2048_harness/run_campaign_worker.jl",
        "harness/run_campaign_worker.jl",
    ),
    (
        "n2048_harness/receiver_adapter.jl",
        "harness/receiver_adapter.jl",
    ),
    (
        "n2048_harness/campaign_aggregate.py",
        "harness/campaign_aggregate.py",
    ),
    (
        "n2048_harness/create_partial_snapshot.py",
        "harness/create_partial_snapshot.py",
    ),
    ("n2048_harness/cases.toml", "harness/cases.toml"),
)


def experiment_root() -> Path:
    return base.REPO_ROOT / EXPERIMENT_PATH


def attempt_root() -> Path:
    return experiment_root() / "attempts" / ACTIVE_ATTEMPT


def source_file(deployed_relative: str, exported_relative: str | Path) -> Path:
    """Support the live workspace and the canonical repository scripts folder."""
    deployed = WORK_ROOT / deployed_relative
    if deployed.is_file():
        return deployed
    exported = WORK_ROOT.parent / exported_relative
    if WORK_ROOT.name == "scripts" and exported.is_file():
        return exported
    raise base.PublishError(f"curated source is absent: {deployed}")


def copy_file(source: Path, destination: Path) -> None:
    if not source.is_file():
        raise base.PublishError(f"curated source is absent: {source}")
    if source.resolve() == destination.resolve():
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        destination.chmod(destination.stat().st_mode | stat.S_IWRITE)
    shutil.copy2(source, destination)
    destination.chmod(destination.stat().st_mode | stat.S_IWRITE)


def prepare_repo() -> None:
    base.validate_repo()
    dirty = base.git("status", "--porcelain").stdout.strip()
    if dirty:
        base.git("fetch", "origin", "main")
        local = base.git("rev-parse", "HEAD").stdout.strip()
        remote = base.git("rev-parse", "origin/main").stdout.strip()
        if local != remote:
            raise base.PublishError(
                "dirty N=2048 export cannot resume after remote main changed"
            )
    else:
        base.pull_if_initialized()


def verify_shared_source_pins(root: Path, sources: list[tuple[Path, Path]]) -> None:
    """Keep shared source bytes immutable while an earlier attempt refers to them."""
    incoming = {
        relative.as_posix(): base.sha256_file(source)
        for source, relative in sources if relative.parts[0] == "harness"
    }
    for manifest_path in sorted((root / "attempts").glob("*/manifest.json")):
        if manifest_path.parent.name == ACTIVE_ATTEMPT:
            continue
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            files = manifest["files"]
            if not isinstance(files, dict):
                raise ValueError("files is not a source map")
            for name, record in files.items():
                path = record["path"]
                expected = record["sha256"]
                if path in incoming and incoming[path] != expected:
                    raise base.PublishError(
                        f"shared source {name} is pinned by {manifest_path.parent.name}; "
                        "publish changed harness code under a versioned path before updating it"
                    )
        except (OSError, json.JSONDecodeError, KeyError, TypeError, ValueError) as error:
            raise base.PublishError(
                f"cannot authenticate shared source pins in {manifest_path}: {error}"
            ) from error


def sync_code() -> None:
    root = experiment_root()
    sources = [
        (source_file(deployed, relative), Path(relative))
        for deployed, relative in CURATED_CODE
    ]
    if base.sha256_file(sources[0][0]) != CANDIDATE_SHA256:
        raise base.PublishError("published candidate source hash differs")
    verify_shared_source_pins(root, sources)
    for source, relative in sources:
        copy_file(source, root / relative)
    record = {
        "schema_version": 1,
        "candidate_sha256": CANDIDATE_SHA256,
        "campaign_attempt_suffix": ATTEMPT_SUFFIX,
        "optimization": (
            "exact active-set parity projection, unit-weight fast path, "
            "and exact objective receipt reuse"
        ),
        "cost_function_changed": False,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "ldpc_k": 3060,
        "ldpc_n": 12240,
        "pilot_fractions": [0.024509803921568627, 0.05, 0.15],
        "hydrophones": [1, 2, 3],
        "comparison_scope": "standalone_n2048_no_matched_baseline",
        "deadline_enforcement": "between_completed_outer_updates",
        "early_stop_on_crc": True,
        "ber_requires_syndrome_zero": False,
        "worker_policy": "one_physical_core_memory_stable",
    }
    (root / "experiment.json").write_text(
        json.dumps(record, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    current = {
        "schema_version": 1,
        "active_attempt": ACTIVE_ATTEMPT,
        "attempt_id_suffix": ATTEMPT_SUFFIX,
    }
    (root / "current.json").write_text(
        json.dumps(current, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n"
    )
    manifest = {
        "schema_version": 1,
        "attempt_id_suffix": ATTEMPT_SUFFIX,
        "candidate_sha256": CANDIDATE_SHA256,
        "files": {
            relative.name: {
                "path": relative.as_posix(),
                "sha256": base.sha256_file(root / relative),
            }
            for _, relative in sources
            if relative.parent == IMPLEMENTATION_PATH or relative.parts[0] == "harness"
        },
    }
    (attempt_root() / "manifest.json").write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )


def commit_and_push(message: str) -> str:
    """Commit only this publisher's experiment, never unrelated staged work."""
    prefix = EXPERIMENT_PATH.as_posix() + "/"
    staged_paths = base.git("diff", "--cached", "--name-only", "-z").stdout.split("\0")
    unrelated = [path for path in staged_paths if path and not path.startswith(prefix)]
    if unrelated:
        raise base.PublishError(
            "unrelated staged files prevent N=2048 publication: " + ", ".join(unrelated[:5])
        )
    base.git("add", "-A", "--", EXPERIMENT_PATH.as_posix())
    staged = base.git("diff", "--cached", "--quiet", check=False)
    if staged.returncode not in (0, 1):
        raise base.PublishError("unable to inspect staged N=2048 publication changes")
    if staged.returncode == 1:
        base.git("commit", "-m", message)
    base.git("push", "origin", "main")
    return base.git("rev-parse", "HEAD").stdout.strip()


def final_root(hydrophone: int) -> Path:
    return RESULTS_ROOT / f"h{hydrophone}" / "campaign" / "aggregation" / "final"


def validate_final(hydrophone: int) -> tuple[dict, str]:
    root = final_root(hydrophone)
    completion_path = root / "completion.json"
    summary_path = root / "summary.json"
    try:
        completion = json.loads(completion_path.read_text(encoding="utf-8"))
        summary = json.loads(summary_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise base.PublishError(f"invalid N=2048 H{hydrophone} aggregate: {error}")
    hashes = completion.get("artifact_sha256")
    if (
        completion.get("status") != "complete_integrity_passed"
        or completion.get("attempt_id") != ATTEMPT_IDS[hydrophone]
        or completion.get("hydrophone") != hydrophone
        or not isinstance(hashes, dict)
        or set(hashes) != AGGREGATE_ARTIFACTS
    ):
        raise base.PublishError("N=2048 aggregate completion identity differs")
    for name, expected in hashes.items():
        path = root / name
        if not path.is_file() or base.sha256_file(path) != expected:
            raise base.PublishError(f"N=2048 aggregate artifact differs: {name}")
    required = {
        "status": "complete_integrity_passed",
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "expected_cases": 9024,
        "atomic_cases": 9024,
        "scored_payloads": 9024,
        "missing_cases": 0,
        "invalid_cases": 0,
        "ineligible_cases": 0,
        "integrity_complete": True,
        "performance_gate_evaluated": False,
        "candidate_sha256": CANDIDATE_SHA256,
    }
    for name, expected in required.items():
        if summary.get(name) != expected:
            raise base.PublishError(
                f"N=2048 H{hydrophone} summary {name} differs: "
                f"{summary.get(name)!r}"
            )
    campaign = root.parent.parent / "campaign.toml"
    if summary.get("campaign_manifest_sha256") != base.sha256_file(campaign):
        raise base.PublishError("N=2048 campaign manifest hash differs")
    return summary, base.sha256_file(completion_path)


def validate_partial(source: Path, hydrophone: int) -> tuple[dict, str]:
    completion_path = source / "completion.json"
    snapshot_path = source / "snapshot.json"
    try:
        completion = json.loads(completion_path.read_text(encoding="utf-8"))
        snapshot = json.loads(snapshot_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise base.PublishError(f"invalid N=2048 H{hydrophone} partial: {error}")
    hashes = completion.get("artifact_sha256")
    if (
        completion.get("status") != "authenticated_partial_nonterminal"
        or completion.get("attempt_id") != ATTEMPT_IDS[hydrophone]
        or completion.get("hydrophone") != hydrophone
        or not isinstance(hashes, dict)
        or set(hashes) != PARTIAL_ARTIFACTS
    ):
        raise base.PublishError("N=2048 partial completion identity differs")
    for name, expected in hashes.items():
        path = source / name
        if not path.is_file() or base.sha256_file(path) != expected:
            raise base.PublishError(f"N=2048 partial artifact differs: {name}")
    cases = snapshot.get("atomic_cases_in_snapshot")
    scored = snapshot.get("scored_payloads_in_snapshot")
    ineligible = snapshot.get("ineligible_cases")
    required = {
        "status": "authenticated_partial_nonterminal",
        "terminal": False,
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "expected_cases": 9024,
        "integrity_verified_for_included_cases": True,
        "invalid_cases": 0,
        "performance_gate_evaluated": False,
        "candidate_sha256": CANDIDATE_SHA256,
    }
    for name, expected in required.items():
        if snapshot.get(name) != expected:
            raise base.PublishError(
                f"N=2048 H{hydrophone} partial {name} differs: "
                f"{snapshot.get(name)!r}"
            )
    if not isinstance(cases, int) or not 0 < cases < 9024:
        raise base.PublishError("N=2048 partial case count is not nonterminal")
    if (
        not isinstance(scored, int)
        or not isinstance(ineligible, int)
        or scored < 0
        or ineligible < 0
        or scored + ineligible != cases
    ):
        raise base.PublishError("N=2048 partial scored/ineligible counts differ")
    if completion.get("atomic_cases_in_snapshot") != cases:
        raise base.PublishError("N=2048 partial case count differs")
    if snapshot.get("campaign_manifest_sha256") != base.sha256_file(
        source / "campaign.toml"
    ):
        raise base.PublishError("N=2048 partial campaign manifest hash differs")
    return snapshot, base.sha256_file(completion_path)


def publish_partial(hydrophone: int, source: Path) -> str:
    source = source.resolve(strict=True)
    snapshot, digest = validate_partial(source, hydrophone)
    prepare_repo()
    if (attempt_root() / "results" / f"h{hydrophone}" / "final" / "completion.json").is_file():
        raise base.PublishError("this attempt already has a final export; a partial export is redundant")
    sync_code()
    destination = attempt_root() / "results" / f"h{hydrophone}" / "partial"
    destination.mkdir(parents=True, exist_ok=True)
    expected_files = PARTIAL_ARTIFACTS | {"completion.json", "publication.json", "SHA256SUMS.txt"}
    for existing in destination.iterdir():
        if existing.is_file() and existing.name not in expected_files:
            raise base.PublishError(f"unexpected existing partial artifact: {existing.name}")
    for name in (*sorted(PARTIAL_ARTIFACTS), "completion.json"):
        copy_file(source / name, destination / name)
    publication = {
        "schema_version": 1,
        "status": "authenticated_partial_nonterminal",
        "terminal": False,
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "candidate_sha256": CANDIDATE_SHA256,
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "partial_completion_sha256": digest,
        "atomic_cases_in_snapshot": snapshot["atomic_cases_in_snapshot"],
        "scored_payloads_in_snapshot": snapshot["scored_payloads_in_snapshot"],
        "ineligible_cases": snapshot["ineligible_cases"],
        "scope": "curated nonterminal N=2048 progress snapshot; per-case binaries excluded",
        "published_utc": base.utc_now(),
    }
    (destination / "publication.json").write_text(
        json.dumps(publication, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    base.write_export_checksums(destination)
    cases = snapshot["atomic_cases_in_snapshot"]
    return commit_and_push(
        f"Publish authenticated partial N=2048 H{hydrophone} results ({cases}/9024 cases)"
    )


def partial_retirement_targets(
    hydrophone: int, final_source: Path, summary: dict
) -> list[tuple[Path, str]]:
    """Authenticate a redundant partial before preparing its exact deletion list."""
    partial = attempt_root() / "results" / f"h{hydrophone}" / "partial"
    if not partial.exists():
        return []
    if partial.is_symlink() or not partial.is_dir():
        raise base.PublishError("partial retirement requires a real artifact directory")
    try:
        partial.resolve().relative_to(attempt_root().resolve())
    except ValueError as error:
        raise base.PublishError("partial retirement escaped the current attempt") from error
    known = PARTIAL_ARTIFACTS | {"completion.json", "publication.json", "SHA256SUMS.txt"}
    targets = sorted(partial.iterdir())
    if any(path.name not in known or path.is_symlink() or not path.is_file() for path in targets):
        raise base.PublishError("partial retirement found an unexpected artifact")
    snapshot, _ = validate_partial(partial, hydrophone)
    for key in ("attempt_id", "candidate_sha256"):
        if snapshot[key] != summary[key]:
            raise base.PublishError(f"partial and final {key} differ")

    compared = ("bit_errors", "decoded_bits", "status", "ber_eligible")
    def frame_map(path: Path, expected_count: int) -> dict[str, dict]:
        with path.open(encoding="utf-8", newline="") as handle:
            reader = csv.DictReader(handle)
            if not {"case_id", *compared}.issubset(reader.fieldnames or []):
                raise base.PublishError("frame table omits retirement comparison fields")
            rows = {}
            for row in reader:
                case_id = row["case_id"]
                if not case_id or case_id in rows:
                    raise base.PublishError("frame table contains missing or duplicate case IDs")
                rows[case_id] = row
        if len(rows) != expected_count:
            raise base.PublishError("frame table count differs from its authenticated receipt")
        return rows

    partial_rows = frame_map(partial / "frames.csv", snapshot["atomic_cases_in_snapshot"])
    final_rows = frame_map(final_source / "frames.csv", summary["atomic_cases"])
    for case_id, row in partial_rows.items():
        final_row = final_rows.get(case_id)
        if final_row is None or any(row[key] != final_row[key] for key in compared):
            raise base.PublishError(f"partial case differs from final export: {case_id}")
    return [(path, base.sha256_file(path)) for path in targets]


def retire_partial(targets: list[tuple[Path, str]]) -> None:
    if not targets:
        return
    # Check every exact target again before removing any file. The canonical
    # final has already been copied and verified by the caller. Git retains the
    # previous partial receipt and data in the preceding publication commit.
    for path, expected in targets:
        if path.is_symlink() or not path.is_file() or base.sha256_file(path) != expected:
            raise base.PublishError(f"partial changed before retirement: {path}")
    for path, _ in targets:
        path.unlink()
    targets[0][0].parent.rmdir()


def publish(hydrophone: int) -> str:
    summary, digest = validate_final(hydrophone)
    prepare_repo()
    source = final_root(hydrophone)
    retirement = partial_retirement_targets(hydrophone, source, summary)
    sync_code()
    destination = attempt_root() / "results" / f"h{hydrophone}" / "final"
    destination.mkdir(parents=True, exist_ok=True)
    for name in (*sorted(AGGREGATE_ARTIFACTS), "completion.json"):
        copy_file(source / name, destination / name)
    campaign = source.parent.parent / "campaign.toml"
    copy_file(campaign, destination / "campaign.toml")
    publication = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_IDS[hydrophone],
        "candidate_sha256": CANDIDATE_SHA256,
        "hydrophone": hydrophone,
        "ofdm_nc": 2048,
        "ldpc_rate": "1/4",
        "aggregate_completion_sha256": digest,
        "candidate_total_errors": summary["candidate_total_errors"],
        "scope": "curated standalone N=2048 BER-vs-SNR aggregate; no matched baseline",
        "published_utc": base.utc_now(),
    }
    (destination / "publication.json").write_text(
        json.dumps(publication, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    base.write_export_checksums(destination)
    completion = json.loads((destination / "completion.json").read_text(encoding="utf-8"))
    if base.sha256_file(destination / "completion.json") != digest:
        raise base.PublishError("exported final completion differs before partial retirement")
    for name, expected in completion["artifact_sha256"].items():
        if base.sha256_file(destination / name) != expected:
            raise base.PublishError(f"exported final artifact differs before partial retirement: {name}")
    if base.sha256_file(destination / "campaign.toml") != summary["campaign_manifest_sha256"]:
        raise base.PublishError("exported final manifest differs before partial retirement")
    retire_partial(retirement)
    commit = commit_and_push(
        f"Publish authenticated N=2048 H{hydrophone} BER-vs-SNR results"
    )
    marker = RESULTS_ROOT / f"published-h{hydrophone}.json"
    marker.write_text(
        json.dumps(
            {
                "hydrophone": hydrophone,
                "aggregate_completion_sha256": digest,
                "git_commit": commit,
                "published_utc": base.utc_now(),
                "branch": "main",
            },
            indent=2,
            sort_keys=True,
        )
        + "\n",
        encoding="utf-8",
    )
    return commit


def marker_matches(hydrophone: int) -> bool:
    completion = final_root(hydrophone) / "completion.json"
    marker = RESULTS_ROOT / f"published-h{hydrophone}.json"
    if not completion.is_file() or not marker.is_file():
        return False
    try:
        record = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return False
    return record.get("aggregate_completion_sha256") == base.sha256_file(completion)


def watch(interval: int) -> int:
    RESULTS_ROOT.mkdir(parents=True, exist_ok=True)
    lock_path = RESULTS_ROOT / ".publisher.lock"
    lock = lock_path.open("a+b")
    if lock_path.stat().st_size == 0:
        lock.write(b"0")
        lock.flush()
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        print("Another N=2048 publisher is already watching.", flush=True)
        return 0
    log = RESULTS_ROOT / "publisher-errors.log"
    while True:
        pending = [h for h in (1, 2, 3) if not marker_matches(h)]
        if not pending:
            print("N=2048 H1-H3 are published.", flush=True)
            return 0
        for hydrophone in pending:
            if not (final_root(hydrophone) / "completion.json").is_file():
                continue
            try:
                print(f"Published N=2048 H{hydrophone} at {publish(hydrophone)}", flush=True)
            except Exception as error:
                with log.open("a", encoding="utf-8") as handle:
                    handle.write(f"{base.utc_now()} H{hydrophone}: {error}\n")
                print(f"N=2048 H{hydrophone} publication deferred: {error}", flush=True)
        time.sleep(interval)


def main() -> int:
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--watch", action="store_true")
    action.add_argument("--code", action="store_true")
    action.add_argument("--hydrophone", type=int, choices=(1, 2, 3))
    action.add_argument("--partial-hydrophone", type=int, choices=(1, 2, 3))
    parser.add_argument("--partial-path", type=Path)
    parser.add_argument("--interval", type=int, default=60)
    args = parser.parse_args()
    if args.code:
        prepare_repo()
        sync_code()
        print(commit_and_push("Update authenticated N=2048 H1-H3 campaign code"))
        return 0
    if args.hydrophone is not None:
        print(publish(args.hydrophone))
        return 0
    if args.partial_hydrophone is not None:
        if args.partial_path is None:
            parser.error("--partial-path is required with --partial-hydrophone")
        print(publish_partial(args.partial_hydrophone, args.partial_path))
        return 0
    return watch(max(30, args.interval))


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, base.PublishError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise SystemExit(1)
