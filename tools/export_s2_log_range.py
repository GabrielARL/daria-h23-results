#!/usr/bin/env python3
"""Publish an authenticated terminal s2-log subrange, never a whole-H BER curve."""
from __future__ import annotations

import argparse
import csv
import gzip
import io
import json
import math
from pathlib import Path
import re
import struct
import subprocess
import tarfile
import tomllib

from export_s2_log_partial import digest, file_digest, json_bytes, now, require, safe_file

ATTEMPT = "DARIA-S2LOG-FULLCURVES-20261211-001"
POPULATION = 9024
PAYLOAD_BITS = {"p025": 2284, "p05": 2024, "p15": 1004}


def canonical_population(h):
    return [f"{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}"
            for p in PAYLOAD_BITS for c in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


def sha(value):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value) is not None


def prior_digest(real, imag, precision):
    """Reproduce the frozen Julia ComplexF64/Float64 one-dimensional array hash."""
    data = f"ComplexF64:({len(real)},)\n".encode()
    data += b"".join(struct.pack("<dd", r, i) for r, i in zip(real, imag))
    data += f"Float64:({len(precision)},)\n".encode()
    data += b"".join(struct.pack("<d", v) for v in precision)
    return digest(data)


def verify_configuration(config):
    expected = dict(formula="2log1p(E/2)", weight_formula="2/(2+E)", iterations=50,
                    early_stop_on_accepted=False, fit_scale=1.0,
                    fixed_derivative_matching_constant=2.0,
                    loss_identity="log_expected_residual_energy_derivative_matched",
                    pseudo_huber_delta="not present or used; explicit fixed logarithmic loss configuration",
                    channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10,
                    coordinate=dict(beta=.8, rho=3., channel_anchor_weight=4.,
                                    channel_smoothness_weight=.2, expected_variance_weight=1.))
    require(all(config.get(k) == v for k, v in expected.items())
            and config["early_stop_on_accepted"] is False, "Frozen configuration differs")
    real, imag, precision = (config[k] for k in
                             ("prior_gain_real", "prior_gain_imag", "prior_precision"))
    require(len(real) == len(imag) == len(precision) == 4
            and all(type(v) in (int, float) and math.isfinite(v) for a in (real, imag, precision) for v in a)
            and all(v > 0 for v in precision), "Invalid prior arrays")
    require(config["prior_sha256"] == prior_digest(real, imag, precision), "Prior hash mismatch")


def verify_range_metadata(files, root):
    run, progress, summary, completion = (tomllib.loads(files[name].decode()) for name in
                                         ("run.toml", "progress.toml", "summary.toml", "completion.toml"))
    plan, status, launch = (json.loads(files[name]) for name in
                            ("controller_plan.json", "status.json", "controller_launch.json"))
    h, start, end = (run[k] for k in ("hydrophone", "case_start", "case_end"))
    require(type(h) is int and h in (1, 2, 3) and type(start) is type(end) is int
            and 1 <= start <= end <= POPULATION and (start, end) != (1, POPULATION),
            "Expected a proper canonical subrange")
    population = canonical_population(h)
    selected = population[start - 1:end]
    identity = dict(hydrophone=h, source_commit=run["source_commit"], total_cases=len(selected),
                    case_start=start, case_end=end, population_total_cases=POPULATION,
                    canonical_population_sha256=digest(("\n".join(population) + "\n").encode()),
                    scope="case_range", population_complete=False)
    require(re.fullmatch("[0-9a-f]{40}", run["source_commit"]) is not None
            and run["attempt_id"] == ATTEMPT and run["case_ids"] == selected,
            "Run population or attempt differs")
    require(run["iterations"] == 50 and run["early_stop_on_accepted"] is False
            and run["numerical_threads"] == 1, "Run schedule differs")
    for name, doc in (("run", run), ("plan", plan), ("status", status), ("progress", progress),
                      ("summary", summary), ("completion", completion), ("launch", launch)):
        require(all(doc.get(k) == v for k, v in identity.items())
                and doc.get("population_complete") is False, f"Foreign range identity: {name}")
    require(Path(plan["output"]).resolve() == root.resolve(), "Plan output root differs")
    require(status["status"] == progress["status"] == summary["status"] == completion["status"]
            == launch["status"] == "complete" and type(status["worker_exit_code"]) is int
            and status["worker_exit_code"] == 0, "Worker is not successfully terminal")
    require(all(type(d.get("completed_cases")) is int and d["completed_cases"] == len(selected)
                for d in (status, progress, summary, completion, launch)), "Terminal range incomplete")
    run_hash = digest(files["run.toml"])
    require(summary["run_sha256"] == completion["run_sha256"] == run_hash,
            "Terminal run hash mismatch")
    require(status["completion_sha256"] == launch["completion_sha256"] == digest(files["completion.toml"])
            and completion["summary_sha256"] == digest(files["summary.toml"]),
            "Terminal completion/summary hash mismatch")
    require(status["worker_completion"] == launch["worker_completion"] == completion
            and status["worker_progress"] == progress, "Recorded worker metadata differs")
    require(isinstance(completion.get("completed_utc"), str) and completion["completed_utc"],
            "Missing completed timestamp")
    return run, plan, status, progress, summary, completion, selected, identity


def verify_sources(root, run, plan):
    runner = Path(plan["runner_dir"])
    source_root = runner.parents[1]
    head = subprocess.check_output(["git", "-C", str(source_root), "rev-parse", "HEAD"], text=True).strip()
    require(head == run["source_commit"], "Frozen runner commit changed")
    subprocess.run(["git", "-C", str(source_root), "diff", "--exit-code", "--quiet", "HEAD", "--"], check=True)
    archive, omitted = {}, {}
    require(run["sources"], "Missing source closure")
    state_hashes = {entry["sha256"] for label, entry in run["sources"].items()
                    if label.startswith("reference/state/") or Path(entry["path"]).suffix == ".jls"}
    for label, entry in run["sources"].items():
        require(sha(entry["sha256"]) and entry["snapshot"] == "source_snapshot/" + entry["sha256"],
                "Noncanonical source snapshot path")
        frozen = safe_file(root, entry["snapshot"])
        require(file_digest(Path(entry["path"])) == file_digest(frozen) == entry["sha256"],
                f"Live/frozen source changed: {label}")
        if entry["sha256"] in state_hashes:
            omitted[label] = entry["sha256"]
        else:
            archive[entry["snapshot"]] = frozen.read_bytes()
    for name, expected in plan["source_sha256"].items():
        require(Path(name).name == name and file_digest(runner / name) == expected,
                "Frozen controller/runner source changed")
    reference = run["sources"].get("reference-scaffold/reference")
    require(reference is not None, "Missing authenticated hydrophone reference index")
    reference_rows = list(csv.DictReader(io.StringIO(safe_file(root, reference["snapshot"]).read_text())))
    require([row["case_id"] for row in reference_rows] == canonical_population(run["hydrophone"]),
            "Reference index population differs")
    return archive, omitted, {row["case_id"]: row for row in reference_rows}


def verify_input(identity, reference, identifier, h):
    p, snr, capture, _, frame = identifier.split("-")
    require(identity["case_id"] == identifier and identity["pilot_id"] == p
            and identity["snr_db"] == int(snr[3:]) and identity["capture"] == int(capture[3:])
            and identity["hydrophone"] == h and identity["frame"] == int(frame[1:])
            and identity["configuration"] == f"n1024-{p}" and identity["reference_match"] is True
            and identity["payload_bits"] == PAYLOAD_BITS[p], "Input axes differ")
    numeric = {"capture", "hydrophone", "snr_db", "frame", "snapshot", "payload_seed", "noise_seed", "payload_bits"}
    for key, expected in reference.items():
        require(key in identity and (identity[key] == float(expected) if key in numeric else identity[key] == expected),
                f"Authenticated input reference mismatch: {key}")
    require(all(sha(v) for k, v in identity.items() if k.endswith("_sha256")), "Invalid input hash")
    require(math.isfinite(identity["reference_power"]) and identity["reference_power"] > 0
            and math.isclose(identity["noise_power"], identity["reference_power"] / 10 ** (identity["snr_db"] / 10),
                             rel_tol=1e-12, abs_tol=0), "Noise normalization differs")


def verify_import(root, run, receipt, original_scores=None):
    identifier = receipt["case_id"]
    ref = run["reference"]["cases"][identifier]
    original_root = Path(run["reference"]["root"])
    raw = safe_file(original_root, f"cases/{identifier}.toml").read_bytes()
    original = tomllib.loads(raw.decode())
    require(digest(raw) == receipt["original_receipt_sha256"] == ref["receipt_sha256"]
            and file_digest(safe_file(original_root, original["candidate"]["state_path"]))
            == receipt["original_state_sha256"] == ref["state_sha256"]
            == original["candidate"]["state_sha256"], "Import lineage hash mismatch")
    require(original["case_id"] == identifier and original["input_sha256"] == receipt["input_sha256"]
            and original["input_identity"] == receipt["input_identity"]
            and original["candidate_configuration"] == receipt["configuration"]
            and original["candidate"]["word_sha256"] == receipt["word_sha256"],
            "Imported input/configuration/word differs")
    if original_scores is not None:
        score = original_scores[identifier]
        require(all(score[k] == receipt[k] for k in
                    ("payload_errors", "payload_bits", "syndrome", "crc_valid", "known_bits_valid"))
                and score["state_sha256"] == ref["state_sha256"]
                and score["word_sha256"] == receipt["word_sha256"], "Imported pinned-summary score differs")
    return raw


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
    require(not (root / "failure.toml").exists(), "Execution has a failure receipt")
    names = ["run.toml", "controller_plan.json", "controller_launch.json", "status.json",
             "progress.toml", "summary.toml", "completion.toml", "worker.log"]
    names += [name for name in ("anchor.toml", "first_case_independent_audit.toml", "prelaunch.json")
              if (root / name).is_file()]
    files = {name: safe_file(root, name).read_bytes() for name in names}
    run, plan, status, progress, summary, completion, selected, identity = verify_range_metadata(files, root)
    sources, omitted, references = verify_sources(root, run, plan)
    reference = run["reference"]
    require(set(reference["cases"]) <= set(selected), "Foreign import registration")
    for name, expected in reference["pins"].items():
        require(file_digest(safe_file(Path(reference["root"]), name)) == expected, "Original reference pin changed")
    require("summary.toml" in reference["pins"], "Missing authenticated original scoring summary")
    original_summary = tomllib.loads(safe_file(Path(reference["root"]), "summary.toml").read_text())
    original_scores = {pair["case_id"]: pair["log"] for pair in original_summary["paired_case_differences"]}
    expected_files = {identifier + ".toml" for identifier in selected}
    require({p.name for p in (root / "cases").iterdir()} == expected_files
            and {p.name for p in (root / "case_completion").iterdir()} == expected_files
            and {p.name for p in (root / "states").iterdir()} == {i + ".jls" for i in selected},
            "Case/marker/state directory coverage differs")
    receipts, rows, imported, state_bytes = {}, [], set(), 0
    run_hash = digest(files["run.toml"])
    for index, identifier in enumerate(selected, identity["case_start"]):
        receipt_name, marker_name = f"cases/{identifier}.toml", f"case_completion/{identifier}.toml"
        raw, mark_raw = (safe_file(root, name).read_bytes() for name in (receipt_name, marker_name))
        r, marker = (tomllib.loads(data.decode()) for data in (raw, mark_raw))
        require(r["case_id"] == marker["case_id"] == identifier
                and type(r["population_case_index"]) is type(marker["population_case_index"]) is int
                and r["population_case_index"] == marker["population_case_index"] == index,
                "Canonical case index differs")
        require(r["source_commit"] == run["source_commit"] and r["attempt_id"] == ATTEMPT
                and r["run_sha256"] == marker["run_sha256"] == run_hash
                and marker["receipt_sha256"] == digest(raw) and marker["state_sha256"] == r["state_sha256"],
                "Case receipt/marker/run binding differs")
        require(r["status"] == "complete" and r["numerical_status"] == "passed" and r["iterations_run"] == 50
                and r["state_persisted_before_payload_scoring"] is True, "Incomplete/failed case")
        verify_configuration(r["configuration"])
        verify_input(r["input_identity"], references[identifier], identifier, run["hydrophone"])
        require(all(sha(r[k]) for k in ("input_sha256", "word_sha256", "state_sha256")), "Invalid case hash")
        require(r["state_path"] == f"states/{identifier}.jls", "Unexpected state path")
        state = safe_file(root, r["state_path"])
        require(file_digest(state) == r["state_sha256"], "Saved state hash mismatch")
        state_bytes += state.stat().st_size
        require(type(r["payload_errors"]) is type(r["payload_bits"]) is type(r["syndrome"]) is int
                and 0 <= r["payload_errors"] <= r["payload_bits"] == r["input_identity"]["payload_bits"]
                and r["syndrome"] >= 0, "Invalid score counts")
        require(all(type(r[k]) is bool for k in ("crc_valid", "known_bits_valid", "strict_accepted", "false_accept", "timing_eligible"))
                and r["known_bits_valid"] is True, "Invalid score flags")
        strict = r["crc_valid"] and r["syndrome"] == 0 and r["known_bits_valid"]
        require(r["strict_accepted"] == strict and r["false_accept"] == (strict and r["payload_errors"] > 0),
                "Acceptance mismatch")
        is_import = r["origin"] == "authenticated_original_log_import"
        require(is_import or r["origin"] == "new_frozen_s2log_solve", "Unexpected case origin")
        require(r["timing_eligible"] == (not is_import), "Timing eligibility mismatch")
        if is_import:
            imported.add(identifier)
            receipts[f"original_receipts/{identifier}.toml"] = verify_import(root, run, r, original_scores)
        for key in ("complete_decode_seconds", "complete_allocated_bytes"):
            require(type(r[key]) in (int, float) and math.isfinite(r[key]) and r[key] >= 0, "Invalid timing/allocation")
            require(not is_import or r[key] == 0, "Imported case has new timing")
        p, snr, capture, _, frame = identifier.split("-")
        rows.append(dict(case_id=identifier, population_case_index=index, pilot_id=p, capture=int(capture[3:]),
                         hydrophone=run["hydrophone"], snr_db=int(snr[3:]), frame=int(frame[1:]),
                         **{k: r[k] for k in ("origin", "payload_errors", "payload_bits", "strict_accepted", "false_accept",
                             "crc_valid", "syndrome", "known_bits_valid", "numerical_status", "iterations_run",
                             "timing_eligible", "complete_decode_seconds", "complete_allocated_bytes", "input_sha256",
                             "word_sha256", "state_sha256")}, receipt_sha256=digest(raw)))
        receipts[receipt_name], receipts[marker_name] = raw, mark_raw
        if len(rows) % 250 == 0:
            print(f"Authenticated {len(rows)}/{len(selected)} range receipts, markers and state hashes", flush=True)
    totals = dict(cases=len(rows), payload_errors=sum(r["payload_errors"] for r in rows),
                  payload_bits=sum(r["payload_bits"] for r in rows), exact_payloads=sum(r["payload_errors"] == 0 for r in rows),
                  strict_successes=sum(r["strict_accepted"] for r in rows), false_accepts=sum(r["false_accept"] for r in rows))
    require(imported == set(reference["cases"]) and summary["imported_cases"] == progress["imported_cases"] == len(imported),
            "Import population/count differs")
    require(summary["totals"] == totals, "Terminal summary totals differ")
    require(summary["case_receipt_sha256"] == {r["case_id"]: r["receipt_sha256"] for r in rows},
            "Terminal receipt hash map differs")
    require(not (root / "failure.toml").exists(), "Failure appeared during export")
    require(all(safe_file(root, name).read_bytes() == data for name, data in files.items()),
            "Terminal metadata changed during export")
    snapshot = dict(schema_version=1, status="complete", receiver="s2-log", **identity,
                    range_complete=True, completed_cases=len(rows), attempt_id=ATTEMPT,
                    run_sha256=run_hash, local_execution_root=str(root), export_verified_utc=now(),
                    completed_utc=completion["completed_utc"], first_case=selected[0], last_case=selected[-1],
                    selected_case_ids_sha256=digest(("\n".join(selected) + "\n").encode()),
                    new_solve_cases=len(rows) - len(imported), imported_cases=len(imported), totals=totals,
                    case_state_hashes_verified=len(rows), case_state_bytes_hashed=state_bytes,
                    source_logical_entries_verified=len(run["sources"]), frozen_source_blobs_included=len(sources),
                    source_logical_entries_archived=len(run["sources"]) - len(omitted),
                    omitted_source_states={label: run["sources"][label] for label in omitted},
                    omitted_source_state_count=len(omitted),
                    excluded_raw_reference_states=omitted, large_states_included=False,
                    state_deserialization_or_rescoring_in_export=False, failure_receipt_present_at_export=False,
                    completion_sha256=digest(files["completion.toml"]), summary_sha256=digest(files["summary.toml"]),
                    selection="All and only registered terminal canonical case range; no cross-host union",
                    input_validation="Every frozen reference-index field compared; decoder-input digest retained, not reconstructed",
                    timing_scope=run["timing_boundary"], speed_comparison_claimed=False)
    destination.mkdir(parents=True)
    for name, data in files.items():
        (destination / name).write_bytes(data)
    write_archive(destination / "receipts.tar.gz", receipts)
    write_archive(destination / "source_snapshot.tar.gz", sources)
    with (destination / "frames.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader(); writer.writerows(rows)
    fields = ("pilot_id", "capture", "hydrophone", "snr_db", "completed_frames", "total_frames",
              "status", "payload_errors", "payload_bits", "ber_observed", "strict_successes", "false_accepts")
    with (destination / "cells.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields); writer.writeheader()
        for p in PAYLOAD_BITS:
            for c in range(1, 5):
                for snr in range(0, 31, 2):
                    cell = [r for r in rows if (r["pilot_id"], r["capture"], r["snr_db"]) == (p, c, snr)]
                    errors, bits = (sum(r[k] for r in cell) for k in ("payload_errors", "payload_bits"))
                    writer.writerow(dict(zip(fields, (p, c, run["hydrophone"], snr, len(cell), 47,
                        "complete" if len(cell) == 47 else "partial" if cell else "not_in_range", errors, bits,
                        errors / bits if bits else "", sum(r["strict_accepted"] for r in cell), sum(r["false_accept"] for r in cell)))))
    (destination / "snapshot.json").write_bytes(json_bytes(snapshot))
    (destination / "README.md").write_text(f"""# s2-log H{run['hydrophone']} completed subrange {identity['case_start']}–{identity['case_end']}

This publishes **{len(rows):,}/{len(rows):,} registered range cases**, not a complete H{run['hydrophone']} population.
Canonical whole-population positions are {identity['case_start']}–{identity['case_end']} of 9,024.
`range_complete=true`; `population_complete=false`. No cross-host union or whole-H BER curve is included.
Source commit: `{run['source_commit']}`. Completion: `{completion['completed_utc']}` UTC.
Origins: {len(rows) - len(imported):,} new solves and {len(imported)} authenticated original imports.

`frames.csv` retains every range case and canonical index. `cells.csv` lists all 192 pilot/capture/SNR cells;
BER there is errors/bits for included frames only. A partial cell is not a complete 47-frame cell.
Missing positions must be supplied by independently authenticated, nonoverlapping results before
claiming a complete H{run['hydrophone']} population. No speed comparison is claimed.

The exporter authenticated terminal completion/summary/controller bindings, recomputed all terminal
totals and the exact receipt hash map, checked every receipt/marker/run/canonical-index binding,
and hashed every saved solver state. Fixed numerical configuration and prior-array hashes were checked.
Every recorded field in the frozen hydrophone reference index was compared with each input identity.
Original import receipts, state hashes, input/configuration/word identity, pinned-summary scores and source pins were checked.
It did not deserialize states, reconstruct decoder-input digests, rerun a receiver, or repeat scoring.
Any included first-case audit retains its recorded first-case scope, not an all-case readback claim.

`receipts.tar.gz` includes receipts, completion markers and original import receipts.
`source_snapshot.tar.gz` includes deduplicated frozen source/configuration/reference blobs named as
registered in `run.toml`; raw reference `.jls` states are deliberately excluded and listed in `snapshot.json`.
All solver states remain in the local execution root named there. No raw `.jls` states are published.
`SHA256.json` lists every published file except itself and SHA-256 hashes for every archive member.
The frozen execution source worktree was not changed by export.
""")
    manifest = dict(schema_version=1, completed_cases=len(rows), **identity,
                    omitted_source_states=snapshot["omitted_source_states"],
                    archives={name: {member: digest(data) for member, data in sorted(entries.items())}
                              for name, entries in (("receipts.tar.gz", receipts), ("source_snapshot.tar.gz", sources))},
                    files={p.name: file_digest(p) for p in sorted(destination.iterdir())})
    (destination / "SHA256.json").write_bytes(json_bytes(manifest))
    print(json.dumps(snapshot, indent=2), flush=True)
    return snapshot


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    args = parser.parse_args()
    export(args.root.resolve(strict=True), args.destination.absolute())
