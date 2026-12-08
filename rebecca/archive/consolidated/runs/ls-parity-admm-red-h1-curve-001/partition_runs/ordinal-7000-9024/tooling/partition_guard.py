#!/usr/bin/env python3
"""Prepare, audit, and verify a disjoint ordinal range of the frozen campaign."""

from __future__ import annotations

import argparse
import csv
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import platform
import sys
import tempfile
from typing import Iterable


EXPECTED_CASES = 9_024
EXPECTED_ATTEMPT = "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
EXPECTED_WORKER_SHA256 = (
    "44caf9b42be99d22f1cda248489c59631b5ebd7bfab99d697cf859faf7953d62"
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def atomic_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise


def load_campaign_io(root: Path):
    module_root = (
        root
        / "frozen"
        / "rebecca"
        / "runtime"
        / "experiments"
        / "rebecca_red_curve_001"
    )
    sys.path.insert(0, str(module_root))
    import campaign_io  # type: ignore

    return campaign_io


def clean_audit(root: Path, campaign_io):
    audit = campaign_io.audit_campaign(root)
    findings = {
        "corrupt": audit["corrupt"],
        "staging": audit["staging"],
        "frozen": audit["frozen_errors"],
        "data": audit["data_errors"],
    }
    nonempty = {name: value for name, value in findings.items() if value}
    if nonempty:
        raise RuntimeError(f"campaign integrity findings: {nonempty}")
    if audit["campaign"]["attempt_id"] != EXPECTED_ATTEMPT:
        raise RuntimeError("campaign attempt ID changed")
    return audit


def ordinal_rows(root: Path, campaign_io, audit) -> dict[int, dict]:
    hydrophone = campaign_io.campaign_hydrophone(audit["campaign"])
    rows: dict[int, dict] = {}
    for ordinal, entry in enumerate(campaign_io.expected_cases(root, hydrophone), 1):
        identifier, pilot, capture, snr, frame, path = entry
        rows[ordinal] = {
            "ordinal": ordinal,
            "case_id": identifier,
            "pilot": pilot,
            "capture": capture,
            "snr_db": snr,
            "frame": frame,
            "worker": (ordinal - 1) % 2 + 1,
            "path": path,
        }
    if len(rows) != EXPECTED_CASES:
        raise RuntimeError(f"expected {EXPECTED_CASES} ordinal rows, found {len(rows)}")
    return rows


def complete_ordinals(audit, rows: dict[int, dict]) -> set[int]:
    by_id = {row["case_id"]: ordinal for ordinal, row in rows.items()}
    return {by_id[item[0]] for item in audit["complete"]}


def case_inventory_digest(root: Path, ordinals: Iterable[int], rows: dict[int, dict]) -> str:
    digest = hashlib.sha256()
    for ordinal in sorted(ordinals):
        case_root = rows[ordinal]["path"]
        if not case_root.is_dir():
            raise RuntimeError(f"preexisting case disappeared: ordinal {ordinal}")
        for path in sorted(item for item in case_root.rglob("*") if item.is_file()):
            relative = path.relative_to(root).as_posix().encode("utf-8")
            digest.update(relative)
            digest.update(b"\0")
            digest.update(sha256(path).encode("ascii"))
            digest.update(b"\n")
    return digest.hexdigest()


def tool_hashes(tool_root: Path) -> dict[str, str]:
    names = (
        "run_worker_range.jl",
        "partition_guard.py",
        "launch_range.sh",
        "status_range.sh",
        "pause_range.sh",
    )
    return {name: sha256(tool_root / name) for name in names}


def target_manifest_text(
    root: Path, rows: dict[int, dict], start: int, stop: int
) -> str:
    from io import StringIO

    output = StringIO(newline="")
    fields = ("ordinal", "case_id", "pilot", "capture", "snr_db", "frame", "worker", "path")
    writer = csv.DictWriter(output, fieldnames=fields, lineterminator="\n")
    writer.writeheader()
    for ordinal in range(start, stop + 1):
        row = dict(rows[ordinal])
        row["path"] = row["path"].relative_to(root).as_posix()
        writer.writerow(row)
    return output.getvalue()


def load_plan(path: Path) -> dict:
    with path.open(encoding="utf-8") as stream:
        return json.load(stream)


def command_prepare(args) -> None:
    root = args.campaign.resolve()
    run_root = root / "partition_runs" / args.label
    plan_path = run_root / "partition-plan.json"
    campaign_io = load_campaign_io(root)
    audit = clean_audit(root, campaign_io)
    rows = ordinal_rows(root, campaign_io, audit)
    complete = complete_ordinals(audit, rows)
    target = set(range(args.start, args.stop + 1))
    worker_source = (
        root
        / "frozen/rebecca/runtime/experiments/ls_parity_admm_red_h1_curve_001/run_worker.jl"
    )
    if sha256(worker_source) != EXPECTED_WORKER_SHA256:
        raise RuntimeError("frozen LS worker hash changed")

    if plan_path.exists():
        plan = load_plan(plan_path)
        if (
            plan["attempt_id"] != EXPECTED_ATTEMPT
            or plan["ordinal_start"] != args.start
            or plan["ordinal_stop"] != args.stop
            or plan["partition_label"] != args.label
        ):
            raise RuntimeError("existing partition plan does not match this launch")
        before = set(plan["preexisting_complete_ordinals"])
        if complete - before - target:
            raise RuntimeError("cases outside this partition appeared after plan creation")
        if not before <= complete:
            raise RuntimeError("a preexisting complete case disappeared")
        digest = case_inventory_digest(root, before, rows)
        if digest != plan["preexisting_case_inventory_sha256"]:
            raise RuntimeError("preexisting case artifacts changed")
        print("existing partition plan: passed")
        print(f"range: {args.start}..{args.stop}")
        print(f"target already complete: {len(complete & target)}/{len(target)}")
        return

    run_root.mkdir(parents=True, exist_ok=True)
    plan = {
        "schema_version": 1,
        "attempt_id": EXPECTED_ATTEMPT,
        "partition_label": args.label,
        "ordinal_start": args.start,
        "ordinal_stop": args.stop,
        "target_cases": len(target),
        "first_case_id": rows[args.start]["case_id"],
        "last_case_id": rows[args.stop]["case_id"],
        "preexisting_complete_count": len(complete),
        "preexisting_target_complete_count": len(complete & target),
        "preexisting_complete_ordinals": sorted(complete),
        "preexisting_case_inventory_sha256": case_inventory_digest(root, complete, rows),
        "campaign_toml_sha256": sha256(root / "campaign.toml"),
        "frozen_lock_sha256": sha256(root / "frozen_sha256.csv"),
        "frozen_worker_sha256": sha256(worker_source),
        "tool_sha256": tool_hashes(args.tool_root.resolve()),
        "host": platform.node(),
        "platform": platform.platform(),
        "prepared_utc": datetime.now(timezone.utc).isoformat(),
    }
    atomic_text(plan_path, json.dumps(plan, indent=2, sort_keys=True) + "\n")
    atomic_text(
        run_root / "target-manifest.csv",
        target_manifest_text(root, rows, args.start, args.stop),
    )
    print("new partition plan: passed")
    print(f"range: {args.start}..{args.stop}")
    print(f"target already complete: {len(complete & target)}/{len(target)}")
    print(f"target missing: {len(target - complete)}")


def command_verify(args) -> None:
    root = args.campaign.resolve()
    run_root = root / "partition_runs" / args.label
    plan = load_plan(run_root / "partition-plan.json")
    campaign_io = load_campaign_io(root)
    audit = clean_audit(root, campaign_io)
    rows = ordinal_rows(root, campaign_io, audit)
    complete = complete_ordinals(audit, rows)
    before = set(plan["preexisting_complete_ordinals"])
    target = set(range(args.start, args.stop + 1))
    expected = before | target
    if complete != expected:
        missing_target = sorted(target - complete)
        unexpected = sorted(complete - expected)
        raise RuntimeError(
            f"partition completion mismatch: missing target={missing_target[:10]} "
            f"unexpected outside={unexpected[:10]}"
        )
    digest = case_inventory_digest(root, before, rows)
    if digest != plan["preexisting_case_inventory_sha256"]:
        raise RuntimeError("preexisting case artifacts changed")
    for ordinal in target:
        input_record = campaign_io.load_toml(rows[ordinal]["path"] / "input.toml")
        if input_record["worker_index"] != rows[ordinal]["worker"]:
            raise RuntimeError(f"worker parity mismatch at ordinal {ordinal}")
    receipt = {
        "schema_version": 1,
        "status": "complete",
        "attempt_id": EXPECTED_ATTEMPT,
        "partition_label": args.label,
        "ordinal_start": args.start,
        "ordinal_stop": args.stop,
        "target_valid": len(target),
        "new_target_cases": len(target - before),
        "valid_after": len(complete),
        "missing_after": EXPECTED_CASES - len(complete),
        "preexisting_case_inventory_sha256": digest,
        "frozen_lock_sha256": sha256(root / "frozen_sha256.csv"),
        "target_manifest_sha256": sha256(run_root / "target-manifest.csv"),
        "completed_utc": datetime.now(timezone.utc).isoformat(),
    }
    atomic_text(
        run_root / "partition-completion.json",
        json.dumps(receipt, indent=2, sort_keys=True) + "\n",
    )
    print("partition verification: passed")
    print(f"target valid: {len(target)}/{len(target)}")
    print(f"campaign valid after shard: {len(complete)}/{EXPECTED_CASES}")
    print(f"campaign missing after shard: {EXPECTED_CASES - len(complete)}")


def command_status(args) -> None:
    root = args.campaign.resolve()
    campaign_io = load_campaign_io(root)
    audit = clean_audit(root, campaign_io)
    rows = ordinal_rows(root, campaign_io, audit)
    complete = complete_ordinals(audit, rows)
    target = set(range(args.start, args.stop + 1))
    print(f"target valid: {len(complete & target)}/{len(target)}")
    print(f"campaign valid: {len(complete)}/{EXPECTED_CASES}")
    print(f"campaign missing: {EXPECTED_CASES - len(complete)}")
    print("integrity: passed; partition resumable")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("prepare", "verify", "status"))
    parser.add_argument("campaign", type=Path)
    parser.add_argument("start", type=int)
    parser.add_argument("stop", type=int)
    parser.add_argument("label")
    parser.add_argument("tool_root", type=Path)
    args = parser.parse_args()
    if not 1 <= args.start <= args.stop <= EXPECTED_CASES:
        parser.error("ordinal bounds must satisfy 1 <= start <= stop <= 9024")
    return args


def main() -> int:
    args = parse_args()
    if args.command == "prepare":
        command_prepare(args)
    elif args.command == "verify":
        command_verify(args)
    else:
        command_status(args)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
