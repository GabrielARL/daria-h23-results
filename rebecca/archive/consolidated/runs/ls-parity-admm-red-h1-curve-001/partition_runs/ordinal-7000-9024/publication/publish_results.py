#!/usr/bin/env python3
"""Publish authenticated campaign cases in exact, resumable batches of 20.

This controller intentionally lives outside the results repository.  The results
repository receives only case artifacts and publication metadata.
"""

from __future__ import annotations

import argparse
import contextlib
import csv
from datetime import datetime, timezone
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from typing import Iterable


SOURCE = Path(
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
    "ls-parity-admm-red-h1-curve-001"
)
RESULTS = Path(
    "/home/gabiel/Documents/GitHub/ls-parity-admm-red-h1-repeat-001-results"
)
CONTROL = SOURCE / "partition_runs/ordinal-7000-9024/publication"
CAMPAIGN_IO = (
    SOURCE
    / "frozen/rebecca/runtime/experiments/rebecca_red_curve_001/campaign_io.py"
)
SOURCE_LOCK = SOURCE / "frozen_sha256.csv"
EXPECTED_ATTEMPT = "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
EXPECTED_REMOTE = (
    "https://github.com/GabrielARL/"
    "ls-parity-admm-red-h1-repeat-001-results.git"
)
EXPECTED_BRANCH = "main"
INITIAL_SNAPSHOT_COMMIT = "076f06ed1263da755b5dab98684f2f20289e707f"
INITIAL_PUBLISHED = 2_468
EXPECTED_CASES = 9_024
BATCH_SIZE = 20
EXPECTED_INITIAL_PENDING_FINGERPRINT = (
    "f8c036e16079f515c16aab7fd575181bee7f7123c390d90b12d6cdb4928e34f0"
)
CASE_FILES = (
    "completion.toml",
    "input.toml",
    "lfm_trace.bin",
    "payload.bin",
    "result.toml",
    "trace.bin",
)
MANIFEST = "RESULTS_SHA256SUMS.txt"
CHECKLIST = "RUN_CHECKLIST.md"
STATUS = "publication-status.json"
README = "README.md"
RECEIPT_DIRECTORY = "run_receipts/publication"
ACTIVE_STATE = CONTROL / "active-state.json"
LOCK_PATH = CONTROL / ".publisher.lock"
STATE_HISTORY = CONTROL / "state-history"
PUSH_CONFIRMATIONS = CONTROL / "push-confirmations"
CHECKSUM_LINE = re.compile(r"^([0-9a-f]{64})  ((?:\./)?[^\n]+)$")
RECEIPT_NAME = re.compile(r"^run_receipts/publication/batch-([0-9]{4})\.json$")
CHECKLIST_LINE = re.compile(
    r"^- \[([ x])\] `([0-9]{4})` `([^`]+)`$"
)


class PublisherError(RuntimeError):
    """A publication invariant failed."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace(
        "+00:00", "Z"
    )


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def fsync_directory(path: Path) -> None:
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def atomic_bytes(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    temporary_path = Path(temporary)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary_path, path)
        fsync_directory(path.parent)
    except BaseException:
        with contextlib.suppress(FileNotFoundError):
            temporary_path.unlink()
        raise


def atomic_text(path: Path, content: str) -> None:
    atomic_bytes(path, content.encode("utf-8"))


def atomic_json(path: Path, value: object) -> None:
    atomic_text(path, json.dumps(value, indent=2, sort_keys=True) + "\n")


def git(*arguments: str, check: bool = True) -> str:
    environment = dict(os.environ)
    environment.update(
        {
            "GIT_TERMINAL_PROMPT": "0",
            "LC_ALL": "C",
        }
    )
    process = subprocess.run(
        ["git", *arguments],
        cwd=RESULTS,
        env=environment,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if check and process.returncode != 0:
        detail = (process.stderr or process.stdout).strip()
        raise PublisherError(f"git {' '.join(arguments)} failed: {detail}")
    return process.stdout


def git_lines(*arguments: str) -> list[str]:
    return [line for line in git(*arguments).splitlines() if line]


@contextlib.contextmanager
def exclusive_lock():
    CONTROL.mkdir(parents=True, exist_ok=True)
    descriptor = os.open(LOCK_PATH, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise PublisherError("another result publisher holds the lock") from exc
        os.ftruncate(descriptor, 0)
        record = f"pid={os.getpid()} acquired_utc={utc_now()}\n".encode("ascii")
        os.write(descriptor, record)
        os.fsync(descriptor)
        yield
    finally:
        with contextlib.suppress(OSError):
            fcntl.flock(descriptor, fcntl.LOCK_UN)
        os.close(descriptor)


def load_json(path: Path) -> dict:
    with path.open(encoding="utf-8") as stream:
        value = json.load(stream)
    if not isinstance(value, dict):
        raise PublisherError(f"expected an object in {path}")
    return value


def load_campaign_io():
    if not CAMPAIGN_IO.is_file():
        raise PublisherError(f"missing frozen campaign I/O module: {CAMPAIGN_IO}")
    import tomllib

    with (SOURCE / "campaign.toml").open("rb") as stream:
        campaign = tomllib.load(stream)
    if campaign.get("attempt_id") != EXPECTED_ATTEMPT:
        raise PublisherError("source campaign attempt changed")
    if campaign.get("population", {}).get("expected_cases") != EXPECTED_CASES:
        raise PublisherError("source campaign population changed")
    expected_lock_hash = campaign.get("provenance", {}).get("frozen_lock_sha256")
    if sha256(SOURCE_LOCK) != expected_lock_hash:
        raise PublisherError("source frozen lock hash changed")
    relative = CAMPAIGN_IO.relative_to(SOURCE / "frozen").as_posix()
    with SOURCE_LOCK.open(newline="", encoding="utf-8") as stream:
        matching = [row for row in csv.DictReader(stream) if row["relative_path"] == relative]
    if len(matching) != 1:
        raise PublisherError("frozen campaign I/O module is not uniquely source-locked")
    row = matching[0]
    if CAMPAIGN_IO.stat().st_size != int(row["bytes"]):
        raise PublisherError("frozen campaign I/O module size changed")
    if sha256(CAMPAIGN_IO) != row["sha256"]:
        raise PublisherError("frozen campaign I/O module hash changed")
    specification = importlib.util.spec_from_file_location(
        "ls_parity_publication_campaign_io", CAMPAIGN_IO
    )
    if specification is None or specification.loader is None:
        raise PublisherError("cannot load frozen campaign I/O module")
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module, campaign, row["sha256"]


def canonical_rows(campaign_io, campaign: dict) -> list[dict]:
    hydrophone = campaign_io.campaign_hydrophone(campaign)
    rows: list[dict] = []
    for ordinal, entry in enumerate(
        campaign_io.expected_cases(SOURCE, hydrophone), start=1
    ):
        identifier, pilot, capture, snr, frame, source_path = entry
        relative_path = source_path.relative_to(SOURCE).as_posix()
        rows.append(
            {
                "ordinal": ordinal,
                "case_id": identifier,
                "pilot": pilot,
                "capture": capture,
                "snr_db": snr,
                "frame": frame,
                "relative_path": relative_path,
                "source_path": source_path,
                "destination_path": RESULTS / relative_path,
            }
        )
    if len(rows) != EXPECTED_CASES:
        raise PublisherError(
            f"frozen campaign I/O produced {len(rows)} cases, expected {EXPECTED_CASES}"
        )
    if len({row["case_id"] for row in rows}) != EXPECTED_CASES:
        raise PublisherError("canonical case IDs are not unique")
    if len({row["relative_path"] for row in rows}) != EXPECTED_CASES:
        raise PublisherError("canonical case paths are not unique")
    return rows


def validate_case_file_set(path: Path) -> None:
    if not path.is_dir() or path.is_symlink():
        raise PublisherError(f"case path is not a regular directory: {path}")
    names: set[str] = set()
    for item in path.iterdir():
        mode = item.lstat().st_mode
        if not stat.S_ISREG(mode):
            raise PublisherError(f"non-regular item in case directory: {item}")
        names.add(item.name)
    if names != set(CASE_FILES):
        raise PublisherError(
            f"case directory file set mismatch at {path}: {sorted(names)}"
        )


def case_file_records(path: Path) -> dict[str, dict[str, int | str]]:
    validate_case_file_set(path)
    return {
        name: {"bytes": (path / name).stat().st_size, "sha256": sha256(path / name)}
        for name in CASE_FILES
    }


def validate_source_cases(campaign_io, campaign: dict, rows: list[dict]) -> set[int]:
    """Authenticate every source case directory without rehashing raw captures."""
    hydrophone = campaign_io.campaign_hydrophone(campaign)
    complete: set[int] = set()
    for row in rows:
        path = row["source_path"]
        if not path.exists():
            continue
        validate_case_file_set(path)
        _completion, errors = campaign_io.validate_case(
            path, row["case_id"], hydrophone
        )
        if errors:
            raise PublisherError(
                f"source case {row['ordinal']} failed validation: {errors}"
            )
        complete.add(row["ordinal"])
    return complete


def validate_source_integrity(campaign_io, campaign: dict) -> None:
    findings = {
        "frozen": campaign_io.validate_frozen(SOURCE, campaign),
        "data": campaign_io.validate_data_captures(SOURCE, campaign),
    }
    nonempty = {name: value for name, value in findings.items() if value}
    if nonempty:
        raise PublisherError(f"source campaign integrity failed: {nonempty}")


def pending_manifest_fingerprint(rows: list[dict], ordinals: Iterable[int]) -> str:
    text = "ordinal,case_id,path\n" + "".join(
        f"{ordinal},{rows[ordinal - 1]['case_id']},"
        f"{rows[ordinal - 1]['relative_path']}\n"
        for ordinal in sorted(ordinals)
    )
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def tracked_paths(commit: str = "HEAD") -> set[str]:
    return set(git_lines("ls-tree", "-r", "--name-only", commit))


def published_ordinals(rows: list[dict], commit: str = "HEAD") -> set[int]:
    by_path = {row["relative_path"]: row["ordinal"] for row in rows}
    grouped: dict[str, set[str]] = {}
    for path in git_lines("ls-tree", "-r", "--name-only", commit, "--", "cases"):
        parts = path.split("/")
        if len(parts) != 7 or parts[0] != "cases":
            raise PublisherError(f"unexpected tracked case artifact path: {path}")
        root = "/".join(parts[:-1])
        grouped.setdefault(root, set()).add(parts[-1])
    published: set[int] = set()
    for root, names in grouped.items():
        if root not in by_path:
            raise PublisherError(f"tracked case path is not canonical: {root}")
        if names != set(CASE_FILES):
            raise PublisherError(
                f"tracked case {root} does not contain exactly six files: {sorted(names)}"
            )
        published.add(by_path[root])
    return published


def validate_published_cases(
    campaign_io, campaign: dict, rows: list[dict], published: Iterable[int]
) -> None:
    hydrophone = campaign_io.campaign_hydrophone(campaign)
    for ordinal in sorted(published):
        row = rows[ordinal - 1]
        path = row["destination_path"]
        validate_case_file_set(path)
        _completion, errors = campaign_io.validate_case(
            path, row["case_id"], hydrophone
        )
        if errors:
            raise PublisherError(
                f"published case {ordinal} failed validation: {errors}"
            )


def parse_manifest_text(content: str) -> dict[str, str]:
    entries: dict[str, str] = {}
    for number, line in enumerate(content.splitlines(), start=1):
        match = CHECKSUM_LINE.fullmatch(line)
        if match is None:
            raise PublisherError(f"invalid checksum manifest line {number}")
        digest, path = match.groups()
        relative = path[2:] if path.startswith("./") else path
        normalized = f"./{relative}"
        candidate = Path(relative)
        if candidate.is_absolute() or ".." in candidate.parts or relative == MANIFEST:
            raise PublisherError(f"unsafe checksum manifest path: {path}")
        if normalized in entries:
            raise PublisherError(f"duplicate checksum manifest path: {path}")
        entries[normalized] = digest
    return entries


def manifest_at(commit: str = "HEAD") -> dict[str, str]:
    content = git("show", f"{commit}:{MANIFEST}")
    return parse_manifest_text(content)


def validate_manifest(
    entries: dict[str, str], expected_paths: set[str], skip_hash: set[str] | None = None
) -> None:
    skip_hash = skip_hash or set()
    expected_keys = {f"./{path}" for path in expected_paths if path != MANIFEST}
    if set(entries) != expected_keys:
        missing = sorted(expected_keys - set(entries))[:10]
        extra = sorted(set(entries) - expected_keys)[:10]
        raise PublisherError(
            f"checksum manifest coverage mismatch: missing={missing}, extra={extra}"
        )
    for manifest_path, digest in entries.items():
        relative = manifest_path[2:]
        if relative in skip_hash:
            continue
        path = RESULTS / relative
        if not path.is_file() or path.is_symlink():
            raise PublisherError(f"manifest target is not a regular file: {relative}")
        if sha256(path) != digest:
            content = path.read_bytes()
            crlf_digest = hashlib.sha256(content.replace(b"\n", b"\r\n")).hexdigest()
            if b"\x00" in content or crlf_digest != digest:
                raise PublisherError(f"checksum mismatch: {relative}")


def manifest_text(entries: dict[str, str]) -> str:
    return "".join(f"{entries[path]}  {path}\n" for path in sorted(entries))


def receipt_paths(commit: str = "HEAD") -> list[str]:
    paths = []
    for path in tracked_paths(commit):
        if RECEIPT_NAME.fullmatch(path):
            paths.append(path)
    return sorted(paths)


def validate_receipt_sequence(commit: str = "HEAD") -> int:
    receipts = receipt_paths(commit)
    expected = [f"{RECEIPT_DIRECTORY}/batch-{number:04d}.json" for number in range(1, len(receipts) + 1)]
    if receipts != expected:
        raise PublisherError("publication batch receipts are not consecutive")
    for number, path in enumerate(receipts, start=1):
        value = json.loads(git("show", f"{commit}:{path}"))
        if value.get("batch_number") != number or value.get("batch_size") != BATCH_SIZE:
            raise PublisherError(f"invalid publication receipt sequence at {path}")
        cases = value.get("cases")
        if not isinstance(cases, list) or len(cases) != BATCH_SIZE:
            raise PublisherError(f"receipt does not record exactly 20 cases: {path}")
    return len(receipts)


def validate_publication_metadata(
    rows: list[dict], published: set[int], receipt_count: int, commit: str = "HEAD"
) -> set[int]:
    tracked = tracked_paths(commit)
    if receipt_count == 0:
        unexpected = {CHECKLIST, STATUS} & tracked
        if unexpected:
            raise PublisherError(
                f"publication metadata exists without a batch receipt: {sorted(unexpected)}"
            )
        return published_ordinals(rows, INITIAL_SNAPSHOT_COMMIT)

    if not {CHECKLIST, STATUS} <= tracked:
        raise PublisherError("publication checklist or status is missing")
    initial = published_ordinals(rows, INITIAL_SNAPSHOT_COMMIT)
    if len(initial) != INITIAL_PUBLISHED:
        raise PublisherError("initial snapshot case count changed")
    receipt_ordinals: set[int] = set()
    for number in range(1, receipt_count + 1):
        path = f"{RECEIPT_DIRECTORY}/batch-{number:04d}.json"
        value = json.loads(git("show", f"{commit}:{path}"))
        base_commit = value.get("base_commit")
        if not isinstance(base_commit, str) or not re.fullmatch(
            r"[0-9a-f]{40}", base_commit
        ):
            raise PublisherError(f"receipt base commit is invalid: {path}")
        git("merge-base", "--is-ancestor", base_commit, commit)
        base_published = published_ordinals(rows, base_commit)
        cases = value["cases"]
        ordinals = [case.get("ordinal") for case in cases]
        if ordinals != sorted(ordinals) or len(set(ordinals)) != BATCH_SIZE:
            raise PublisherError(f"receipt ordinals are invalid: {path}")
        if receipt_ordinals & set(ordinals):
            raise PublisherError(f"receipt re-publishes an earlier case: {path}")
        if initial & set(ordinals):
            raise PublisherError(f"receipt re-publishes an initial snapshot case: {path}")
        if value.get("previous_published_count") != len(base_published):
            raise PublisherError(f"receipt previous count is invalid: {path}")
        if value.get("published_after") != len(base_published) + BATCH_SIZE:
            raise PublisherError(f"receipt after count is invalid: {path}")
        if base_published & set(ordinals):
            raise PublisherError(f"receipt republishes a case in its base: {path}")
        for case in cases:
            ordinal = case["ordinal"]
            if not 1 <= ordinal <= EXPECTED_CASES:
                raise PublisherError(f"receipt ordinal is invalid: {path}")
            row = rows[ordinal - 1]
            if (
                case.get("case_id") != row["case_id"]
                or case.get("relative_path") != row["relative_path"]
            ):
                raise PublisherError(f"receipt case identity is invalid: {path}")
            if case_file_records(row["destination_path"]) != case.get("files"):
                raise PublisherError(f"receipt file inventory is invalid: {path}")
        if source_case_inventory_digest(cases) != value.get(
            "source_case_inventory_sha256"
        ):
            raise PublisherError(f"receipt inventory digest is invalid: {path}")
        receipt_ordinals.update(ordinals)
    locally_accounted = initial | receipt_ordinals
    if not locally_accounted <= published:
        raise PublisherError(
            "snapshot or local publication receipt case is missing from repository"
        )

    status = json.loads(git("show", f"{commit}:{STATUS}"))
    if (
        status.get("latest_batch") != receipt_count
        or not isinstance(status.get("published_cases"), int)
        or status.get("latest_batch_receipt")
        != f"{RECEIPT_DIRECTORY}/batch-{receipt_count:04d}.json"
        or status.get("batch_size") != BATCH_SIZE
        or status.get("expected_cases") != EXPECTED_CASES
    ):
        raise PublisherError("publication-status.json disagrees with repository state")

    checklist = git("show", f"{commit}:{CHECKLIST}")
    parsed: dict[int, tuple[str, str]] = {}
    for line in checklist.splitlines():
        match = CHECKLIST_LINE.fullmatch(line)
        if match is None:
            continue
        mark, ordinal_text, identifier = match.groups()
        ordinal = int(ordinal_text)
        if ordinal in parsed:
            raise PublisherError(f"duplicate checklist ordinal: {ordinal}")
        parsed[ordinal] = (mark, identifier)
    if set(parsed) != set(range(1, EXPECTED_CASES + 1)):
        raise PublisherError("checklist does not contain every canonical ordinal once")
    checked: set[int] = set()
    for ordinal, (mark, identifier) in parsed.items():
        if identifier != rows[ordinal - 1]["case_id"]:
            raise PublisherError(f"checklist case ID mismatch at ordinal {ordinal}")
        if mark == "x":
            checked.add(ordinal)
    if checked != published:
        if not locally_accounted <= checked <= published:
            raise PublisherError(
                "checklist omits locally accounted cases or checks an absent case"
            )
    if status.get("published_cases") != len(checked):
        raise PublisherError("publication status differs from checklist count")
    return locally_accounted


def worktree_changes() -> set[str]:
    paths = set(git_lines("diff", "--name-only", "HEAD"))
    paths.update(git_lines("diff", "--cached", "--name-only", "HEAD"))
    paths.update(git_lines("ls-files", "--others", "--exclude-standard"))
    return paths


def assert_clean() -> None:
    changes = worktree_changes()
    if changes:
        raise PublisherError(f"results repository has unrelated changes: {sorted(changes)[:10]}")


def verify_repository_identity() -> str:
    if not RESULTS.is_dir() or not (RESULTS / ".git").exists():
        raise PublisherError(f"results repository is missing: {RESULTS}")
    branch = git("branch", "--show-current").strip()
    if branch != EXPECTED_BRANCH:
        raise PublisherError(f"expected branch {EXPECTED_BRANCH}, found {branch}")
    remote = git("remote", "get-url", "origin").strip()
    if remote.rstrip("/") != EXPECTED_REMOTE.rstrip("/"):
        raise PublisherError(f"unexpected origin URL: {remote}")
    if subprocess.run(
        ["git", "merge-base", "--is-ancestor", INITIAL_SNAPSHOT_COMMIT, "HEAD"],
        cwd=RESULTS,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    ).returncode != 0:
        raise PublisherError("initial verified snapshot is not an ancestor of HEAD")
    if sha256(SOURCE / "campaign.toml") != sha256(RESULTS / "campaign.toml"):
        raise PublisherError("results campaign.toml differs from source campaign.toml")
    changed_initial_receipts = git_lines(
        "diff",
        "--name-only",
        INITIAL_SNAPSHOT_COMMIT,
        "HEAD",
        "--",
        "run_receipts/snapshot-case-directories.txt",
        "run_receipts/snapshot-receipt.json",
        "run_receipts/ordinal-7000-9024/target-manifest.csv",
    )
    if changed_initial_receipts:
        raise PublisherError(
            f"initial snapshot receipts changed: {changed_initial_receipts}"
        )
    return git("rev-parse", "HEAD").strip()


def remote_sha() -> str:
    output = git("ls-remote", "--exit-code", "origin", f"refs/heads/{EXPECTED_BRANCH}")
    fields = output.strip().split()
    if len(fields) != 2 or fields[1] != f"refs/heads/{EXPECTED_BRANCH}":
        raise PublisherError("cannot resolve origin/main")
    return fields[0]


def pull_ff_only() -> str:
    assert_clean()
    git("pull", "--ff-only", "origin", EXPECTED_BRANCH)
    local = git("rev-parse", "HEAD").strip()
    remote = remote_sha()
    if local != remote:
        raise PublisherError(f"pull did not synchronize local and remote: {local} != {remote}")
    return local


def source_case_inventory_digest(cases: list[dict]) -> str:
    digest = hashlib.sha256()
    for case in cases:
        digest.update(str(case["ordinal"]).encode("ascii"))
        digest.update(b"\0")
        digest.update(case["relative_path"].encode("utf-8"))
        digest.update(b"\0")
        for name in CASE_FILES:
            digest.update(name.encode("ascii"))
            digest.update(b"\0")
            digest.update(case["files"][name]["sha256"].encode("ascii"))
            digest.update(b"\n")
    return digest.hexdigest()


def plan_batch(
    campaign_io,
    campaign: dict,
    campaign_io_hash: str,
    rows: list[dict],
    base_commit: str,
) -> dict | None:
    published = published_ordinals(rows, base_commit)
    receipt_count = validate_receipt_sequence(base_commit)
    locally_accounted = validate_publication_metadata(
        rows, published, receipt_count, base_commit
    )
    source_complete = validate_source_cases(campaign_io, campaign, rows)
    if not locally_accounted <= source_complete:
        raise PublisherError(
            "a snapshot or locally published case is no longer authenticated in the source"
        )
    available = sorted(source_complete - published)
    if len(available) < BATCH_SIZE:
        print(
            f"fewer than {BATCH_SIZE} unpublished authenticated cases remain: "
            f"{len(available)}"
        )
        return None
    selected = available[:BATCH_SIZE]
    cases = []
    for ordinal in selected:
        row = rows[ordinal - 1]
        files = case_file_records(row["source_path"])
        cases.append(
            {
                "ordinal": ordinal,
                "case_id": row["case_id"],
                "relative_path": row["relative_path"],
                "files": files,
            }
        )
    batch_number = receipt_count + 1
    receipt_path = f"{RECEIPT_DIRECTORY}/batch-{batch_number:04d}.json"
    expected_paths = {
        README,
        CHECKLIST,
        STATUS,
        MANIFEST,
        receipt_path,
    }
    for case in cases:
        expected_paths.update(
            f"{case['relative_path']}/{name}" for name in CASE_FILES
        )
    state = {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "batch_number": batch_number,
        "batch_size": BATCH_SIZE,
        "base_commit": base_commit,
        "remote_base_commit": base_commit,
        "planned_utc": utc_now(),
        "initial_snapshot_commit": INITIAL_SNAPSHOT_COMMIT,
        "previous_published_count": len(published),
        "published_after": len(published) + BATCH_SIZE,
        "source_authenticated_complete": len(source_complete),
        "unpublished_authenticated_before": len(available),
        "unpublished_authenticated_after": len(available) - BATCH_SIZE,
        "pending_manifest_sha256_before": pending_manifest_fingerprint(
            rows, available
        ),
        "frozen_campaign_io_sha256": campaign_io_hash,
        "source_case_inventory_sha256": "",
        "receipt_path": receipt_path,
        "expected_changed_paths": sorted(expected_paths),
        "cases": cases,
        "phase": "planned",
    }
    state["source_case_inventory_sha256"] = source_case_inventory_digest(cases)
    return state


def validate_state(state: dict, rows: list[dict]) -> None:
    required = {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "batch_size": BATCH_SIZE,
        "initial_snapshot_commit": INITIAL_SNAPSHOT_COMMIT,
    }
    for key, value in required.items():
        if state.get(key) != value:
            raise PublisherError(f"active publication state has invalid {key}")
    cases = state.get("cases")
    if not isinstance(cases, list) or len(cases) != BATCH_SIZE:
        raise PublisherError("active publication state does not contain 20 cases")
    ordinals = [case.get("ordinal") for case in cases]
    if ordinals != sorted(ordinals) or len(set(ordinals)) != BATCH_SIZE:
        raise PublisherError("active publication ordinals are not unique and sorted")
    for case in cases:
        ordinal = case["ordinal"]
        if not isinstance(ordinal, int) or not 1 <= ordinal <= EXPECTED_CASES:
            raise PublisherError("active publication contains an invalid ordinal")
        row = rows[ordinal - 1]
        if (
            case.get("case_id") != row["case_id"]
            or case.get("relative_path") != row["relative_path"]
            or set(case.get("files", {})) != set(CASE_FILES)
        ):
            raise PublisherError(f"active publication identity changed at ordinal {ordinal}")
    if source_case_inventory_digest(cases) != state.get("source_case_inventory_sha256"):
        raise PublisherError("active publication source inventory digest changed")


def validate_state_sources(state: dict, campaign_io, campaign: dict, rows: list[dict]) -> None:
    hydrophone = campaign_io.campaign_hydrophone(campaign)
    for case in state["cases"]:
        row = rows[case["ordinal"] - 1]
        validate_case_file_set(row["source_path"])
        _completion, errors = campaign_io.validate_case(
            row["source_path"], row["case_id"], hydrophone
        )
        if errors:
            raise PublisherError(
                f"planned source case {case['ordinal']} failed validation: {errors}"
            )
        if case_file_records(row["source_path"]) != case["files"]:
            raise PublisherError(
                f"planned source case {case['ordinal']} changed after planning"
            )


def copy_case_atomically(case: dict) -> None:
    source = SOURCE / case["relative_path"]
    destination = RESULTS / case["relative_path"]
    if destination.exists():
        if case_file_records(destination) != case["files"]:
            raise PublisherError(f"existing destination differs: {destination}")
        return
    git_directory = Path(git("rev-parse", "--git-dir").strip())
    if not git_directory.is_absolute():
        git_directory = RESULTS / git_directory
    staging = (
        git_directory
        / "publication-staging"
        / f"batch-{int(case['ordinal']):04d}"
        / case["relative_path"]
    )
    if staging.exists():
        if case_file_records(staging) != case["files"]:
            raise PublisherError(f"staged destination differs: {staging}")
    else:
        staging.mkdir(parents=True, exist_ok=False)
        for name in CASE_FILES:
            source_file = source / name
            destination_file = staging / name
            shutil.copyfile(source_file, destination_file)
            with destination_file.open("rb") as stream:
                os.fsync(stream.fileno())
        fsync_directory(staging)
        if case_file_records(staging) != case["files"]:
            raise PublisherError(f"staged copy verification failed: {staging}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    os.rename(staging, destination)
    fsync_directory(destination.parent)
    if case_file_records(destination) != case["files"]:
        raise PublisherError(f"destination copy verification failed: {destination}")


def checklist_text(
    rows: list[dict], published_after: set[int], state: dict
) -> str:
    lines = [
        "# Canonical run checklist",
        "",
        (
            f"Published and authenticated: **{len(published_after):,} / "
            f"{EXPECTED_CASES:,}**. Updated by publication batch "
            f"**{state['batch_number']:04d}** at `{state['planned_utc']}`."
        ),
        "",
        "`[x]` means the canonical case is authenticated and present in this results "
        "repository. `[ ]` means it has not yet been published here.",
        "",
    ]
    last_group = None
    for row in rows:
        group = (row["pilot"], row["capture"])
        if group != last_group:
            if last_group is not None:
                lines.append("")
            lines.append(f"## {row['pilot']} / Red {row['capture']}")
            lines.append("")
            last_group = group
        mark = "x" if row["ordinal"] in published_after else " "
        lines.append(
            f"- [{mark}] `{row['ordinal']:04d}` `{row['case_id']}`"
        )
    lines.append("")
    return "\n".join(lines)


def status_record(state: dict) -> dict:
    return {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "batch_size": BATCH_SIZE,
        "expected_cases": EXPECTED_CASES,
        "initial_snapshot_commit": INITIAL_SNAPSHOT_COMMIT,
        "latest_batch": state["batch_number"],
        "latest_batch_base_commit": state["base_commit"],
        "latest_batch_receipt": state["receipt_path"],
        "published_cases": state["published_after"],
        "source_authenticated_complete_at_plan": state[
            "source_authenticated_complete"
        ],
        "unpublished_authenticated_complete_after": (
            state["unpublished_authenticated_after"]
        ),
        "updated_utc": state["planned_utc"],
    }


def publication_block(status: dict) -> str:
    return "\n".join(
        [
            "<!-- publication-status:start -->",
            "## Current publication status",
            "",
            "| Item | Value |",
            "| --- | ---: |",
            f"| Published authenticated cases | **{status['published_cases']:,} / {EXPECTED_CASES:,}** |",
            f"| Latest 20-case batch | `{status['latest_batch']:04d}` |",
            f"| Authenticated source cases at batch planning | {status['source_authenticated_complete_at_plan']:,} |",
            f"| Complete source cases not yet published | {status['unpublished_authenticated_complete_after']:,} |",
            f"| Updated (UTC) | `{status['updated_utc']}` |",
            "",
            f"See [{CHECKLIST}]({CHECKLIST}) for every canonical run and "
            f"[{status['latest_batch_receipt']}]({status['latest_batch_receipt']}) "
            "for the latest immutable batch receipt.",
            "<!-- publication-status:end -->",
        ]
    )


def read_file_at(commit: str, path: str) -> str:
    return git("show", f"{commit}:{path}")


def render_readme(base_commit: str, status: dict) -> str:
    content = read_file_at(base_commit, README)
    block = publication_block(status)
    start_marker = "<!-- publication-status:start -->"
    end_marker = "<!-- publication-status:end -->"
    if start_marker in content or end_marker in content:
        if content.count(start_marker) != 1 or content.count(end_marker) != 1:
            raise PublisherError("README publication status markers are malformed")
        start = content.index(start_marker)
        end = content.index(end_marker) + len(end_marker)
        return content[:start] + block + content[end:]
    title = "# LS parity-ADMM Red H1 results\n"
    if not content.startswith(title):
        raise PublisherError("README title changed unexpectedly")
    content = content.replace("## Snapshot boundary", "## Initial snapshot boundary", 1)
    old_paragraph = (
        "The case list was frozen at a graceful pause boundary. The broader campaign "
        "was then resumed and was running when this snapshot was prepared. Results "
        "completed after the timestamp above are intentionally absent and require a "
        "later commit."
    )
    new_paragraph = (
        "The initial case list was frozen at a graceful pause boundary. The broader "
        "campaign was then resumed. Cases completed after the timestamp above were "
        "absent from the initial snapshot commit; immutable 20-case batch receipts "
        "record subsequent additions."
    )
    if old_paragraph not in content:
        raise PublisherError("README initial snapshot paragraph changed unexpectedly")
    content = content.replace(old_paragraph, new_paragraph, 1)
    insertion = len(title)
    return content[:insertion] + "\n" + block + "\n" + content[insertion:]


def receipt_record(state: dict) -> dict:
    return {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "batch_number": state["batch_number"],
        "batch_size": BATCH_SIZE,
        "base_commit": state["base_commit"],
        "planned_utc": state["planned_utc"],
        "previous_published_count": state["previous_published_count"],
        "published_after": state["published_after"],
        "source_authenticated_complete_at_plan": state[
            "source_authenticated_complete"
        ],
        "frozen_campaign_io_sha256": state["frozen_campaign_io_sha256"],
        "source_case_inventory_sha256": state["source_case_inventory_sha256"],
        "pending_manifest_sha256_before": state[
            "pending_manifest_sha256_before"
        ],
        "cases": state["cases"],
    }


def prepare_and_commit(state: dict, rows: list[dict]) -> str:
    base = state["base_commit"]
    head = git("rev-parse", "HEAD").strip()
    if head != base:
        raise PublisherError(f"cannot prepare batch on HEAD {head}; expected {base}")
    allowed = set(state["expected_changed_paths"])
    changes = worktree_changes()
    if not changes <= allowed:
        raise PublisherError(
            f"worktree contains changes outside active batch: {sorted(changes - allowed)}"
        )
    base_paths = tracked_paths(base)
    entries = manifest_at(base)
    validate_manifest(entries, base_paths, skip_hash=allowed)

    for case in state["cases"]:
        copy_case_atomically(case)

    published_before = published_ordinals(rows, base)
    published_after = published_before | {case["ordinal"] for case in state["cases"]}
    if len(published_after) != state["published_after"]:
        raise PublisherError("published count after planned batch is inconsistent")

    status = status_record(state)
    atomic_text(RESULTS / CHECKLIST, checklist_text(rows, published_after, state))
    atomic_json(RESULTS / STATUS, status)
    atomic_text(RESULTS / README, render_readme(base, status))
    atomic_json(RESULTS / state["receipt_path"], receipt_record(state))

    for relative in sorted(allowed - {MANIFEST}):
        path = RESULTS / relative
        if not path.is_file() or path.is_symlink():
            raise PublisherError(f"planned result is not a regular file: {relative}")
    expected_after = base_paths | (allowed - {MANIFEST}) | {MANIFEST}
    entries = {
        f"./{relative}": sha256(RESULTS / relative)
        for relative in sorted(expected_after - {MANIFEST})
    }
    atomic_text(RESULTS / MANIFEST, manifest_text(entries))
    validate_manifest(entries, expected_after)

    git("add", "--", *sorted(allowed))
    staged = set(git_lines("diff", "--cached", "--name-only", "HEAD"))
    if staged != allowed:
        raise PublisherError(
            f"staged scope mismatch: missing={sorted(allowed - staged)}, "
            f"extra={sorted(staged - allowed)}"
        )
    remaining = set(git_lines("diff", "--name-only", "HEAD"))
    untracked = set(git_lines("ls-files", "--others", "--exclude-standard"))
    if remaining != allowed or untracked:
        raise PublisherError(
            f"worktree scope changed before commit: remaining={sorted(remaining)}, "
            f"untracked={sorted(untracked)}"
        )
    message = (
        f"results: publish 20 cases in batch {state['batch_number']:04d} "
        f"({state['published_after']}/{EXPECTED_CASES})"
    )
    git("commit", "--no-gpg-sign", "-m", message)
    commit = git("rev-parse", "HEAD").strip()
    if git("rev-parse", "HEAD^").strip() != base:
        raise PublisherError("publication commit does not have the planned base parent")
    changed = set(git_lines("diff-tree", "--no-commit-id", "--name-only", "-r", commit))
    if changed != allowed:
        raise PublisherError(
            f"publication commit scope mismatch: missing={sorted(allowed - changed)}, "
            f"extra={sorted(changed - allowed)}"
        )
    state["phase"] = "committed"
    state["commit_sha"] = commit
    atomic_json(ACTIVE_STATE, state)
    return commit


def validate_committed_state(state: dict, rows: list[dict]) -> str:
    base = state["base_commit"]
    head = git("rev-parse", "HEAD").strip()
    if head == base:
        return ""
    if git("rev-parse", "HEAD^").strip() != base:
        raise PublisherError("HEAD is neither the active base nor its one publication commit")
    expected = set(state["expected_changed_paths"])
    changed = set(git_lines("diff-tree", "--no-commit-id", "--name-only", "-r", head))
    if changed != expected:
        raise PublisherError("recovered publication commit has the wrong file scope")
    if worktree_changes():
        raise PublisherError("worktree changed after the publication commit")
    receipt = json.loads(git("show", f"{head}:{state['receipt_path']}"))
    if receipt != receipt_record(state):
        raise PublisherError("recovered publication receipt differs from active state")
    entries = manifest_at(head)
    validate_manifest(entries, tracked_paths(head))
    published = published_ordinals(rows, head)
    if len(published) != state["published_after"]:
        raise PublisherError("recovered publication commit has the wrong case count")
    git("fsck", "--full", "--no-dangling")
    state["phase"] = "committed"
    state["commit_sha"] = head
    atomic_json(ACTIVE_STATE, state)
    return head


def confirm_push(state: dict, commit: str) -> None:
    remote = remote_sha()
    if remote == state["base_commit"]:
        git("push", "origin", f"{commit}:refs/heads/{EXPECTED_BRANCH}")
        remote = remote_sha()
    elif remote != commit:
        raise PublisherError(
            f"origin/main diverged during active batch: remote={remote}, "
            f"base={state['base_commit']}, commit={commit}"
        )
    if remote != commit:
        raise PublisherError(f"remote SHA confirmation failed: {remote} != {commit}")
    confirmation = {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "batch_number": state["batch_number"],
        "batch_size": BATCH_SIZE,
        "commit_sha": commit,
        "remote": EXPECTED_REMOTE,
        "remote_ref": f"refs/heads/{EXPECTED_BRANCH}",
        "remote_confirmed_sha": remote,
        "confirmed_utc": utc_now(),
        "receipt_path": state["receipt_path"],
    }
    confirmation_path = PUSH_CONFIRMATIONS / f"batch-{state['batch_number']:04d}.json"
    if confirmation_path.exists():
        previous = load_json(confirmation_path)
        stable_keys = set(confirmation) - {"confirmed_utc"}
        if any(previous.get(key) != confirmation[key] for key in stable_keys):
            raise PublisherError("existing push confirmation conflicts with active state")
    else:
        atomic_json(confirmation_path, confirmation)
    state["phase"] = "pushed"
    state["commit_sha"] = commit
    state["remote_confirmed_sha"] = remote
    state["confirmed_utc"] = confirmation["confirmed_utc"]
    atomic_json(ACTIVE_STATE, state)
    STATE_HISTORY.mkdir(parents=True, exist_ok=True)
    history = STATE_HISTORY / f"batch-{state['batch_number']:04d}.json"
    if history.exists():
        raise PublisherError(f"state history already exists: {history}")
    os.replace(ACTIVE_STATE, history)
    fsync_directory(STATE_HISTORY)
    print(
        f"pushed batch {state['batch_number']:04d}: 20 cases; "
        f"published {state['published_after']}/{EXPECTED_CASES}; commit {commit}"
    )


def execute_active_batch(campaign_io, campaign: dict, rows: list[dict]) -> None:
    state = load_json(ACTIVE_STATE)
    validate_state(state, rows)
    validate_state_sources(state, campaign_io, campaign, rows)
    commit = validate_committed_state(state, rows)
    if not commit:
        commit = prepare_and_commit(state, rows)
        commit = validate_committed_state(state, rows)
    confirm_push(state, commit)


def publish_one(campaign_io, campaign: dict, campaign_io_hash: str, rows: list[dict]) -> bool:
    if ACTIVE_STATE.exists():
        print("resuming active publication batch")
        execute_active_batch(campaign_io, campaign, rows)
        return True
    base = pull_ff_only()
    verify_repository_identity()
    assert_clean()
    state = plan_batch(campaign_io, campaign, campaign_io_hash, rows, base)
    if state is None:
        return False
    atomic_json(ACTIVE_STATE, state)
    execute_active_batch(campaign_io, campaign, rows)
    return True


def check_only(campaign_io, campaign: dict, campaign_io_hash: str, rows: list[dict]) -> None:
    head = verify_repository_identity()
    if ACTIVE_STATE.exists():
        state = load_json(ACTIVE_STATE)
        validate_state(state, rows)
        print(
            f"active recovery state: batch {state['batch_number']:04d}, "
            f"phase {state.get('phase')}"
        )
        raise PublisherError("finish the active recovery before a clean check")
    assert_clean()
    remote = remote_sha()
    if remote != head:
        raise PublisherError(f"local HEAD differs from origin/main: {head} != {remote}")
    paths = tracked_paths(head)
    entries = manifest_at(head)
    validate_manifest(entries, paths)
    published = published_ordinals(rows, head)
    validate_published_cases(campaign_io, campaign, rows, published)
    receipt_count = validate_receipt_sequence(head)
    locally_accounted = validate_publication_metadata(
        rows, published, receipt_count, head
    )
    print("running full frozen campaign audit for check-only validation")
    audit = campaign_io.audit_campaign(SOURCE)
    findings = {
        "corrupt": audit["corrupt"],
        "staging": audit["staging"],
        "frozen": audit["frozen_errors"],
        "data": audit["data_errors"],
    }
    nonempty = {name: value for name, value in findings.items() if value}
    if nonempty:
        raise PublisherError(f"full source audit failed: {nonempty}")
    complete_ids = {entry[0] for entry in audit["complete"]}
    by_id = {row["case_id"]: row["ordinal"] for row in rows}
    source_complete = {by_id[identifier] for identifier in complete_ids}
    if not locally_accounted <= source_complete:
        raise PublisherError(
            "snapshot or locally published results are not a subset of the source audit"
        )
    available = sorted(source_complete - published)
    pending_fingerprint = pending_manifest_fingerprint(rows, available)
    if head == INITIAL_SNAPSHOT_COMMIT:
        if pending_fingerprint != EXPECTED_INITIAL_PENDING_FINGERPRINT:
            raise PublisherError(
                "initial pending manifest fingerprint differs from the independent audit"
            )
    print("check-only validation: passed")
    print(f"frozen campaign_io.py: {campaign_io_hash}")
    print(f"local and origin/main: {head}")
    print(f"published authenticated cases: {len(published)}/{EXPECTED_CASES}")
    print(
        f"snapshot and local-receipt cases: {len(locally_accounted)}/{EXPECTED_CASES}"
    )
    print(f"source authenticated cases: {len(source_complete)}/{EXPECTED_CASES}")
    print(f"unpublished authenticated cases: {len(available)}")
    print(f"pending manifest SHA-256: {pending_fingerprint}")
    print(f"full 20-case batches ready: {len(available) // BATCH_SIZE}")
    print(f"remainder after full batches: {len(available) % BATCH_SIZE}")
    if len(available) >= BATCH_SIZE:
        selected = available[:BATCH_SIZE]
        print(
            f"next dry-run batch ordinals: {selected[0]}..{selected[-1]} "
            f"({', '.join(str(value) for value in selected)})"
        )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Publish exact authenticated result batches of 20"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("check", help="read-only full audit and next-batch dry run")
    subparsers.add_parser("publish-one", help="commit, push, and confirm one 20-case batch")
    run_parser = subparsers.add_parser(
        "run", help="publish full 20-case batches until fewer than 20 remain"
    )
    run_parser.add_argument(
        "--max-batches",
        type=int,
        default=None,
        help="optional safety cap; omitted means all currently ready full batches",
    )
    arguments = parser.parse_args()
    if arguments.command == "run" and arguments.max_batches is not None:
        if arguments.max_batches < 1:
            parser.error("--max-batches must be positive")
    return arguments


def main() -> int:
    arguments = parse_args()
    try:
        with exclusive_lock():
            campaign_io, campaign, campaign_io_hash = load_campaign_io()
            rows = canonical_rows(campaign_io, campaign)
            if arguments.command == "check":
                check_only(campaign_io, campaign, campaign_io_hash, rows)
            else:
                validate_source_integrity(campaign_io, campaign)
                if arguments.command == "publish-one":
                    publish_one(campaign_io, campaign, campaign_io_hash, rows)
                else:
                    completed = 0
                    while (
                        arguments.max_batches is None
                        or completed < arguments.max_batches
                    ):
                        if not publish_one(
                            campaign_io, campaign, campaign_io_hash, rows
                        ):
                            break
                        completed += 1
                    print(
                        f"publication run finished after {completed} pushed batch(es)"
                    )
        return 0
    except PublisherError as exc:
        print(f"publication error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
