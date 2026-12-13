#!/usr/bin/env python3
"""Export a fixed prefix of the offline H2 rate-1/2 tail execution."""
from __future__ import annotations

import argparse
import csv
import gzip
import io
import json
import math
from pathlib import Path
import tarfile
import tomllib

from export_s2_log_partial import digest, file_digest, json_bytes, now, require, safe_file

ATTEMPT = "DARIA-S2LOG-R12-FULLCURVES-20261212-001"
PAYLOAD_BITS = {"p025": 4834, "p05": 4574, "p15": 3554}
POPULATION = 9024


def canonical_population(h):
    return [f"{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}"
            for p in PAYLOAD_BITS for c in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


def write_archive(path, members):
    with path.open("wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w") as archive:
                for name, data in sorted(members.items()):
                    info = tarfile.TarInfo(name)
                    info.size, info.mode, info.mtime = len(data), 0o644, 0
                    archive.addfile(info, io.BytesIO(data))


def export(root, destination):
    require(not destination.exists(), "Destination already exists; never overwrite snapshots")
    names = ("run.toml", "controller_plan.json", "controller_launch.json",
             "status.json", "progress.toml", "worker.log")
    failure_path = root / "failure.toml"
    failure = None
    if failure_path.exists():
        failure = tomllib.loads(safe_file(root, "failure.toml").read_text())
        require(failure.get("error") == "Less than10GiB disk safety reserve",
                "Execution has a non-exportable failure receipt")
        names += ("failure.toml",)
    files = {name: safe_file(root, name).read_bytes() for name in names}
    run = tomllib.loads(files["run.toml"].decode())
    plan = json.loads(files["controller_plan.json"])
    status = json.loads(files["status.json"])
    progress = tomllib.loads(files["progress.toml"].decode())
    h, start, end = (run[k] for k in ("hydrophone", "case_start", "case_end"))
    require(run.get("rate") == "1/2" and run["attempt_id"] == ATTEMPT,
            "Wrong rate-1/2 tail attempt")
    population = canonical_population(h)
    selected = population[start - 1:end]
    require((start, end) == (6001, 9024) and run["case_ids"] == selected,
            "Unexpected tail range")
    expected_identity = {"hydrophone": h, "source_commit": run["source_commit"],
                         "total_cases": len(selected), "case_start": start,
                         "case_end": end, "population_total_cases": POPULATION,
                         "canonical_population_sha256": digest(("\n".join(population) + "\n").encode()),
                         "scope": "case_range", "population_complete": False,
                         "rate": "1/2"}
    for doc in (plan, status, progress):
        require(all(doc.get(k) == v for k, v in expected_identity.items()),
                "Foreign tail identity")
    if failure is None:
        require(status["status"] in ("running", "paused") and progress["status"] in ("running", "paused"),
                "Tail is not a live/paused partial run")
    else:
        require(status["status"] == "failed" and progress["status"] == "running",
                "Disk-reserve failure metadata is inconsistent")
    count = min(status["completed_cases"], progress["completed_cases"])
    require(type(count) is int and 0 < count < len(selected), "Expected a nonempty incomplete tail prefix")
    run_hash = digest(files["run.toml"])

    runner = Path(plan["runner_dir"])
    source_archive = {}
    for label, entry in run["sources"].items():
        live = Path(entry["path"])
        frozen = safe_file(root, entry["snapshot"])
        require(file_digest(live) == file_digest(frozen) == entry["sha256"],
                f"Live/frozen source changed: {label}")
        source_archive[entry["snapshot"]] = frozen.read_bytes()
    for name, expected in plan["source_sha256"].items():
        path = runner / name
        require(file_digest(path) == expected, f"Runner source changed: {name}")

    archive, rows = {}, []
    state_bytes = 0
    for offset, identifier in enumerate(selected[:count]):
        receipt_name = f"cases/{identifier}.toml"
        marker_name = f"case_completion/{identifier}.toml"
        receipt_bytes = safe_file(root, receipt_name).read_bytes()
        marker_bytes = safe_file(root, marker_name).read_bytes()
        receipt, marker = (tomllib.loads(data.decode()) for data in (receipt_bytes, marker_bytes))
        expected_index = start + offset
        require(receipt["case_id"] == marker["case_id"] == identifier
                and receipt["population_case_index"] == marker["population_case_index"] == expected_index,
                "Canonical case index differs")
        require(receipt["source_commit"] == run["source_commit"]
                and receipt["attempt_id"] == ATTEMPT
                and receipt["rate"] == "1/2"
                and receipt["run_sha256"] == marker["run_sha256"] == run_hash,
                "Case registration differs")
        require(marker["receipt_sha256"] == digest(receipt_bytes)
                and marker["state_sha256"] == receipt["state_sha256"], "Receipt/marker hash differs")
        require(receipt["status"] == "complete" and receipt["numerical_status"] == "passed"
                and receipt["iterations_run"] == 50 and receipt["state_persisted_before_payload_scoring"] is True,
                "Incomplete case")
        config = receipt["configuration"]
        require(config["formula"] == "2log1p(E/2)" and config["weight_formula"] == "2/(2+E)"
                and config["iterations"] == 50 and config["early_stop_on_accepted"] is False
                and config["coordinate"] == {"beta": .8, "rho": 3., "channel_anchor_weight": 4.,
                                               "channel_smoothness_weight": .2, "expected_variance_weight": 1.},
                "Frozen S2 configuration differs")
        identity = receipt["input_identity"]
        pilot = identifier.split("-")[0]
        require(identity["case_id"] == identifier and identity["pilot_id"] == pilot
                and identity["configuration"] == f"n1024-r05-{pilot}"
                and identity["reference_match"] is False
                and identity["reference_source"] == "rate12_deterministic_reconstruction"
                and identity["payload_bits"] == PAYLOAD_BITS[pilot], "Input axes differ")
        require(0 <= receipt["payload_errors"] <= receipt["payload_bits"] == identity["payload_bits"],
                "Invalid payload score")
        state = safe_file(root, receipt["state_path"])
        require(file_digest(state) == receipt["state_sha256"], "Saved state hash differs")
        state_bytes += state.stat().st_size
        archive[receipt_name] = receipt_bytes
        archive[marker_name] = marker_bytes
        rows.append({"case_id": identifier, "population_case_index": expected_index,
                     "pilot_id": pilot, "capture": int(identifier.split("-")[2][3:]),
                     "hydrophone": h, "snr_db": int(identifier.split("-")[1][3:]),
                     "frame": int(identifier.split("-")[4][1:]),
                     **{key: receipt[key] for key in ("origin", "payload_errors", "payload_bits",
                         "strict_accepted", "false_accept", "crc_valid", "syndrome",
                         "known_bits_valid", "numerical_status", "iterations_run",
                         "timing_eligible", "complete_decode_seconds", "complete_allocated_bytes",
                         "input_sha256", "word_sha256", "state_sha256")},
                     "receipt_sha256": digest(receipt_bytes)})
        if len(rows) % 250 == 0:
            print(f"Authenticated {len(rows)}/{count} tail receipts, markers and states", flush=True)

    totals = {"cases": len(rows), "payload_errors": sum(r["payload_errors"] for r in rows),
              "payload_bits": sum(r["payload_bits"] for r in rows),
              "exact_payloads": sum(r["payload_errors"] == 0 for r in rows),
              "strict_successes": sum(r["strict_accepted"] for r in rows),
              "false_accepts": sum(r["false_accept"] for r in rows)}
    snapshot = {"schema_version": 1, "status": "partial", "receiver": "s2-log",
                "hydrophone": h, "rate": "1/2", "attempt_id": ATTEMPT,
                "source_commit": run["source_commit"], "run_sha256": run_hash,
                "local_execution_root": str(root), "export_started_utc": now(),
                "completed_cases": count, "total_cases": len(selected),
                "case_start": start, "case_end": end, "first_case": selected[0],
                "last_case": selected[count - 1], "payload_errors": totals["payload_errors"],
                "payload_bits": totals["payload_bits"], "exact_payloads": totals["exact_payloads"],
                "strict_successes": totals["strict_successes"], "false_accepts": totals["false_accepts"],
                "case_state_hashes_verified": count, "case_state_bytes_hashed": state_bytes,
                "source_logical_entries_verified": len(run["sources"]),
                "large_states_included": False,
                "metadata_boundary": "Fixed canonical tail prefix through the minimum captured status/progress count",
                "state_deserialization_or_rescoring_in_export": False,
                "concurrent_io": "Read-only export of durable prefix after disk-reserve stop; no speed ranking" if failure
                else "Read-only export while tail worker continues; no speed ranking",
                **({"stop_reason": failure["error"]} if failure else {})}
    destination.mkdir(parents=True)
    for name, data in files.items():
        (destination / name).write_bytes(data)
    (destination / "snapshot.json").write_bytes(json_bytes(snapshot))
    write_archive(destination / "receipts.tar.gz", archive)
    write_archive(destination / "source_snapshot.tar.gz", source_archive)
    with (destination / "frames.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0])); writer.writeheader(); writer.writerows(rows)
    fields = ("pilot_id", "capture", "hydrophone", "snr_db", "completed_frames", "total_frames",
              "status", "payload_errors", "payload_bits", "ber_observed", "strict_successes", "false_accepts")
    with (destination / "cells.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields); writer.writeheader()
        for pilot in PAYLOAD_BITS:
            for capture in range(1, 5):
                for snr in range(0, 31, 2):
                    cell = [r for r in rows if (r["pilot_id"], r["capture"], r["snr_db"]) == (pilot, capture, snr)]
                    errors = sum(r["payload_errors"] for r in cell); bits = sum(r["payload_bits"] for r in cell)
                    writer.writerow(dict(zip(fields, (pilot, capture, h, snr, len(cell), 47,
                        "complete" if len(cell) == 47 else "partial" if cell else "not_run",
                        errors, bits, errors / bits if bits else "",
                        sum(r["strict_accepted"] for r in cell), sum(r["false_accept"] for r in cell)))))
    readme = f"""# s2-log H{h} code-rate 1/2 tail partial results

This snapshot publishes **{count:,} of the 3,024 cases in canonical range
6,001–9,024**. It is a fixed tail prefix, not a finished BER curve.

- Scope: N=1024, code rate 1/2; p025/p05/p15; Red captures 1–4; SNR 0:2:30 dB; frames 1–47.
- Source commit: `{run['source_commit']}`; attempt: `{ATTEMPT}`.
- Last included case: `{selected[count - 1]}`.
- Outcomes: {totals['payload_errors']:,} errors in {totals['payload_bits']:,} payload bits.
- The exporter verified every included receipt, marker, saved-state SHA-256, source hash, configuration, input identity, and score binding.

`cells.csv` reports available frames per cell; incomplete cells must not be presented as finished curves.
Full solver states remain in the local execution root named in `snapshot.json`.
`SHA256.json` authenticates all snapshot files except itself.
{"The controller stopped after reaching its 10 GiB disk-safety reserve; the exported prefix remains case-authenticated." if failure else "The worker was still live when this snapshot was exported."}
"""
    (destination / "README.md").write_text(readme)
    manifest = {"schema_version": 1, "completed_cases": count, "total_cases": len(selected),
                "files": {p.name: file_digest(p) for p in sorted(destination.iterdir())}}
    (destination / "SHA256.json").write_bytes(json_bytes(manifest))
    print(json.dumps(snapshot, indent=2), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    args = parser.parse_args()
    export(args.root.resolve(strict=True), args.destination.absolute())
