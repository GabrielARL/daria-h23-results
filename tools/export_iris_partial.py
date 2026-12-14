#!/usr/bin/env python3
"""Export a fixed, authenticated prefix of an IRIS-BP campaign."""
from __future__ import annotations

import argparse
import csv
import gzip
import hashlib
import io
import json
from pathlib import Path
import tarfile
import tomllib


ATTEMPT = "IRIS-BP-R12-N1024-20261213-001"
PAYLOAD_BITS = {"p025": 4834, "p05": 4574, "p15": 3554}
POPULATION = 9024


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def file_digest(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def json_bytes(value) -> bytes:
    return (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()


def canonical_population(hydrophone: int) -> list[str]:
    return [f"{pilot}-snr{snr:02d}-red{capture}-h{hydrophone}-f{frame:02d}"
            for pilot in PAYLOAD_BITS for capture in range(1, 5)
            for snr in range(0, 31, 2) for frame in range(1, 48)]


def write_archive(path: Path, members: dict[str, bytes]) -> None:
    with path.open("wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w") as archive:
                for name, data in sorted(members.items()):
                    info = tarfile.TarInfo(name)
                    info.size, info.mode, info.mtime = len(data), 0o644, 0
                    archive.addfile(info, io.BytesIO(data))


def safe_file(root: Path, relative: str) -> Path:
    path = (root / relative).resolve()
    require(path.is_relative_to(root.resolve()) and path.is_file(), f"Missing unsafe file: {relative}")
    return path


def export(root: Path, destination: Path, reference: Path) -> None:
    require(not destination.exists(), "Destination already exists; never overwrite snapshots")
    run_bytes = safe_file(root, "run.toml").read_bytes()
    run = tomllib.loads(run_bytes.decode())
    status_bytes = safe_file(root, "status.json").read_bytes()
    status = json.loads(status_bytes)
    progress_bytes = safe_file(root, "progress.toml").read_bytes()
    progress = tomllib.loads(progress_bytes.decode())
    failure_bytes = None
    failure = None
    if (root / "failure.toml").exists():
        failure_bytes = safe_file(root, "failure.toml").read_bytes()
        failure = tomllib.loads(failure_bytes.decode())
        require(failure.get("status") == "failed", "Malformed IRIS failure receipt")
    controller_failure_bytes = None
    if (root / "controller_failure.json").exists():
        controller_failure_bytes = safe_file(root, "controller_failure.json").read_bytes()
    plan_bytes = safe_file(root, "controller_plan.json").read_bytes()
    plan = json.loads(plan_bytes)
    require(run["attempt_id"] == ATTEMPT and run["hydrophone"] == 2 and run["rate"] == "1/2",
            "Unexpected IRIS run identity")
    require((run["case_start"], run["case_end"]) == (1, 8272), "Unexpected H2 interval")
    population = canonical_population(run["hydrophone"])
    selected = population[run["case_start"] - 1:run["case_end"]]
    require(run["case_ids"] == selected, "Run case order differs from canonical population")
    expected_identity = {"hydrophone": 2, "source_commit": run["source_commit"],
                         "case_start": 1, "case_end": 8272, "total_cases": 8272,
                         "population_total_cases": POPULATION, "scope": "case_range",
                         "population_complete": False, "rate": "1/2"}
    for document in (plan, status.get("progress") or {}, progress):
        for key, value in expected_identity.items():
            if key in document:
                require(document[key] == value, f"Foreign IRIS identity at {key}")
    paused = status["state"] == "paused" and progress["status"] == "paused"
    terminal_failure = failure is not None and status["state"] == "running" and progress["status"] == "running"
    complete = status["state"] == "complete" and progress["status"] == "complete"
    require(paused or terminal_failure or complete,
            "Pause the IRIS worker before exporting; live reads can race atomic progress replacement")
    status_count = status.get("completed_cases", (status.get("progress") or {}).get("completed_cases"))
    require(status_count is not None, "IRIS status has no completed-case count")
    count = min(int(status_count), int(progress["completed_cases"]))
    require(0 < count <= len(selected), "Expected a nonempty IRIS prefix")
    run_hash = digest(run_bytes)
    require(file_digest(reference) == run["reference_sha256"], "Reference export hash changed")

    rows, states, receipt_members, source_members = [], [], {}, {}
    state_bytes = 0
    for offset, identifier in enumerate(selected[:count]):
        receipt_name = f"cases/{identifier}.toml"
        marker_name = f"case_completion/{identifier}.toml"
        receipt_data = safe_file(root, receipt_name).read_bytes()
        marker_data = safe_file(root, marker_name).read_bytes()
        receipt = tomllib.loads(receipt_data.decode())
        marker = tomllib.loads(marker_data.decode())
        expected_index = run["case_start"] + offset
        require(receipt["case_id"] == marker["case_id"] == identifier and
                receipt["population_case_index"] == marker["population_case_index"] == expected_index,
                f"Canonical case index differs for {identifier}")
        require(receipt["status"] == "complete" and receipt["numerical_status"] == "passed" and
                receipt["attempt_id"] == ATTEMPT and receipt["source_commit"] == run["source_commit"] and
                receipt["run_sha256"] == marker["run_sha256"] == run_hash,
                f"Receipt binding differs for {identifier}")
        require(marker["receipt_sha256"] == digest(receipt_data) and
                marker["state_sha256"] == receipt["state_sha256"], f"Marker hash differs for {identifier}")
        state = safe_file(root, receipt["state_path"])
        require(file_digest(state) == receipt["state_sha256"] and
                state.stat().st_size == receipt["state_bytes"], f"State hash differs for {identifier}")
        state_bytes += state.stat().st_size
        pilot = identifier.split("-")[0]
        identity = receipt["input_identity"]
        require(identity["case_id"] == identifier and identity["hydrophone"] == 2 and
                identity["payload_bits"] == PAYLOAD_BITS[pilot] and
                identity["configuration"] == f"n1024-r05-{pilot}" and
                identity["reference_match"] is False and
                identity["reference_source"] == "rate12_deterministic_reconstruction",
                f"Input identity differs for {identifier}")
        require(0 <= receipt["payload_errors"] <= receipt["payload_bits"],
                f"Invalid score for {identifier}")
        rows.append({"case_id": identifier, "population_case_index": expected_index,
                     "pilot_id": pilot, "capture": int(identifier.split("-")[2][3:]),
                     "hydrophone": 2, "snr_db": int(identifier.split("-")[1][3:]),
                     "frame": int(identifier.split("-")[4][1:]),
                     **{key: receipt[key] for key in (
                         "payload_errors", "payload_bits", "strict_accepted", "false_accept",
                         "crc_valid", "syndrome", "known_bits_valid", "iterations_run",
                         "timing_eligible", "complete_decode_seconds", "complete_allocated_bytes",
                         "input_sha256", "word_sha256", "state_sha256")},
                     "receipt_sha256": digest(receipt_data)})
        states.append({"case_id": identifier, "state_path": receipt["state_path"],
                       "bytes": state.stat().st_size, "sha256": receipt["state_sha256"],
                       "receipt_sha256": digest(receipt_data),
                       "completion_marker_sha256": digest(marker_data)})
        receipt_members[receipt_name] = receipt_data
        receipt_members[marker_name] = marker_data

    for entry in run["sources"].values():
        snapshot = safe_file(root, entry["snapshot"])
        require(file_digest(snapshot) == entry["sha256"], f"Source snapshot changed: {entry['snapshot']}")
        source_members[entry["snapshot"]] = snapshot.read_bytes()

    totals = {"cases": len(rows), "payload_errors": sum(row["payload_errors"] for row in rows),
              "payload_bits": sum(row["payload_bits"] for row in rows),
              "exact_payloads": sum(row["payload_errors"] == 0 for row in rows),
              "strict_successes": sum(row["strict_accepted"] for row in rows),
              "false_accepts": sum(row["false_accept"] for row in rows)}
    summary = {"schema_version": 1, "status": "complete" if complete else "partial", "receiver": "IRIS-BP",
               "hydrophone": 2, "N": 1024, "rate": "1/2", "attempt_id": ATTEMPT,
               "source_commit": run["source_commit"], "run_sha256": run_hash,
               "reference_sha256": run["reference_sha256"], "completed_cases": count,
               "total_cases": len(selected), "case_start": 1, "case_end": 8272,
               "first_case": selected[0], "last_case": selected[count - 1], **totals,
               "state_files_verified": count, "state_bytes_verified": state_bytes,
               "source_files_verified": len(source_members),
               "metadata_boundary": "Complete registered H2 interval" if complete
               else "Fixed canonical prefix through paused status/progress count",
               "full_serialized_states_included": False,
               "production_status_at_export": progress["status"],
               "concurrent_read_only_export": progress["status"] == "running" and failure is None,
               "bounded_batch_reason": progress.get("reason", ""),
               **({"worker_failure": failure} if failure else {})}
    fields = list(rows[0])
    csv_buffer = io.StringIO(newline="")
    writer = csv.DictWriter(csv_buffer, fieldnames=fields)
    writer.writeheader(); writer.writerows(rows)
    readme = (f"# IRIS-BP H2 rate 1/2 {'complete interval' if complete else 'partial results'} — {count:,}/8,272\\n\\n"
              f"This snapshot contains a fixed, authenticated prefix through `{selected[count - 1]}`. "
              "Every included receipt, completion marker, serialized-state hash, source snapshot, "
              "configuration and input identity was verified without rerunning Julia.\\n\\n"
              f"- Source commit: `{run['source_commit']}`\\n"
              f"- Reference export: `{run['reference_sha256']}`\\n"
              f"- Payload errors: {totals['payload_errors']:,} / {totals['payload_bits']:,} bits\\n"
              "- Full serialized states remain on the local runner; `state-manifest.json` records their hashes.\\n"
              + ("- This is the complete registered H2 interval; cases 8,273–9,024 remain separately pending.\\n"
                 if complete else "- This is not a complete H2 curve.\\n")
              + ("- The worker terminated after this prefix; preserved failure receipts are included.\\n"
                 if failure else ""))
    payload = {
        "README.md": readme.encode(),
        "run.toml": run_bytes, "controller_plan.json": plan_bytes,
        "controller_launch.json": safe_file(root, "controller_launch.json").read_bytes(),
        "status.json": status_bytes, "progress.toml": progress_bytes,
        "worker.log": safe_file(root, "worker.log").read_bytes(),
        "reference.toml": reference.read_bytes(),
        "summary.json": json_bytes(summary), "state-manifest.json": json_bytes(states),
        "cases.csv": csv_buffer.getvalue().encode(),
        "receipts-and-markers.tar.gz": None, "source-snapshot.tar.gz": None,
    }
    for name in ("completion.toml", "summary.toml"):
        if (root / name).exists():
            payload[name] = safe_file(root, name).read_bytes()
    if failure_bytes is not None:
        payload["failure.toml"] = failure_bytes
    if controller_failure_bytes is not None:
        payload["controller_failure.json"] = controller_failure_bytes
    destination.mkdir(parents=True)
    write_archive(destination / "receipts-and-markers.tar.gz", receipt_members)
    write_archive(destination / "source-snapshot.tar.gz", source_members)
    payload["receipts-and-markers.tar.gz"] = (destination / "receipts-and-markers.tar.gz").read_bytes()
    payload["source-snapshot.tar.gz"] = (destination / "source-snapshot.tar.gz").read_bytes()
    for name, data in payload.items():
        if data is not None:
            (destination / name).write_bytes(data)
    validation = {"status": "passed", "completed_receipt_marker_pairs": count,
                  "state_files_sha256_verified": count, "state_bytes_verified": state_bytes,
                  "source_files_sha256_verified": len(source_members),
                  "reference_sha256_verified": True, "no_deserialization_or_rescoring": True}
    (destination / "validation.json").write_bytes(json_bytes(validation))
    manifest = {"schema_version": 1, "completed_cases": count, "total_cases": len(selected),
                "files": {path.name: {"bytes": path.stat().st_size, "sha256": file_digest(path)}
                          for path in sorted(destination.iterdir())}}
    (destination / "SHA256.json").write_bytes(json_bytes(manifest))
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    args = parser.parse_args()
    export(args.root.resolve(strict=True), args.destination.absolute(), args.reference.resolve(strict=True))
