#!/usr/bin/env python3
"""Build or independently verify the compact H1 half-rate evidence publication.

Python 3.11 standard library only. Does not decode, modify a run, or delete data.
Full receiver states are deliberately not included or freshly rehashed by default.
"""
import argparse
import csv
import gzip
import hashlib
import io
import json
import pathlib
import tarfile
import tomllib
from collections import defaultdict
from datetime import datetime, timezone
from functools import lru_cache

POPULATION = "75b454e4666105d0fff69144d861752b0090ec218f8edc3614adc1dbcfaf4159"
GRAPH = "a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
PILOTS = {"p025": 4834, "p05": 4574, "p15": 3554}
RUNS = {
    "daria-prefix": ("DARIA s2-log", 1, 188, "38c603c3a94836f7446ac4a41357ab7dc42a937620de864ff5cc997a9b55b3f8", "6840bb2a8076d50f799940da3f5107b42b555b0c"),
    "daria-tail": ("DARIA s2-log", 189, 9024, "08bc1aa67dce9a29055a446bf1da819533b22e60e128cf2748e59ec6d6a7ffa7", "6840bb2a8076d50f799940da3f5107b42b555b0c"),
    "iris": ("IRIS-BP", 1, 9024, "6e78d7fe3ab1f3e95413b99fc29a05ea55632fdfa6b289d2d97d53dd07ec8fd1", "4605e5f283b317c1ab4cb9000f0466257a290995"),
}
FIVE = tuple(x + "_sha256" for x in ("payload", "transmitted", "replayed", "noise", "received"))
PHYSICAL = FIVE + ("capture_sha256", "graph_sha256", "case_id", "pilot_id", "configuration", "capture", "hydrophone", "frame", "snapshot", "snr_db", "payload_bits", "payload_seed", "noise_seed", "noise_power", "reference_power")
NATIVE = {"anchor_weight": 4.0, "bp_iterations": 8, "channel_damping": 0.5, "channel_step_size": 0.2, "channel_steps": 8, "data_weight_caps": [0.25, 0.5, 1.0], "feedback_updates": 3, "folds": 3, "ici_half_width": 1, "maximum_backtracks": 16, "posterior_clip": 20.0, "smoothness_weight": 0.2}
COORDINATE = {"beta": 0.8, "channel_anchor_weight": 4.0, "channel_smoothness_weight": 0.2, "expected_variance_weight": 1.0, "rho": 3.0}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def integer(value, low=0, high=None):
    return type(value) is int and value >= low and (high is None or value <= high)


def digest(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value)


@lru_cache(maxsize=1)
def expected_ids():
    return [f"{p}-snr{s:02d}-red{c}-h1-f{f:02d}" for p in PILOTS for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def decode(data):
    return tomllib.loads(data.decode("utf-8"))


def source_is_text(data):
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return "\x00" not in text


def safe_file(root, relative):
    path = root / relative
    need(not pathlib.PurePosixPath(relative).is_absolute() and ".." not in pathlib.PurePosixPath(relative).parts, "Unsafe relative path")
    need(path.resolve().is_relative_to(root.resolve()) and not path.is_symlink() and path.is_file(), f"Missing or unsafe file: {path}")
    return path


def validate_receipt(r, marker, raw, alias, run, summary):
    receiver, first, last, run_sha, commit = RUNS[alias]
    i = r.get("population_case_index")
    need(integer(i, first, last), f"Wrong case index: {alias}")
    cid = expected_ids()[i - 1]
    need(r.get("case_id") == cid == marker.get("case_id"), "Case id/index disagreement")
    for obj in (r, marker):
        need(obj.get("run_sha256") == run_sha, "Wrong original run binding")
        need(obj.get("state_sha256") == r.get("state_sha256"), "State marker binding differs")
        need(obj.get("population_case_index") == i, "Marker case index differs")
    need(r.get("source_commit") == commit and r.get("attempt_id") == run["attempt_id"], "Source or attempt mismatch")
    need(all(digest(r.get(k)) for k in ("state_sha256", "word_sha256", "input_sha256")), "Malformed saved-state/word/input digest")
    need(r.get("state_path") == "states/" + cid + (".jls.gz" if receiver == "IRIS-BP" else ".jls"), "Saved-state path differs")
    need(marker.get("receipt_sha256") == sha(raw) == summary["case_receipt_sha256"].get(cid), "Receipt hash disagreement")
    need(r.get("status") == "complete" and r.get("numerical_status") == "passed", "Incomplete numerical result")
    need(r.get("rate") == "1/2" and r.get("state_persisted_before_payload_scoring") is True, "Scoring order or rate differs")
    need(integer(r.get("syndrome")) and all(type(r.get(k)) is bool for k in ("crc_valid", "known_bits_valid", "strict_accepted", "false_accept")), "Malformed acceptance fields")
    need(r.get("strict_accepted") is (r.get("crc_valid") is True and r.get("known_bits_valid") is True and r.get("syndrome") == 0), "Strict acceptance differs")
    need(integer(r.get("payload_errors")) and integer(r.get("payload_bits"), 1) and r["payload_errors"] <= r["payload_bits"], "Invalid payload counts")
    need(r.get("false_accept") is (r["strict_accepted"] and r["payload_errors"] > 0), "False-accept classification differs")
    ident = r["input_identity"]
    need(ident.get("case_id") == cid and ident.get("hydrophone") == 1 and ident.get("graph_sha256") == GRAPH, "Input identity scope differs")
    need(ident.get("payload_bits") == r["payload_bits"] == PILOTS[ident["pilot_id"]], "Payload denominator differs")
    for key in FIVE:
        need(digest(ident.get(key)), "Missing physical hash")
    conf = r["configuration"]
    if receiver == "DARIA s2-log":
        need(r.get("iterations_run") == 50 and conf.get("iterations") == 50 and conf.get("early_stop_on_accepted") is False, "DARIA schedule differs")
        need(conf.get("formula") == "2log1p(E/2)" and conf.get("weight_formula") == "2/(2+E)" and conf.get("fit_scale") == 1.0 and conf.get("fixed_derivative_matching_constant") == 2.0, "DARIA loss differs")
        need(conf.get("coordinate") == COORDINATE and conf.get("channel_kkt_tolerance") == 1e-10 and conf.get("nonincrease_tolerance") == 1e-10, "DARIA solver configuration differs")
        pins = {v["sha256"] for v in run["sources"].values()}
        need(all(ident.get(k) in pins for k in ("runtime_configuration_sha256", "reference_configuration_sha256", "effective_configuration_proof_sha256")), "Configuration proof is not source-bound")
    else:
        need(conf.get("N") == 1024 and conf.get("code_n") == 10200 and conf.get("code_k") == 5100 and conf.get("baseline_likelihood") == "legacy" and conf.get("native_strict_early_stopping") is True, "IRIS geometry/likelihood differs")
        need(conf.get("native_parameters") == NATIVE == run["native_parameters"], "IRIS native parameters differ")
        source_pins = {v["sha256"] for v in run["sources"].values()}
        need(conf.get("source_sha256") == "99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b" and conf["source_sha256"] in source_pins, "IRIS native source differs")
        need(all(digest in source_pins for group in conf["source_pin_inventory"].values() for digest in group.values()), "IRIS helper/native inventory is not source-bound")
        need(integer(r.get("decoder_calls"), 1, 4) and r.get("feedback_updates") == r["decoder_calls"] - 1, "IRIS feedback schedule differs")
        need(integer(r.get("iterations_run"), 1, 8 * r["decoder_calls"]), "IRIS BP count differs")
        need(integer(r.get("selected_round"), 0, r["feedback_updates"]), "IRIS selected round differs")
        need(r.get("state_lossless_readback_verified") is True and r.get("canonical_five_hashes_agree") is True, "IRIS recorded readback/identity gate failed")
        need(r.get("first_case_native_gate") is (cid == f"{ident['pilot_id']}-snr00-red1-h1-f01") and r.get("reference_sha256") == "e72091bde10e7db415c95a3ae3073a7e21a803d250bc9fb018ea7fb7bc85a71b", "IRIS first-case gate or reference binding differs")
        ref = r["reference_identity"]
        need(all(ident[k] == ref[k] for k in FIVE + ("payload_bits", "payload_seed", "noise_seed", "snapshot")), "IRIS canonical input binding differs")
    return cid


def summarize(rows):
    return {"cases": len(rows), "payload_errors": sum(r["payload_errors"] for r in rows), "payload_bits": sum(r["payload_bits"] for r in rows), "strict_successes": sum(r["strict_accepted"] for r in rows), "false_accepts": sum(r["false_accept"] for r in rows), "exact_payloads": sum(r["payload_errors"] == 0 for r in rows)}


def audit(files, omitted):
    ids = expected_ids()
    receiver_rows = defaultdict(dict)
    report = {"schema_version": 1, "N": 1024, "rate": "1/2", "hydrophone": 1, "status": "complete_compact_records_verified", "canonical_population_sha256": POPULATION, "physical_input_identity": "five physical array hashes plus capture, graph, coordinates, seeds and powers agree for all 9024 cases", "full_states": "Not archived; no fresh full-state byte hash or deserialization in this publication audit", "runs": {}}
    for alias, (receiver, first, last, run_sha, commit) in RUNS.items():
        prefix = alias + "/"
        run = decode(files[prefix + "run.toml"])
        summary = decode(files[prefix + "summary.toml"])
        completion = decode(files[prefix + "completion.toml"])
        need(sha(files[prefix + "run.toml"]) == run_sha and run["source_commit"] == commit, "Frozen run changed")
        need(run["canonical_population_sha256"] == POPULATION and run["rate"] == "1/2" and run["hydrophone"] == 1 and run["case_start"] == first and run["case_end"] == last, "Run geometry/population mismatch")
        need(run["numerical_threads"] == 1 and run["julia_version"] == "1.12.6", "Frozen numerical environment differs")
        expected = set(ids[first - 1:last])
        for obj in (summary, completion):
            need(obj["run_sha256"] == run_sha and obj["status"] == "complete" and obj["completed_cases"] == obj["total_cases"] == len(expected), "Terminal count mismatch")
            need(obj["source_commit"] == commit and obj["attempt_id"] == run["attempt_id"] and obj["canonical_population_sha256"] == POPULATION and obj["rate"] == "1/2" and obj["hydrophone"] == 1 and obj["case_start"] == first and obj["case_end"] == last, "Terminal source/scope binding differs")
        need(completion["summary_sha256"] == sha(files[prefix + "summary.toml"]), "Terminal summary digest mismatch")
        need(set(summary["case_receipt_sha256"]) == expected, "Summary population coverage differs")
        need({pathlib.PurePosixPath(k).stem for k in files if k.startswith(prefix + "cases/")} == expected, "Receipt inventory differs")
        need({pathlib.PurePosixPath(k).stem for k in files if k.startswith(prefix + "case_completion/")} == expected, "Marker inventory differs")
        for logical, item in run["sources"].items():
            name = prefix + item["snapshot"]
            if name in omitted:
                need(omitted[name]["sha256"] == item["sha256"], "Excluded binary source pin differs")
            else:
                need(sha(files[name]) == item["sha256"] and source_is_text(files[name]), "Source snapshot hash/content differs")
        if receiver == "DARIA s2-log":
            wrapper = "h1-wrapper" if alias == "daria-prefix" else "h1-tail"
            preflight = run["sources"][wrapper + "/preflight/preflight.toml"]
            gate = decode(files[prefix + preflight["snapshot"]])
            need(gate["status"] == "passed" and gate["full_scientific_raw_equal"] is True and gate["iterations_per_arm"] == 50 and gate["payload_scoring_calls"] == 0 and gate["not_a_timing_measurement"] is True, "DARIA original/tuned preflight failed")
            for filename, digest in gate["states"].items():
                need(run["sources"][wrapper + "/preflight/" + filename]["sha256"] == digest, "DARIA preflight state binding differs")
            proof_item = run["sources"][wrapper + "/effective-configuration-proof"]
            proof = decode(files[prefix + proof_item["snapshot"]])
            need(proof["status"] == "passed", "Effective configuration proof failed")
            proof_rows = proof.get("configurations", {"p025": proof})
            for pilot, proof_row in proof_rows.items():
                need(proof_row["effective_parameters_equal"] is True and proof_row["constructor_options_equal"] is True, "Effective modem/configuration differs")
                need(sha(proof_row["reference_raw_toml"].encode()) == proof_row["reference_configuration_sha256"] and sha(proof_row["runtime_raw_toml"].encode()) == proof_row["runtime_configuration_sha256"], "Effective configuration raw text digest differs")
                for key in ("reference_raw_toml", "runtime_raw_toml"):
                    config = tomllib.loads(proof_row[key])
                    modem = config["modem"]
                    need(modem["nc"] == 1024 and modem["ldpc_n"] == 10200 and modem["ldpc_k"] == 5100 and modem["frame_crc_bits"] == 16 and modem["pilot_placement"] == "before_encoding" and config["campaign"]["payload_bits"] == PILOTS[pilot], "Pinned configuration geometry differs")
        rows = []
        canonical = None
        if receiver == "IRIS-BP":
            item = run["sources"]["reference/index"]
            need(item["sha256"] == "e72091bde10e7db415c95a3ae3073a7e21a803d250bc9fb018ea7fb7bc85a71b", "Canonical reference source differs")
            canonical = decode(files[prefix + item["snapshot"]])
            metadata = canonical["metadata"]
            need(metadata["N"] == 1024 and metadata["rate"] == "1/2" and metadata["hydrophone"] == 1 and metadata["reference_case_count"] == 9024 and set(canonical["cases"]) == set(ids), "Canonical reference population differs")
        for cid in ids[first - 1:last]:
            raw = files[prefix + "cases/" + cid + ".toml"]
            r = decode(raw)
            validate_receipt(r, decode(files[prefix + "case_completion/" + cid + ".toml"]), raw, alias, run, summary)
            if canonical:
                need(all(r["input_identity"][k] == canonical["cases"][cid][k] for k in FIVE + ("payload_bits", "payload_seed", "noise_seed", "snapshot")), "Physical receipt differs from frozen canonical reference")
            need(cid not in receiver_rows[receiver], "Duplicate receiver case")
            receiver_rows[receiver][cid] = r
            rows.append(r)
        totals = summarize(rows)
        need(totals == summary["totals"], "Recomputed summary differs")
        report["runs"][alias] = {"receiver": receiver, "source_commit": commit, "run_sha256": run_sha, "case_start": first, "case_end": last, "sources": len(run["sources"]), **totals}
    need(all(set(r) == set(ids) for r in receiver_rows.values()), "Incomplete merged receiver population")
    for cid in ids:
        a, b = [receiver_rows[k][cid]["input_identity"] for k in ("DARIA s2-log", "IRIS-BP")]
        need(all(a[k] == b[k] for k in PHYSICAL), f"DARIA/IRIS physical input mismatch: {cid}")
    report["receivers"] = {name: summarize(list(rows.values())) for name, rows in receiver_rows.items()}
    for pilot in PILOTS:
        gate = decode(files["iris/validation/" + pilot + ".toml"])
        need(gate["status"] == "passed" and all(gate.get(k) is True for k in ("bp_scratch_exact", "full_raw_exact", "input_unchanged", "outside_population_timing")) and gate["payload_scoring_calls"] == 0, "IRIS native gate failed")
        need(gate["run_sha256"] == RUNS["iris"][3] and gate["source_commit"] == RUNS["iris"][4], "IRIS native gate binding differs")
        need(gate["case_id"] == f"{pilot}-snr00-red1-h1-f01", "IRIS native gate coordinates differ")
    report["iris_native_gates"] = "Three recorded per-pilot exact native gates; gate state byte hashes freshly checked locally, states not archived"
    return report, receiver_rows


def csv_bytes(rows):
    output = io.StringIO(newline="")
    writer = csv.DictWriter(output, fieldnames=list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return output.getvalue().encode()


def derived_csvs(receiver_rows):
    cases, groups = [], defaultdict(list)
    for receiver, by_id in receiver_rows.items():
        for cid in expected_ids():
            r = by_id[cid]
            ident = r["input_identity"]
            row = {"receiver": receiver, "case_id": cid, "population_case_index": r["population_case_index"], "pilot_id": ident["pilot_id"], "capture": ident["capture"], "snr_db": ident["snr_db"], "frame": ident["frame"], "payload_errors": r["payload_errors"], "payload_bits": r["payload_bits"], "strict_accepted": r["strict_accepted"], "false_accept": r["false_accept"], "crc_valid": r["crc_valid"], "known_bits_valid": r["known_bits_valid"], "syndrome": r["syndrome"], "iterations_run": r["iterations_run"], "decoder_calls": r.get("decoder_calls", ""), "selected_round": r.get("selected_round", ""), "source_commit": r["source_commit"], "run_sha256": r["run_sha256"], "state_sha256_recorded": r["state_sha256"], **{k: ident[k] for k in FIVE}}
            cases.append(row)
            groups[(receiver, ident["pilot_id"], ident["snr_db"])].append(r)
    curves = []
    for (receiver, pilot, snr), rows in sorted(groups.items()):
        total = summarize(rows)
        need(total["cases"] == 188, "Incomplete SNR point")
        curves.append({"receiver": receiver, "pilot_id": pilot, "hydrophone": 1, "N": 1024, "rate": "1/2", "snr_db": snr, **total, "ber": total["payload_errors"] / total["payload_bits"]})
    return {"cases.csv": csv_bytes(cases), "ber.csv": csv_bytes(curves)}


def build(args):
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    need(not (output / "evidence.tar.gz").exists(), "Refusing to overwrite an evidence archive")
    files, omitted, states = {}, {}, []
    for alias in RUNS:
        root = getattr(args, alias.replace("-", "_")).resolve()
        run = decode(safe_file(root, "run.toml").read_bytes())
        relative_paths = ["run.toml", "summary.toml", "completion.toml", "progress.toml"]
        relative_paths.extend(str(p.relative_to(root)) for d in ("cases", "case_completion") for p in sorted((root / d).iterdir()))
        for relative in relative_paths:
            files[alias + "/" + relative] = safe_file(root, relative).read_bytes()
        for logical, item in run["sources"].items():
            data = safe_file(root, item["snapshot"]).read_bytes()
            need(sha(data) == item["sha256"], "Local frozen source snapshot changed")
            name = alias + "/" + item["snapshot"]
            if source_is_text(data):
                files[name] = data
            else:
                omitted[name] = {"sha256": sha(data), "bytes": len(data), "reason": "Binary source, reference archive, parity matrix or preflight state retained locally; no binary arrays or states in compact publication"}
        expected_states = set()
        for path in sorted((root / "cases").iterdir()):
            r = decode(files[alias + "/cases/" + path.name])
            state = safe_file(root, r["state_path"])
            size = state.stat().st_size
            need(size > 0 and ("state_bytes" not in r or r["state_bytes"] == size), "Local saved-state size differs")
            states.append({"run_alias": alias, "case_id": r["case_id"], "state_path": r["state_path"], "bytes_observed": size, "sha256_recorded_not_freshly_rehashed": r["state_sha256"]})
            expected_states.add(r["state_path"])
        need({str(p.relative_to(root)) for p in (root / "states").iterdir()} == expected_states, "Orphan or missing state inventory")
        if alias == "iris":
            for pilot in PILOTS:
                relative = "validation/" + pilot + ".toml"
                data = safe_file(root, relative).read_bytes()
                gate = decode(data)
                need(sha(safe_file(root, gate["state_path"]).read_bytes()) == gate["state_sha256"], "IRIS native gate state bytes differ")
                files[alias + "/" + relative] = data
    report, rows = audit(files, omitted)
    report["local_saved_state_presence_and_size"] = {"states": len(states), "bytes": sum(s["bytes_observed"] for s in states), "fresh_hashes": False, "fresh_deserialization": False, "original_iris_lossless_readback_attestations": 9024}
    generated = derived_csvs(rows)
    generated["state-inventory.csv"] = csv_bytes(states)
    manifest = {"schema_version": 1, "files": {name: {"sha256": sha(data), "bytes": len(data)} for name, data in sorted(files.items())}, "omitted_binary_source_objects": omitted, "generated": {name: {"sha256": sha(data), "bytes": len(data)} for name, data in generated.items()}}
    for name, data in generated.items():
        (output / name).write_bytes(data)
    (output / "summary.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    with (output / "evidence.tar.gz").open("xb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0, filename="", compresslevel=6) as gz:
            with tarfile.open(fileobj=gz, mode="w|", format=tarfile.PAX_FORMAT) as archive:
                for name, data in sorted(files.items()):
                    info = tarfile.TarInfo(name)
                    info.size, info.mode, info.mtime = len(data), 0o644, 0
                    archive.addfile(info, io.BytesIO(data))
    return verify(output)


def verify(root):
    manifest = json.loads((root / "manifest.json").read_text())
    files = {}
    with tarfile.open(root / "evidence.tar.gz", "r:gz") as archive:
        for item in archive:
            path = pathlib.PurePosixPath(item.name)
            need(item.isfile() and not path.is_absolute() and ".." not in path.parts and item.name not in files and 0 <= item.size <= 32_000_000 and item.name in manifest["files"] and len(files) < 50_000, "Unsafe, duplicate or unregistered archive member")
            data = archive.extractfile(item).read()
            need(manifest["files"][item.name] == {"sha256": sha(data), "bytes": len(data)}, "Archive member digest differs")
            files[item.name] = data
    need(set(files) == set(manifest["files"]), "Archive member missing")
    report, rows = audit(files, manifest["omitted_binary_source_objects"])
    for name, data in derived_csvs(rows).items():
        need((root / name).read_bytes() == data, "Derived CSV differs")
    for name, item in manifest["generated"].items():
        data = (root / name).read_bytes()
        need(item == {"sha256": sha(data), "bytes": len(data)}, "Generated file hash differs")
    published = json.loads((root / "summary.json").read_text())
    need(all(published[k] == v for k, v in report.items()), "Published compact audit summary differs")
    archive = root / "evidence.tar.gz"
    return {"status": "passed", "archive_sha256": sha(archive.read_bytes()), "archive_bytes": archive.stat().st_size, "archive_members": len(files), "receivers": report["receivers"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    p = sub.add_parser("build")
    for alias in RUNS:
        p.add_argument("--" + alias, type=pathlib.Path, required=True)
    p.add_argument("--output", type=pathlib.Path, required=True)
    p = sub.add_parser("verify")
    p.add_argument("directory", type=pathlib.Path)
    p.add_argument("--proof", type=pathlib.Path, help="Write a new timestamped metadata-verification proof")
    args = parser.parse_args()
    result = build(args) if args.action == "build" else verify(args.directory.resolve())
    if args.action == "verify" and args.proof:
        result["verified_at_utc"] = datetime.now(timezone.utc).isoformat()
        result["verifier_sha256"] = sha(pathlib.Path(__file__).read_bytes())
        result["metadata_hashes"] = {name: sha((args.directory / name).read_bytes()) for name in ("manifest.json", "summary.json", "cases.csv", "ber.csv", "state-inventory.csv")}
        result["verification_scope"] = "Compact archive, source text/configuration snapshots, receipt/marker bindings and derived CSVs; not a fresh full-state or physical-array audit"
        with args.proof.open("x") as proof:
            proof.write(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
