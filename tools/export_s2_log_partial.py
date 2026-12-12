#!/usr/bin/env python3
"""Export a fixed authenticated prefix of a running s2-log campaign (Python 3.11)."""
from __future__ import annotations

import argparse
import csv
from collections import Counter
from datetime import datetime, timezone
import gzip
import hashlib
import io
import json
import math
from pathlib import Path
import subprocess
import tarfile
import tomllib


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def now():
    return datetime.now(timezone.utc).isoformat()


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()


def safe_file(root, relative):
    path = (root / relative).resolve(strict=True)
    require(path.is_relative_to(root.resolve()) and path.is_file(), "Unsafe artifact path")
    return path


def verify_complete_metadata(files, run, status, progress):
    """Authenticate terminal metadata before reading the full registered population."""
    completion = tomllib.loads(files["completion.toml"].decode())
    summary = tomllib.loads(files["summary.toml"].decode())
    require(status["status"] == progress["status"] == "complete"
            and type(status.get("worker_exit_code")) is int
            and status["worker_exit_code"] == 0, "Worker is not successfully terminal")
    require(status.get("completion_sha256") == digest(files["completion.toml"]),
            "Terminal completion hash mismatch")
    require(completion.get("summary_sha256") == digest(files["summary.toml"]),
            "Terminal summary hash mismatch")
    expected = {"status": "complete", "completed_cases": 9024, "total_cases": 9024,
                "source_commit": run["source_commit"], "hydrophone": run["hydrophone"],
                "run_sha256": digest(files["run.toml"])}
    for name, document in (("completion", completion), ("summary", summary)):
        require(all(document.get(key) == value for key, value in expected.items()),
                f"Foreign or incomplete terminal {name}")
    for document in (status, progress):
        require(type(document["completed_cases"]) is int and document["completed_cases"] == 9024,
                "Terminal population is incomplete")
    if "worker_completion" in status:
        require(status["worker_completion"] == completion, "Recorded worker completion differs")
    require(isinstance(completion.get("completed_utc"), str) and completion["completed_utc"],
            "Missing completed timestamp")
    return completion, summary


def verify_full_receipt_totals(rows, summary, population):
    """Recompute full coverage, totals, origins and receipt bindings independently."""
    require(len(rows) == 9024 and [row["case_id"] for row in rows] == population,
            "Full receipt population differs")
    cells = Counter((row["pilot_id"], row["capture"], row["snr_db"]) for row in rows)
    require(len(cells) == 192 and set(cells.values()) == {47}, "Full cell coverage differs")
    totals = {"cases": len(rows),
              "payload_errors": sum(row["payload_errors"] for row in rows),
              "payload_bits": sum(row["payload_bits"] for row in rows),
              "exact_payloads": sum(row["payload_errors"] == 0 for row in rows),
              "strict_successes": sum(row["strict_accepted"] for row in rows),
              "false_accepts": sum(row["false_accept"] for row in rows)}
    require(summary.get("totals") == totals, "Summary totals differ from authenticated receipts")
    imported = sum(row["origin"] == "authenticated_original_log_import" for row in rows)
    require(summary.get("imported_cases") == imported, "Summary imported count differs")
    require(summary.get("case_receipt_sha256") == {
        row["case_id"]: row["receipt_sha256"] for row in rows}, "Summary receipt hash map differs")


def write_full_ber(destination, rows, hydrophone):
    with (destination / "ber_vs_snr.csv").open("w", newline="") as stream:
        fields = ("pilot_id", "hydrophone", "snr_db", "captures", "frames_per_capture",
                  "completed_frames", "payload_errors", "payload_bits", "ber_observed",
                  "strict_successes", "false_accepts")
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for p in ("p025", "p05", "p15"):
            for s in range(0, 31, 2):
                group = [r for r in rows if (r["pilot_id"], r["snr_db"]) == (p, s)]
                errors, bits = (sum(r[key] for r in group) for key in ("payload_errors", "payload_bits"))
                writer.writerow(dict(zip(fields, (p, hydrophone, s, 4, 47, len(group), errors, bits,
                    errors / bits, sum(r["strict_accepted"] for r in group),
                    sum(r["false_accept"] for r in group)))))


def export(root, destination, complete=False):
    started = now()
    require(not destination.exists(), "Destination already exists; never overwrite snapshots")
    failure_path = root / "failure.toml"
    failure_present = failure_path.is_file()
    require(not failure_present or not complete,
            "A failed execution cannot be published as complete")
    required_metadata_names = ("run.toml", "controller_plan.json", "controller_launch.json",
                               "status.json", "progress.toml")
    optional_metadata_names = ("anchor.toml", "first_case_independent_audit.toml")
    metadata_names = list(required_metadata_names)
    metadata_names += [name for name in optional_metadata_names if (root / name).is_file()]
    if failure_present:
        metadata_names.append("failure.toml")
    if complete:
        metadata_names += ["completion.toml", "summary.toml"]
    files = {name: (root / name).read_bytes() for name in metadata_names}
    files["worker.log"] = (root / "worker.log").read_bytes()
    run = tomllib.loads(files["run.toml"].decode())
    failure = (tomllib.loads(files["failure.toml"].decode())
               if failure_present else None)
    plan = json.loads(files["controller_plan.json"])
    status = json.loads(files["status.json"])
    progress = tomllib.loads(files["progress.toml"].decode())
    run_hash = digest(files["run.toml"])
    h, commit = run["hydrophone"], run["source_commit"]
    rate = run.get("rate", "1/4")
    require(rate in ("1/4", "1/2"), "Unsupported code rate")
    expected_attempt = ("DARIA-S2LOG-R12-FULLCURVES-20261212-001"
                        if rate == "1/2" else
                        "DARIA-S2LOG-FULLCURVES-20261211-001")
    payload_bits_by_rate = ({"p025": 4834, "p05": 4574, "p15": 3554}
                            if rate == "1/2" else
                            {"p025": 2284, "p05": 2024, "p15": 1004})
    if failure is not None:
        require(failure.get("status") == "failed"
                and failure.get("source_commit") == commit
                and failure.get("hydrophone") == h,
                "Foreign failure receipt")
    population = [f"{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}"
                  for p in ("p025", "p05", "p15") for c in range(1, 5)
                  for s in range(0, 31, 2) for f in range(1, 48)]
    require(run["case_ids"] == population and run["total_cases"] == 9024,
            "Registered population differs")
    require(run["attempt_id"] == expected_attempt and run.get("rate", "1/4") == rate,
            "Wrong attempt or code rate")
    require(run["iterations"] == 50 and run["early_stop_on_accepted"] is False,
            "Registered schedule differs")
    for document in (plan, status, progress):
        require(document["source_commit"] == commit and document["hydrophone"] == h
                and document["total_cases"] == 9024, "Foreign controller/progress identity")
    count = min(status["completed_cases"], progress["completed_cases"])
    completion, summary = (verify_complete_metadata(files, run, status, progress)
                           if complete else (None, None))
    require(type(count) is int and (count == 9024 if complete else 0 < count < 9024),
            "Expected the complete population" if complete else "Expected a nonempty partial prefix")
    source_root = Path(plan["runner_dir"]).parents[1]
    head = subprocess.check_output(["git", "-C", str(source_root), "rev-parse", "HEAD"], text=True).strip()
    if head == commit:
        subprocess.run(["git", "-C", str(source_root), "diff", "--exit-code", "--quiet", "HEAD", "--"], check=True)
    for label, entry in run["sources"].items():
        require(file_digest(Path(entry["path"])) == entry["sha256"], f"Live source changed: {label}")
        require(file_digest(safe_file(root, entry["snapshot"])) == entry["sha256"],
                f"Frozen source changed: {label}")
    for name, sha in plan["source_sha256"].items():
        # The Julia runner sources live in plan["runner_dir"].  The
        # controller is intentionally launched from the publishing checkout,
        # so its hash must be checked there rather than in the frozen runner
        # worktree (which remains pinned to the worker source commit).
        source_path = (Path(__file__).parents[1]
                       / "experiments/receiver-compatibility-n1024/s2_log_controller.py"
                       if name == "s2_log_controller.py" else Path(plan["runner_dir"]) / name)
        require(file_digest(source_path) == sha, "Controller source changed")

    archive = {}
    rows = []
    state_bytes = 0
    imported = 0
    coordinate = {"beta": 0.8, "rho": 3.0, "channel_anchor_weight": 4.0,
                  "channel_smoothness_weight": 0.2, "expected_variance_weight": 1.0}
    for index, identifier in enumerate(population[:count], 1):
        receipt_name, marker_name = f"cases/{identifier}.toml", f"case_completion/{identifier}.toml"
        receipt_bytes = safe_file(root, receipt_name).read_bytes()
        marker_bytes = safe_file(root, marker_name).read_bytes()
        r, marker = (tomllib.loads(data.decode()) for data in (receipt_bytes, marker_bytes))
        require(r["case_id"] == marker["case_id"] == identifier, "Case ID mismatch")
        require(r["source_commit"] == commit and r["run_sha256"] == marker["run_sha256"] == run_hash
                and r["attempt_id"] == run["attempt_id"], "Case registration mismatch")
        require(marker["receipt_sha256"] == digest(receipt_bytes)
                and marker["state_sha256"] == r["state_sha256"], "Completion hash mismatch")
        require(r["status"] == "complete" and r["numerical_status"] == "passed"
                and r["iterations_run"] == 50 and r["state_persisted_before_payload_scoring"] is True,
                "Incomplete/failed case")
        config = r["configuration"]
        require(config["formula"] == "2log1p(E/2)" and config["weight_formula"] == "2/(2+E)"
                and config["iterations"] == 50 and config["early_stop_on_accepted"] is False
                and config["coordinate"] == coordinate
                and config["channel_kkt_tolerance"] == config["nonincrease_tolerance"] == 1e-10,
                "Frozen configuration differs")
        require(r["state_path"] == f"states/{identifier}.jls", "Unexpected state path")
        state = safe_file(root, r["state_path"])
        require(file_digest(state) == r["state_sha256"], "Saved state hash mismatch")
        state_bytes += state.stat().st_size
        identity = r["input_identity"]
        p, snr, capture, hydrophone, frame = identifier.split("-")
        expected_configuration = f"n1024-{p}" if rate == "1/4" else f"n1024-r05-{p}"
        require(identity["case_id"] == identifier and identity["pilot_id"] == p
                and identity["snr_db"] == int(snr[3:]) and identity["capture"] == int(capture[3:])
                and identity["hydrophone"] == h and identity["frame"] == int(frame[1:])
                and identity["configuration"] == expected_configuration
                and identity["reference_match"] is (rate == "1/4"),
                "Input axes mismatch")
        require(0 <= r["payload_errors"] <= r["payload_bits"] == identity["payload_bits"]
                == payload_bits_by_rate[p],
                "Invalid error/bit counts")
        strict = r["crc_valid"] and r["syndrome"] == 0 and r["known_bits_valid"]
        require(r["known_bits_valid"] is True and r["strict_accepted"] == strict
                and r["false_accept"] == (strict and r["payload_errors"] > 0), "Acceptance mismatch")
        is_import = r["origin"] == "authenticated_original_log_import"
        require(is_import or r["origin"] == "new_frozen_s2log_solve", "Unexpected case origin")
        require(r["timing_eligible"] == (not is_import), "Timing eligibility mismatch")
        if is_import:
            ref = run["reference"]["cases"][identifier]
            require(r["original_receipt_sha256"] == ref["receipt_sha256"]
                    and r["original_state_sha256"] == ref["state_sha256"], "Import lineage mismatch")
            imported += 1
        for key in ("complete_decode_seconds", "complete_allocated_bytes"):
            require(math.isfinite(r[key]) and r[key] >= 0, "Invalid timing/allocation")
        archive[receipt_name], archive[marker_name] = receipt_bytes, marker_bytes
        rows.append({"case_id": identifier, "pilot_id": p, "capture": int(capture[3:]),
                     "hydrophone": h, "snr_db": int(snr[3:]), "frame": int(frame[1:]),
                     **{key: r[key] for key in ("origin", "payload_errors", "payload_bits",
                         "strict_accepted", "false_accept", "crc_valid", "syndrome",
                         "known_bits_valid", "numerical_status", "iterations_run", "timing_eligible",
                         "complete_decode_seconds", "complete_allocated_bytes", "input_sha256",
                         "word_sha256", "state_sha256")}, "receipt_sha256": digest(receipt_bytes)})
        if index % 250 == 0:
            print(f"Authenticated {index}/{count} case receipts, markers and state hashes", flush=True)

    if complete:
        verify_full_receipt_totals(rows, summary, population)
    failure_appeared = failure_path.is_file()
    require(not complete or not failure_appeared, "Failure appeared during export")
    if failure_appeared and not failure_present:
        files["failure.toml"] = failure_path.read_bytes()
        failure = tomllib.loads(files["failure.toml"].decode())
        require(failure.get("status") == "failed"
                and failure.get("source_commit") == commit
                and failure.get("hydrophone") == h,
                "Foreign failure receipt")
    failure_present = failure_appeared
    # Dynamic files are preserved exactly as read; the fixed prefix above is authoritative.
    log_path = root / "worker.log"
    with log_path.open("rb") as stream:
        files["worker.log"] = stream.read(log_path.stat().st_size)
    snapshot = {"schema_version": 1, "status": "complete" if complete else "partial", "receiver": "s2-log", "hydrophone": h,
                "attempt_id": run["attempt_id"], "source_commit": commit, "run_sha256": run_hash,
                "local_execution_root": str(root), "export_started_utc": started,
                "export_verified_utc": now(), "completed_cases": count, "total_cases": 9024,
                "new_solve_cases": count - imported, "imported_cases": imported,
                "first_case": population[0], "last_case": population[count - 1],
                "selection": "Registered case_ids prefix through min(captured status/progress completed counts)",
                "payload_errors": sum(r["payload_errors"] for r in rows),
                "payload_bits": sum(r["payload_bits"] for r in rows),
                "exact_payloads": sum(r["payload_errors"] == 0 for r in rows),
                "strict_successes": sum(r["strict_accepted"] for r in rows),
                "false_accepts": sum(r["false_accept"] for r in rows),
                "case_state_hashes_verified": count, "case_state_bytes_hashed": state_bytes,
                "source_logical_entries_verified": len(run["sources"]),
                "state_deserialization_or_rescoring_in_export": False,
                "large_states_included": False, "failure_receipt_present_at_export": failure_present,
                "metadata_boundary": "Raw live metadata may have different timestamps/counts; this fixed prefix is authoritative",
                "timing_scope": run["timing_boundary"],
                "concurrent_io": ("Read-only export hashes the preserved prefix after worker failure; no speed ranking"
                                   if failure_present else
                                   "Read-only export hashes existing states while worker continues; no speed ranking")}
    if complete:
        snapshot.update(completed_utc=completion["completed_utc"],
                        completion_sha256=digest(files["completion.toml"]),
                        summary_sha256=digest(files["summary.toml"]),
                        selection="All registered case_ids after authenticated terminal completion",
                        metadata_boundary="Terminal completion and summary bound to the controller status and archived run",
                        concurrent_io="Read-only export after terminal completion; no speed ranking")
    destination.mkdir(parents=True)
    for name, data in files.items():
        (destination / name).write_bytes(data)
    with (destination / "receipts.tar.gz").open("wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w") as tar:
                for name, data in sorted(archive.items()):
                    info = tarfile.TarInfo(name)
                    info.size, info.mode, info.mtime = len(data), 0o644, 0
                    tar.addfile(info, io.BytesIO(data))
    with (destination / "frames.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    fields = ("pilot_id", "capture", "hydrophone", "snr_db", "completed_frames", "total_frames",
              "status", "payload_errors", "payload_bits", "ber_observed", "strict_successes", "false_accepts")
    with (destination / "cells.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for p in ("p025", "p05", "p15"):
            for c in range(1, 5):
                for s in range(0, 31, 2):
                    cell = [r for r in rows if (r["pilot_id"], r["capture"], r["snr_db"]) == (p, c, s)]
                    errors, bits = (sum(r[key] for r in cell) for key in ("payload_errors", "payload_bits"))
                    writer.writerow(dict(zip(fields, (p, c, h, s, len(cell), 47,
                        "complete" if len(cell) == 47 else "partial" if cell else "not_run",
                        errors, bits, errors / bits if bits else "",
                        sum(r["strict_accepted"] for r in cell), sum(r["false_accept"] for r in cell)))))
    if complete:
        write_full_ber(destination, rows, h)
    (destination / "snapshot.json").write_bytes(json_bytes(snapshot))
    worker_note = ("The execution stopped before completion; `failure.toml` is included below."
                   if failure_present else
                   "The worker continues independently of this publication.")
    failure_note = (f"The preserved failure receipt records: `{failure.get('error', 'unspecified')}`."
                    if failure_present else
                    "No failure receipt was present at export. Any earlier failed execution roots remain preserved locally.")
    readme = f"""# s2-log H{h} code-rate {rate} partial result snapshot

This snapshot publishes **{count:,} of 9,024 cases** from the running H{h}
campaign. It is a fixed prefix of the registered case list, not a finished
BER curve. {worker_note}

- Scope: N=1024, code rate {rate}; p025/p05/p15; Red captures 1--4;
  SNR 0:2:30 dB; frames 1--47. There are 192 cells, with 47 frames per cell.
- Source commit: `{commit}`.
- Attempt: `{run['attempt_id']}`; host: `{run['hostname']}`.
- Export started: `{started}`.
- Last included case: `{population[count - 1]}`.
- Origins: {count - imported:,} new solves and {imported} authenticated imports.
- Included outcomes: {snapshot['payload_errors']:,} errors in {snapshot['payload_bits']:,}
  payload bits, {snapshot['strict_successes']} strict successes,
  {snapshot['false_accepts']} false accepts. Every included case is scored,
  including wrong and rejected words. The totals describe only this prefix.

`frames.csv` records each included case and its identities. `cells.csv` lists
all 192 cells, including missing cells; `ber_observed` is errors/bits for the
available frames only. Incomplete cells must not be presented as finished
curves or pooled with missing captures to claim receiver performance.

`receipts.tar.gz` contains exactly {count:,} case receipts and {count:,}
completion markers. The exporter checked every receipt/marker/run binding,
every included saved-state SHA-256, source hashes, configuration, input axes,
import lineage, error counts and acceptance flags. It did not deserialize
states or repeat scoring. The worker's existing validation and any included
independent audit have their own, narrower recorded scopes.

Full `.jls` solver states remain in the local execution root in `snapshot.json`;
they are not included in Git. `run.toml` records their source closure, and the
receipts record their hashes. Raw status/progress/launch/log files retain their
individual read boundaries; `snapshot.json` defines the authoritative fixed
population for this export. {failure_note}

Imported cases are excluded from new timing measurements. This read-only
export performs concurrent disk I/O; no speed comparison is claimed.
`SHA256.json` authenticates all files in this snapshot except itself.
"""
    if complete:
        readme = f"""# s2-log H{h} complete results

This snapshot publishes **all 9,024 registered H{h} cases**. The worker completed
at `{completion['completed_utc']}` UTC and exited successfully.

- Scope: N=1024, code rate 1/4; p025/p05/p15; Red captures 1--4;
  SNR 0:2:30 dB; frames 1--47. All 192 cells contain exactly 47 frames.
- Source commit: `{commit}`.
- Attempt: `{run['attempt_id']}`; host: `{run['hostname']}`.
- Origins: {count - imported:,} new solves and {imported} authenticated imports.
- Outcomes: {snapshot['payload_errors']:,} errors in {snapshot['payload_bits']:,}
  payload bits, {snapshot['strict_successes']} strict successes, and
  {snapshot['false_accepts']} false accepts. Every registered case contributes,
  including wrong and rejected words.

`frames.csv` records all cases and their identities. `cells.csv` records the
192 complete pilot/capture/SNR cells. `ber_vs_snr.csv` contains 48 rows: for each
pilot ratio and SNR, it sums errors and payload bits across all four captures
and 47 frames per capture, then computes BER as total errors / total bits.
These are H{h} results only; no speed comparison is claimed.

`completion.toml` and `summary.toml` retain the worker's terminal receipts.
The exporter checked their run/source identity and hash bindings, independently
recomputed all summary totals and imported-case counts from the 9,024 receipts,
and checked the summary's complete case-receipt hash map. It also checked every
receipt/marker/run binding, saved-state SHA-256, source hash, frozen configuration,
input axis, import lineage, error count and acceptance flag. `receipts.tar.gz`
contains all 9,024 receipts and 9,024 completion markers. The exporter did not
deserialize states or repeat scoring; the historical first-case audit retains
its own narrower scope.

Full `.jls` solver states remain in the local execution root named in
`snapshot.json`; they are not included in Git. Their hashes are retained in the
case receipts. Imported cases are excluded from new timing measurements.
No failure receipt was present in this execution at export; the earlier setup
failure remains preserved locally. `SHA256.json` authenticates every published
snapshot file except itself.
"""
    (destination / "README.md").write_text(readme)
    manifest = {"schema_version": 1, "completed_cases": count, "total_cases": 9024,
                "archive_members": len(archive),
                "files": {p.name: file_digest(p) for p in sorted(destination.iterdir())}}
    (destination / "SHA256.json").write_bytes(json_bytes(manifest))
    print(json.dumps(snapshot, indent=2), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--complete", action="store_true", help="require and publish the entire authenticated terminal population")
    args = parser.parse_args()
    export(args.root.resolve(strict=True), args.destination.absolute(), complete=args.complete)
