#!/usr/bin/env python3
"""Authenticate the canonical H3 union; never execute or rescore a receiver."""
from __future__ import annotations

import argparse
import csv
from datetime import datetime
import gzip
import hashlib
import io
import json
import math
from pathlib import Path, PurePosixPath
import re
import struct
import tarfile
import tomllib
from functools import cache

SOURCE = "4867be4e222543df385a754991873d30fcca891b"
POPULATION = "a7186a94bb45a775e377fc863125764347b42accdd218ffb520d638b99dded21"
REFERENCE = "56a0352965ed6a6f4c2f1792b4058ff3c671357de542651143f3522d82ce623d"
GRAPH = "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
RUNS = {"prefix": "d48a284a4d287d6e1640ff69bae4b8edb594f733cca4d3e70890449bc9b1beb4",
        "tail": "f3ae8db7165d5d05a8a11ade2ec244b0170bd994a86f72bc5d7ec4ee85733b4e"}
TAIL_MANIFEST = "f49bbff13b45b78484dcf7ab84e6448dd51837befa47b326c0029f20cccf9993"
IMPORT_MANIFEST = "bea0c9bb830a3e9017785db43ce0d104938b00f44f5ffe0083aa5c76e28f9b67"
HISTORICAL_PROVENANCE = "e6ecc1e76c0c7af1dd4fd068951c1b038fb2b2332a091e76949bd2de564e9e80"
FINALIZER = "73300221910933478da5761b6804e614c526eda38b315c36f27e46513980a3ad"
POST_REVIEW = "9fa143c34c6cfccced919ad54fe6ce20f6516ef2ff4ddd3f2a45caf2acdf83b8"
PHYSICAL = ("payload_sha256", "transmitted_sha256", "replayed_sha256", "noise_sha256", "received_sha256")
COORDINATE = dict(beta=.8, rho=3., channel_anchor_weight=4., channel_smoothness_weight=.2,
                  expected_variance_weight=1.)


def need(value, message):
    if not value:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def read(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), "Missing or unsafe file: " + str(path))
    return path.read_bytes()


def file_sha(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), "Missing or unsafe file: " + str(path))
    before = path.stat()
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    after = path.stat()
    need((before.st_size, before.st_mtime_ns, before.st_ino) ==
         (after.st_size, after.st_mtime_ns, after.st_ino), "File changed while hashing")
    return digest.hexdigest(), after.st_size


def toml(raw):
    return tomllib.loads(raw.decode("utf-8"))


@cache
def ids():
    return [f"{p}-snr{s:02d}-red{c}-h3-f{f:02d}" for p in ("p025", "p05", "p15")
            for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def validate_configuration(config):
    expected = dict(formula="2log1p(E/2)", weight_formula="2/(2+E)", iterations=50,
                    early_stop_on_accepted=False, fit_scale=1., fixed_derivative_matching_constant=2.,
                    loss_identity="log_expected_residual_energy_derivative_matched",
                    channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10, coordinate=COORDINATE)
    need(all(config.get(k) == v for k, v in expected.items()) and
         config["early_stop_on_accepted"] is False, "Frozen scientific configuration differs")
    real, imag, precision = (config[k] for k in ("prior_gain_real", "prior_gain_imag", "prior_precision"))
    need(len(real) == len(imag) == len(precision) == 4 and
         all(math.isfinite(x) for a in (real, imag, precision) for x in a) and
         all(x > 0 for x in precision), "Invalid native prior")
    raw = b"ComplexF64:(4,)\n" + b"".join(struct.pack("<dd", r, i) for r, i in zip(real, imag))
    raw += b"Float64:(4,)\n" + b"".join(struct.pack("<d", x) for x in precision)
    need(sha(raw) == config["prior_sha256"], "Native prior hash mismatch")


def check_case(raw, marker_raw, run, summary, index, reference):
    receipt, marker = toml(raw), toml(marker_raw)
    identifier = ids()[index - 1]
    need(receipt["case_id"] == marker["case_id"] == identifier and
         receipt["population_case_index"] == marker["population_case_index"] == index,
         "Case/index binding differs")
    run_sha = RUNS["prefix" if index <= 6000 else "tail"]
    need(receipt["run_sha256"] == marker["run_sha256"] == run_sha and
         marker["receipt_sha256"] == summary["case_receipt_sha256"][identifier] == sha(raw) and
         receipt["state_sha256"] == marker["state_sha256"] and receipt["source_commit"] == SOURCE,
         "Receipt/marker/source binding differs")
    need(receipt["attempt_id"] == "DARIA-S2LOG-FULLCURVES-20261211-001" and
         receipt["status"] == "complete" and receipt["numerical_status"] == "passed" and
         receipt["iterations_run"] == 50 and receipt["state_persisted_before_payload_scoring"] is True,
         "Numerical or persistence gate failed")
    need(receipt["state_path"] == f"states/{identifier}.jls", "Unsafe state path")
    if index <= 6000:
        need(receipt["execution_id"] == run["execution_id"] == "H3-CANONICAL-PREFIX-20261212-002" and
             receipt["timing_eligible"] is False and receipt["complete_decode_seconds"] == 0 and
             receipt["complete_allocated_bytes"] == 0, "Prefix execution/timing scope differs")
    validate_configuration(receipt["configuration"])
    identity = receipt["input_identity"]
    need(all(isinstance(receipt.get(key), str) and re.fullmatch("[0-9a-f]{64}", receipt[key])
             for key in ("state_sha256", "input_sha256", "word_sha256")), "Invalid scientific hash encoding")
    numeric = {"capture", "hydrophone", "snr_db", "frame", "snapshot", "payload_seed", "noise_seed", "payload_bits"}
    need(identity["graph_sha256"] == GRAPH and identity["reference_match"] is True,
         "Graph or canonical reference gate failed")
    for key, expected in reference.items():
        need(key in identity and (identity[key] == float(expected) if key in numeric else identity[key] == expected),
             f"Canonical identity differs: {identifier}/{key}")
    bits, errors = receipt["payload_bits"], receipt["payload_errors"]
    expected_bits = {"p025": 2284, "p05": 2024, "p15": 1004}[identity["pilot_id"]]
    need(type(bits) is type(errors) is int and 0 <= errors <= bits == expected_bits == identity["payload_bits"],
         "Scientific denominator or error count differs")
    strict = receipt["crc_valid"] and receipt["syndrome"] == 0 and receipt["known_bits_valid"]
    need(type(receipt["crc_valid"]) is bool and type(receipt["syndrome"]) is int and
         receipt["known_bits_valid"] is True and receipt["strict_accepted"] == strict and
         receipt["false_accept"] == (strict and errors > 0), "Acceptance flags differ")
    return receipt


def totals(receipts):
    return dict(cases=len(receipts), payload_errors=sum(r["payload_errors"] for r in receipts),
                payload_bits=sum(r["payload_bits"] for r in receipts),
                exact_payloads=sum(r["payload_errors"] == 0 for r in receipts),
                strict_successes=sum(r["strict_accepted"] for r in receipts),
                false_accepts=sum(r["false_accept"] for r in receipts))


def safe_archive(path):
    members = {}
    total = 0
    with tarfile.open(path, "r|gz") as archive:
        for entry in archive:
            p = PurePosixPath(entry.name)
            need(entry.isfile() and not p.is_absolute() and ".." not in p.parts and
                 "\\" not in entry.name and str(p) == entry.name and entry.name not in members and
                 entry.size <= 32 * 1024 * 1024, "Unsafe/oversized archive entry")
            total += entry.size
            need(len(members) < 25000 and total <= 256 * 1024 * 1024, "Oversized metadata archive")
            members[entry.name] = archive.extractfile(entry).read()
    return members


def write_archive(path, members):
    with path.open("xb") as stream, gzip.GzipFile(fileobj=stream, mode="wb", filename="", mtime=0) as gz:
        with tarfile.open(fileobj=gz, mode="w|") as archive:
            for name, raw in sorted(members.items()):
                entry = tarfile.TarInfo(name)
                entry.size = len(raw)
                entry.mode = 0o644
                entry.mtime = 0
                archive.addfile(entry, io.BytesIO(raw))


def validate_metadata(members):
    reference_raw = members["canonical_reference.csv"]
    need(sha(reference_raw) == REFERENCE, "Canonical reference pin differs")
    reference_rows = list(csv.DictReader(io.StringIO(reference_raw.decode())))
    need([r["case_id"] for r in reference_rows] == ids(), "Canonical reference coverage differs")
    reference = {r["case_id"]: r for r in reference_rows}
    published_raw = members["published_tail_SHA256.json"]
    need(sha(published_raw) == TAIL_MANIFEST, "Published cc8abd3 tail manifest pin differs")
    published = json.loads(published_raw)
    imported = toml(members["prefix_imports.toml"])
    need(sha(members["prefix_imports.toml"]) == IMPORT_MANIFEST, "Prefix import manifest differs")
    all_receipts, mapping, omitted = [], [], []
    sources = []
    for part, start, end in (("prefix", 1, 6000), ("tail", 6001, 9024)):
        run_raw = members[f"{part}/run.toml"]
        need(sha(run_raw) == RUNS[part], "Registered run pin differs")
        run = toml(run_raw)
        summary = toml(members[f"{part}/summary.toml"])
        completion = toml(members[f"{part}/completion.toml"])
        if part == "tail":
            for name in ("run.toml", "summary.toml", "completion.toml", "progress.toml"):
                need(sha(members[f"tail/{name}"]) == published["files"][name],
                     "Tail terminal metadata differs from cc8abd3")
        need(run["case_ids"] == ids()[start - 1:end] and run["source_commit"] == SOURCE and
             run["canonical_population_sha256"] == POPULATION and run["hydrophone"] == 3 and
             run["iterations"] == 50 and run["early_stop_on_accepted"] is False and run["numerical_threads"] == 1,
             "Registration science or population differs")
        need(completion["status"] == summary["status"] == "complete" and
             completion["completed_cases"] == summary["completed_cases"] == end - start + 1 and
             completion["run_sha256"] == summary["run_sha256"] == RUNS[part] and
             completion["summary_sha256"] == sha(members[f"{part}/summary.toml"]) and
             completion["case_start"] == summary["case_start"] == start and
             completion["case_end"] == summary["case_end"] == end,
             "Terminal completion binding differs")
        sources.append({k: v["sha256"] for k, v in run["sources"].items()})
        need(len(run["sources"]) == 530, "Incomplete frozen source closure")
        for table in ("sources", "references"):
            for label, entry in run.get(table, {}).items():
                need(entry["snapshot"] == "source_snapshot/" + entry["sha256"], "Unsafe source snapshot path")
                if Path(entry["path"]).suffix in (".jls", ".bin"):
                    omitted.append(dict(part=part, table=table, label=label, **entry))
                else:
                    need(sha(members["snapshots/" + entry["sha256"]]) == entry["sha256"],
                         "Frozen source/reference snapshot differs: " + label)
        receipts = []
        for index in range(start, end + 1):
            identifier = ids()[index - 1]
            raw, marker = (members[f"{part}/{kind}/{identifier}.toml"] for kind in ("cases", "case_completion"))
            if part == "tail":
                for kind, data in (("cases", raw), ("case_completion", marker)):
                    need(sha(data) == published["archives"]["receipts.tar.gz"][f"{kind}/{identifier}.toml"],
                         "Tail differs from exact published cc8abd3 receipt/marker")
            receipt = check_case(raw, marker, run, summary, index, reference[identifier])
            is_import = receipt["origin"] != "new_frozen_s2log_solve"
            if is_import:
                original_raw = members[f"imports/{part}/{identifier}.toml"]
                original = toml(original_raw)
                if part == "prefix":
                    pin = imported["imports"][identifier]
                    need(receipt["original_kind"] == pin["kind"] and
                         receipt["original_receipt_sha256"] == pin["receipt_sha256"] == sha(original_raw) and
                         receipt["original_state_sha256"] == pin["state_sha256"], "Prefix import mapping differs")
                    expected_origin = ("authenticated_original_log_import" if pin["kind"] == "screen"
                                       else "authenticated_canonical_diagnostic_import")
                else:
                    pin = run["reference"]["cases"][identifier]
                    need(receipt["original_receipt_sha256"] == pin["receipt_sha256"] == sha(original_raw) and
                         receipt["original_state_sha256"] == pin["state_sha256"], "Tail import mapping differs")
                    expected_origin = "authenticated_original_log_import"
                need(receipt["origin"] == expected_origin and original["input_identity"] == receipt["input_identity"] and
                     original["input_sha256"] == receipt["input_sha256"], "Imported input lineage differs")
                candidate = original.get("candidate", original)
                need(candidate["state_sha256"] == receipt["original_state_sha256"] and
                     candidate["word_sha256"] == receipt["word_sha256"], "Imported state/word lineage differs")
                original_config = original.get("candidate_configuration", original.get("configuration"))
                need(original_config == receipt["configuration"], "Imported objective/configuration differs")
                for key in ("payload_bits", "payload_errors", "crc_valid", "syndrome", "known_bits_valid"):
                    if key in candidate:
                        need(candidate[key] == receipt[key], "Imported scientific score differs: " + key)
                    if part == "prefix":
                        need(pin[key] == receipt[key], "Imported manifest score differs: " + key)
            mapping.append(dict(case_id=identifier, population_case_index=index, part=part,
                                run_sha256=RUNS[part], origin=receipt["origin"], imported=is_import,
                                receipt_sha256=sha(raw), marker_sha256=sha(marker),
                                state_sha256=receipt["state_sha256"],
                                original_receipt_sha256=receipt.get("original_receipt_sha256"),
                                original_state_sha256=receipt.get("original_state_sha256")))
            receipts.append(receipt)
        need(summary["totals"] == totals(receipts) and
             len(summary["case_receipt_sha256"]) == len(receipts), "Terminal receipt map/totals differ")
        need(sum(r["origin"] != "new_frozen_s2log_solve" for r in receipts) == (9 if part == "prefix" else 4),
             "Import count differs")
        all_receipts.extend(receipts)
    need(sources[0] == sources[1], "Prefix and tail source closures differ")
    need(totals(all_receipts) == dict(cases=9024, payload_errors=431756, payload_bits=15978496,
                                    exact_payloads=6543, strict_successes=5610, false_accepts=0),
         "Full canonical union differs from independently reviewed terminal totals")
    expected_cases = {f"{part}/{kind}/{identifier}.toml"
                      for index, identifier in enumerate(ids(), 1)
                      for part in ("prefix" if index <= 6000 else "tail",)
                      for kind in ("cases", "case_completion")}
    need({n for n in members if "/cases/" in n or "/case_completion/" in n} == expected_cases,
         "Receipt or marker coverage has unexpected entries")
    return all_receipts, mapping, omitted


def historical_state_audit(members, bindings, inventory):
    raw = members["historical-review/s2_log_h23_provenance.json"]
    need(sha(raw) == HISTORICAL_PROVENANCE, "Historical complete-state attestation differs")
    finalizer_raw = members["historical-review/finish-attempt-002/status.json"]
    review_raw = members["historical-review/post-promotion-review-20261213-001.json"]
    need(sha(finalizer_raw) == FINALIZER and sha(review_raw) == POST_REVIEW,
         "Historical guarded finalizer or independent review differs")
    finalizer, review = json.loads(finalizer_raw), json.loads(review_raw)
    need(finalizer["status"] == "complete" and finalizer["promoted"]["data/s2_log_h23_provenance.json"] ==
         HISTORICAL_PROVENANCE and review["promotion_status_sha256"] == FINALIZER and
         review["status"] == "reviewed_complete", "Historical attestation chain differs")
    for name, digest in finalizer["terminal_proof"].items():
        need(sha(members["prefix/" + name]) == digest, "Current prefix terminal differs from full audit")
    provenance = json.loads(raw)["sources"]["3"]
    need(provenance["available_cases"] == 9024 and provenance["population_complete"] is True and
         provenance["totals"] == dict(cases=9024, payload_errors=431756, payload_bits=15978496,
                                      exact_payloads=6543, strict_successes=5610, false_accepts=0),
         "Historical complete canonical result scope differs")
    prefix, tail = provenance["packages"]
    terminal_ns = int(datetime.fromisoformat(finalizer["completed_utc"]).timestamp() * 1_000_000_000)
    need(all(type(s["state_mtime_ns"]) is int and s["state_mtime_ns"] <= terminal_ns for s in inventory),
         "A local saved state was modified after historical terminal audit; freshly hash that file before admission")
    prefix_map = {b["case_id"]: b["state_sha256"] for b in bindings if b["part"] == "prefix"}
    need(sha(json.dumps(prefix_map, sort_keys=True).encode()) == prefix["state_sha256_map_digest"] and
         prefix["saved_states_freshly_hashed"] == 6000 and prefix["run_sha256"] == RUNS["prefix"],
         "Recomputed prefix state SHA map differs from historical full readback")
    snapshot_raw = members["historical-review/published_tail_snapshot.json"]
    manifest = json.loads(members["published_tail_SHA256.json"])
    need(sha(snapshot_raw) == manifest["files"]["snapshot.json"], "Published tail state attestation differs")
    snapshot = json.loads(snapshot_raw)
    need(snapshot["case_state_hashes_verified"] == 3024 and snapshot["run_sha256"] == RUNS["tail"] and
         snapshot["case_state_bytes_hashed"] == tail["exporter_state_hash_verification"]["bytes"] and
         tail["manifest_sha256"] == TAIL_MANIFEST, "Tail full-state readback scope differs")
    for part, expected in (("prefix", prefix["saved_state_bytes_hashed"]),
                           ("tail", snapshot["case_state_bytes_hashed"])):
        need(sum(s["state_bytes"] for s in inventory if s["part"] == part) == expected,
             "Current retained-state size sum differs from historical readback")
    return dict(historical_states_read_back=9024,
                historical_state_bytes_hashed=prefix["saved_state_bytes_hashed"] + snapshot["case_state_bytes_hashed"],
                prefix_state_sha_map_digest=prefix["state_sha256_map_digest"],
                historical_finalizer_completed_utc=finalizer["completed_utc"],
                current_local_state_inventory_cases=9024,
                current_local_state_inventory_bytes=sum(s["state_bytes"] for s in inventory),
                current_full_population_state_rehash=False,
                interpretation="Historical complete byte readback attested; all local files now present with recorded sizes/stat metadata. No fresh full-state hash claim today.")


def build(root, runs_root, published_manifest, historical_provenance=None, published_tail_snapshot=None):
    members = {"published_tail_SHA256.json": read(published_manifest)}
    prefix = runs_root / "h3-canonical-prefix-20261212-002"
    tail = runs_root / "h3-tail-6001-9024-execution001"
    members["prefix_imports.toml"] = read(runs_root / "h3-canonical-prefix-20261212-001-tools/imports.toml")
    parts = {"prefix": prefix, "tail": tail}
    initial_pins = {}
    for part, path in parts.items():
        need(not (path / "failure.toml").exists(), "Range has failure receipt")
        run = toml(read(path / "run.toml"))
        selected = run["case_ids"]
        for kind, suffix in (("cases", ".toml"), ("case_completion", ".toml"), ("states", ".jls")):
            need({p.name for p in (path / kind).iterdir()} == {identifier + suffix for identifier in selected},
                 "Local result inventory differs: " + str(path / kind))
        for name in ("run.toml", "completion.toml", "summary.toml", "progress.toml"):
            members[f"{part}/{name}"] = read(path / name)
            initial_pins[str(path / name)] = sha(members[f"{part}/{name}"])
        for table in ("sources", "references"):
            for label, entry in run.get(table, {}).items():
                if Path(entry["path"]).suffix in (".jls", ".bin"):
                    continue
                raw = read(path / entry["snapshot"])
                need(sha(raw) == entry["sha256"], "Frozen source changed")
                members["snapshots/" + entry["sha256"]] = raw
        for identifier in selected:
            raw = read(path / "cases" / f"{identifier}.toml")
            members[f"{part}/cases/{identifier}.toml"] = raw
            members[f"{part}/case_completion/{identifier}.toml"] = read(path / "case_completion" / f"{identifier}.toml")
            receipt = toml(raw)
            if receipt["origin"] != "new_frozen_s2log_solve":
                if "original_receipt_path" in receipt:
                    original = Path(receipt["original_receipt_path"])
                else:
                    original = Path(run["reference"]["root"]) / "cases" / f"{identifier}.toml"
                members[f"imports/{part}/{identifier}.toml"] = read(original)
    run = toml(members["prefix/run.toml"])
    members["canonical_reference.csv"] = read(prefix / run["sources"]["reference-scaffold/reference"]["snapshot"])
    finalization = runs_root / "h3-v5-finalization-20261212-001"
    for name in ("post-promotion-review-20261213-001.json", "finish-attempt-002/status.json"):
        members["historical-review/" + name] = read(finalization / name)
    if historical_provenance is not None:
        need(published_tail_snapshot is not None, "Historical mode requires the pinned published tail snapshot")
        members["historical-review/s2_log_h23_provenance.json"] = read(historical_provenance)
        members["historical-review/published_tail_snapshot.json"] = read(published_tail_snapshot)
    receipts, mapping, omitted = validate_metadata(members)
    state_inventory = []
    for count, (receipt, binding) in enumerate(zip(receipts, mapping), 1):
        path = parts[binding["part"]] / receipt["state_path"]
        need(path.is_file() and not path.is_symlink(), "Missing/unsafe retained saved state")
        stat = path.stat()
        if historical_provenance is None:
            digest, size = file_sha(path)
            need(digest == receipt["state_sha256"], "Saved state SHA differs: " + receipt["case_id"])
        else:
            digest, size = receipt["state_sha256"], stat.st_size
        state_inventory.append(dict(case_id=receipt["case_id"], part=binding["part"], state_sha256=digest,
                                    state_bytes=size, retained_local_path=str(path), state_mtime_ns=stat.st_mtime_ns,
                                    state_ctime_ns=stat.st_ctime_ns, state_inode=stat.st_ino,
                                    current_fresh_sha256_check=historical_provenance is None))
        if count % 500 == 0:
            print(f"Saved-state {'fresh hashes' if historical_provenance is None else 'presence/size inventory'}: {count}/9024", flush=True)
    need(all(sha(read(Path(path))) == digest for path, digest in initial_pins.items()),
         "Terminal metadata changed while auditing saved states")
    for row in state_inventory:
        stat = Path(row["retained_local_path"]).stat()
        need((stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_ino) ==
             (row["state_bytes"], row["state_mtime_ns"], row["state_ctime_ns"], row["state_inode"]),
             "Retained saved-state stat changed during audit")
    attestation = historical_state_audit(members, mapping, state_inventory) if historical_provenance is not None else None
    output(root, members, receipts, mapping, omitted, state_inventory, attestation)


def output(root, members, receipts, mapping, omitted, state_inventory, historical_attestation=None):
    need(not (root / "completion.json").exists(), "Refusing to replace publication")
    archive = root / "metadata.tar.gz"
    write_archive(archive, members)
    def emit(name, value):
        (root / name).write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")
    emit("case_bindings.json", mapping)
    emit("saved_state_inventory.json", state_inventory)
    emit("omitted_raw_source_artifacts.json", omitted)
    fields = ["population_case_index", "case_id", "run_sha256", "origin", "payload_bits", "payload_errors",
              "strict_accepted", "crc_valid", "syndrome", "known_bits_valid", "false_accept", "iterations_run",
              "receipt_sha256", "state_sha256", "input_sha256", "word_sha256", *PHYSICAL,
              "corrected_sha256", "capture_sha256", "graph_sha256", "payload_seed", "noise_seed", "snapshot"]
    with (root / "frames.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for receipt, binding in zip(receipts, mapping):
            row = {**receipt, **receipt["input_identity"], "receipt_sha256": binding["receipt_sha256"]}
            writer.writerow({key: row[key] for key in fields})
    cells = []
    for pilot in ("p025", "p05", "p15"):
        for capture in range(1, 5):
            for snr in range(0, 31, 2):
                group = [r for r in receipts if (r["input_identity"]["pilot_id"], r["input_identity"]["capture"],
                         int(r["input_identity"]["snr_db"])) == (pilot, capture, snr)]
                need(len(group) == 47, "Incomplete 47-frame condition")
                cells.append(dict(pilot_id=pilot, capture=capture, hydrophone=3, snr_db=snr, **totals(group)))
    with (root / "cells.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(cells[0]))
        writer.writeheader()
        writer.writerows(cells)
    emit("completion.json", dict(status="complete_metadata_publication", configuration="N1024-rate1/4-H3-DARIA-s2-log",
         totals=totals(receipts), conditions=192, frames_per_condition=47,
         imported_cases=13, new_solve_cases=9011, run_sha256=RUNS, source_commit=SOURCE,
         canonical_reference_sha256=REFERENCE, canonical_population_sha256=POPULATION, graph_sha256=GRAPH,
         saved_states_freshly_hashed_today=9024 if historical_attestation is None else 0,
         saved_state_bytes_freshly_hashed_today=sum(s["state_bytes"] for s in state_inventory) if historical_attestation is None else 0,
         historical_full_state_readback=historical_attestation,
         metadata_archive_sha256=file_sha(archive)[0], metadata_archive_members=len(members),
         receiver_updates_executed=0, payload_rescoring_calls=0,
         physical_arrays_uploaded=False, saved_states_uploaded=False,
         excluded="Historical Acer prefix with failed cross-host waveform identity is not admitted.",
         claim_boundary="Authenticated canonical result metadata; no new performance or speed-ranking claim. Raw states remain local."))
    write_manifest(root)


def write_manifest(root):
    names = [p for p in root.iterdir() if p.is_file() and p.name != "SHA256.json"]
    (root / "SHA256.json").write_text(json.dumps({p.name: file_sha(p)[0] for p in sorted(names)},
                                                indent=2, sort_keys=True) + "\n")


def validate_csv(root, receipts, bindings):
    frames = list(csv.DictReader(io.StringIO(read(root / "frames.csv").decode())))
    need([row["case_id"] for row in frames] == ids(), "Frame CSV population differs")
    integers = {"population_case_index", "payload_bits", "payload_errors", "syndrome", "iterations_run",
                "payload_seed", "noise_seed", "snapshot"}
    booleans = {"strict_accepted", "crc_valid", "known_bits_valid", "false_accept"}
    for row, receipt, binding in zip(frames, receipts, bindings):
        expected = {**receipt, **receipt["input_identity"], "receipt_sha256": binding["receipt_sha256"]}
        for key, value in row.items():
            if key in integers:
                need(value == str(expected[key]), "Frame integer differs: " + key)
            elif key in booleans:
                need(value == str(expected[key]), "Frame Boolean differs: " + key)
            else:
                need(value == expected[key], "Frame scientific identity differs: " + key)
    cells = list(csv.DictReader(io.StringIO(read(root / "cells.csv").decode())))
    expected_keys = [(p, c, s) for p in ("p025", "p05", "p15") for c in range(1, 5) for s in range(0, 31, 2)]
    need([(r["pilot_id"], int(r["capture"]), int(r["snr_db"])) for r in cells] == expected_keys,
         "Cell CSV coverage differs")
    for row, (pilot, capture, snr) in zip(cells, expected_keys):
        group = [r for r in receipts if (r["input_identity"]["pilot_id"], r["input_identity"]["capture"],
                 int(r["input_identity"]["snr_db"])) == (pilot, capture, snr)]
        need(len(group) == 47 and row["hydrophone"] == "3" and
             all(row[k] == str(v) for k, v in totals(group).items()), "Cell aggregate differs")


def verify(root, check_local_states=False):
    manifest = json.loads(read(root / "SHA256.json"))
    need({p.name for p in root.iterdir() if p.is_file()} == set(manifest) | {"SHA256.json"},
         "Publication file inventory differs")
    for name, digest in manifest.items():
        need(Path(name).name == name and file_sha(root / name)[0] == digest, "Publication file hash differs")
    members = safe_archive(root / "metadata.tar.gz")
    receipts, bindings, omitted = validate_metadata(members)
    need(bindings == json.loads(read(root / "case_bindings.json")) and
         omitted == json.loads(read(root / "omitted_raw_source_artifacts.json")), "Derived binding or omission map differs")
    validate_csv(root, receipts, bindings)
    inventory = json.loads(read(root / "saved_state_inventory.json"))
    need(len(inventory) == 9024 and all(s["case_id"] == b["case_id"] and s["part"] == b["part"] and
         s["state_sha256"] == b["state_sha256"] and type(s["state_bytes"]) is int and s["state_bytes"] > 0
         for s, b in zip(inventory, bindings)), "Retained local-state inventory differs")
    completion = json.loads(read(root / "completion.json"))
    need(completion["totals"] == totals(receipts) and
         completion["imported_cases"] == 13 and completion["new_solve_cases"] == 9011 and
         completion["receiver_updates_executed"] == completion["payload_rescoring_calls"] == 0 and
         completion["physical_arrays_uploaded"] is completion["saved_states_uploaded"] is False and
         completion["metadata_archive_sha256"] ==
         file_sha(root / "metadata.tar.gz")[0], "Completion totals or audit binding differs")
    if completion["historical_full_state_readback"] is not None:
        need(completion["saved_states_freshly_hashed_today"] == 0 and
             completion["saved_state_bytes_freshly_hashed_today"] == 0 and
             all(s["current_fresh_sha256_check"] is False for s in inventory) and
             historical_state_audit(members, bindings, inventory) == completion["historical_full_state_readback"],
             "Historical/current state-audit boundary differs")
    else:
        need(completion["saved_states_freshly_hashed_today"] == 9024 and
             completion["saved_state_bytes_freshly_hashed_today"] == sum(s["state_bytes"] for s in inventory) and
             all(s["current_fresh_sha256_check"] is True for s in inventory), "Fresh full-state audit scope differs")
    if check_local_states:
        for row in inventory:
            path = Path(row["retained_local_path"])
            need(path.is_file() and not path.is_symlink(), "Missing or unsafe retained local state")
            stat = path.stat()
            need((stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_ino) ==
                 (row["state_bytes"], row["state_mtime_ns"], row["state_ctime_ns"], row["state_inode"]),
                 "Retained state stat changed since publication audit")
    print(json.dumps(dict(status="verified", totals=totals(receipts), metadata_members=len(members),
                         recorded_saved_state_hashes=len(inventory), fresh_raw_state_check=False,
                         current_local_state_inventory_verified=check_local_states), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", action="store_true")
    parser.add_argument("--runs-root", type=Path)
    parser.add_argument("--published-tail-manifest", type=Path)
    parser.add_argument("--historical-state-attestation", type=Path)
    parser.add_argument("--published-tail-snapshot", type=Path)
    parser.add_argument("--check-local-states", action="store_true",
                        help="Check inventoried local file presence/size/stat metadata; does not rehash raw states")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    if args.build:
        need(args.runs_root is not None and args.published_tail_manifest is not None, "Build requires exact original artifacts")
        build(root, args.runs_root, args.published_tail_manifest, args.historical_state_attestation,
              args.published_tail_snapshot)
    else:
        verify(root, args.check_local_states)
