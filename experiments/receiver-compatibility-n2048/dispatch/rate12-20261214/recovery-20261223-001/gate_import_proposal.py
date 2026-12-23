"""Propose an origin-specific H3 p05 gate mapping; never finalize a campaign.

Only the two pinned public metadata archives are read. No receiver, Julia,
input producer, saved-state deserializer, or campaign controller is invoked.
The proposal leaves the old gate bound to its original run and source.
"""
import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import tarfile
import tomllib

BASE = "904efccc1837f2e32aa4b6a13ca6e101b906438c"
PREFIX = "experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/"
OLD_PATH = PREFIX + "partial-20261215-005/partial-results.tar.gz"
CURRENT_PATH = PREFIX + "partial-20261217-001/partial-results.tar.gz"
OLD_ARCHIVE = (5468743, "478b0e422bb83d5bdc96433a855b7c1cbde063b742ba523b46c5f0d40b1977b0")
CURRENT_ARCHIVE = (11937278, "b35b2643eb3312c5571bce37a9e223b0bdfeba70d9cad770cf9ac220f99657a5")
OLD_REG = "fdc3265c14bbda95fdfa4fd5efa40672d2bd824944c9457c2633a12d062f12a4"
CURRENT_REG = "75c008e772a1e054b1a60e9344c0ce326f669eb9ece4ee1dee00aba10524245d"
OLD_RUN = "c9e91a315bb551ba7eaae06bc12f602a13d6b6671f604d4a36b2da9af89545fc"
CURRENT_RUN = "aca92d7f55884b3d0c8a652896856f9ab7d6cfe3c7c88ee61287f3c3bd88731a"
OLD_SOURCE = "6bf9fef090bb9831b7eab712056aa713afc8e7fa"
CURRENT_SOURCE = "b813e6874c4ab8db6d73f051e0890eb18eee51e8"
GATE_REPORT = "1fba155d7f91b608f1fe68361ae91506536ba86bca6ea6638e5467363183d8f3"
GATE_STATE = "1bd1f18d24ff2077a7fefcc332764fecf1ab0070faf699605633a5034860234e"
GATE_CASE = "p05-snr00-red1-h3-f01"
GRAPH = "8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39"
CONFIG = {"p025": "2e35fc85c42a862bb01a188399259636170da0c1a91306b4be9d74a8a45f8153",
          "p05": "f1cda1796544e866a73bad486f31cd9e84fd2657ee48f857e6349a9ae5c6e948",
          "p15": "ad765479f4e22ce43ddd718b79568266de938046a69ca7fd824c34323023157b"}
BITS = {"p025": 5804, "p05": 5492, "p15": 4268}
FIVE = ("payload", "transmitted", "replayed", "noise", "received")
POPULATION = [(f"{p}-snr{s:02d}-red{c}-h3-f{f:02d}", p, c, s, f)
              for p in BITS for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]
ID_PREFIX = "results/daria/"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def encoded(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n").encode()


def parse(raw):
    return tomllib.loads(raw.decode("utf-8"))


def valid_sha(value):
    return isinstance(value, str) and re.fullmatch("[a-f0-9]{64}", value) is not None


def archive_files(raw, expected):
    require((len(raw), sha(raw)) == expected, "Pinned metadata archive bytes differ")
    files = {}; total = 0
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as archive:
        for member in archive:
            path = PurePosixPath(member.name)
            require(member.isfile() and not path.is_absolute() and ".." not in path.parts
                    and "\\" not in member.name and path.parts[0] == "results",
                    "Unsafe metadata archive member")
            require(member.name not in files and member.size <= 8 * 1024**2,
                    "Duplicate or oversized metadata member")
            total += member.size
            require(total <= 512 * 1024**2, "Metadata archive exceeds bounded scope")
            files[member.name] = archive.extractfile(member).read()
    return files


def pinned_record(files, path, expected_sha):
    raw = files[path]
    require(sha(raw) == expected_sha, "Unregistered record bytes: " + path)
    return parse(raw)


def sources(registration, count):
    records = registration["sources"]
    require(len(records) == count, "Registered source closure count differs")
    require(set(records) == {f"{i:04d}" for i in range(count)}, "Registered source keys differ")
    require(all(set(row) == {"path", "snapshot", "sha256"} and valid_sha(row["sha256"])
                and row["path"] and row["snapshot"] for row in records.values()),
            "Unregistered source record")
    paths = [row["path"] for row in records.values()]
    require(len(set(paths)) == len(paths), "Duplicate registered source path")
    return records


def receipt(files, expected, index, run, source, registration):
    identifier, pilot, capture, snr, frame = expected
    raw = files[ID_PREFIX + "cases/" + identifier + ".toml"]
    marker_raw = files[ID_PREFIX + "case_completion/" + identifier + ".toml"]
    row, marker = parse(raw), parse(marker_raw)
    require((row["case_id"], row["population_case_index"], row["receiver"], row["N"], row["rate"],
             row["hydrophone"], row["status"], row["run_sha256"], row["source_commit"]) ==
            (identifier, index, "daria", 2048, "1/2", 3, "complete", run, source),
            "Foreign receipt or unregistered source")
    require(type(row["population_case_index"]) is int and row["state_lossless_readback_verified"] is True
            and row["state_persisted_before_payload_scoring"] is True
            and row["numerical_status"] == "passed", "Original case integrity gate missing")
    require(row["state_path"] == "states/" + identifier + ".jls.gz"
            and valid_sha(row["state_sha256"]) and type(row["state_bytes"]) is int and row["state_bytes"] > 0,
            "Invalid compressed-state binding")
    require(marker["case_id"] == identifier and marker["run_sha256"] == run
            and marker["receipt_sha256"] == sha(raw) and marker["state_sha256"] == row["state_sha256"],
            "Receipt or marker hash differs")
    require(type(row["payload_bits"]) is int and row["payload_bits"] == BITS[pilot]
            and type(row["payload_errors"]) is int and 0 <= row["payload_errors"] <= row["payload_bits"],
            "Invalid payload error count or denominator")
    require(all(type(row[k]) is bool for k in ("crc_valid", "known_bits_valid", "strict_accepted", "false_accept"))
            and type(row["syndrome"]) is int and row["syndrome"] >= 0, "Invalid acceptance metadata")
    accepted = row["crc_valid"] and row["known_bits_valid"] and row["syndrome"] == 0
    require(row["strict_accepted"] == accepted
            and row["false_accept"] == (accepted and row["payload_errors"] > 0), "Acceptance reporting differs")
    identity = row["input_identity"]
    require((identity["case_id"], identity["pilot_id"], identity["capture"], identity["snr_db"],
             identity["frame"], identity["hydrophone"], identity["payload_bits"]) ==
            (identifier, pilot, capture, snr, frame, 3, BITS[pilot]), "Physical case coordinates differ")
    require(identity["configuration"] == "n2048-r05-" + pilot
            and identity["configuration_sha256"] == CONFIG[pilot] and identity["graph_sha256"] == GRAPH
            and identity["completion_sha256"] == registration["inputs"]["completion_sha256"]
            and identity["reference_match"] is True, "Canonical physical fixture registration differs")
    require(identity["payload_seed"] == 4 + 100000 * capture + frame
            and identity["noise_seed"] == 10000000 + 100000 * capture + 3000 + frame + 4,
            "Physical case seed differs")
    require(all(valid_sha(identity[key + "_sha256"]) for key in FIVE)
            and valid_sha(identity["canonical_case_metadata_sha256"]), "Physical fixture hashes missing")
    configuration = row["configuration"]
    require(configuration["formula"] == "2log1p(E/2)" and configuration["weight_formula"] == "2/(2+E)"
            and configuration["iterations"] == 50 and configuration["early_stop_on_accepted"] is False
            and configuration["channel_kkt_tolerance"] == 1.0e-10,
            "DARIA objective, schedule or numerical gate differs")
    return row, sha(raw), sha(marker_raw)


def check_gate(gate, gate_receipt):
    require(gate["run_sha256"] == OLD_RUN and gate["receiver"] == "daria"
            and gate["status"] == "passed" and gate["case_id"] == GATE_CASE,
            "Missing or foreign original p05 gate")
    require(gate["state_path"] == "validation/p05.jls.gz" and gate["state_sha256"] == GATE_STATE
            and all(gate[key] is True for key in ("full_raw_exact", "bp_scratch_exact", "input_unchanged")),
            "Original p05 native gate evidence differs")
    require(gate_receipt["first_pilot_native_gate"] is True
            and gate_receipt["case_id"] == gate["case_id"]
            and gate_receipt["input_identity"]["case_id"] == GATE_CASE,
            "Original gate is not bound to its registered physical case receipt")


def build_proposal(original, current):
    old = pinned_record(original, "results/registration.toml", OLD_REG)
    new = pinned_record(current, "results/registration.toml", CURRENT_REG)
    old_run = pinned_record(original, ID_PREFIX + "run.toml", OLD_RUN)
    new_run = pinned_record(current, ID_PREFIX + "run.toml", CURRENT_RUN)
    for reg, run, source, reg_sha in ((old, old_run, OLD_SOURCE, OLD_REG),
                                     (new, new_run, CURRENT_SOURCE, CURRENT_REG)):
        require((reg["N"], reg["rate"], reg["hydrophone"], reg["cases"], reg["source_commit"]) ==
                (2048, "1/2", 3, 9024, source), "Foreign registration")
        require((run["receiver"], run["source_commit"], run["registration_sha256"], run["N"],
                 run["rate"], run["hydrophone"], run["population_cases"]) ==
                ("daria", source, reg_sha, 2048, "1/2", 3, 9024), "Foreign registered run")
        require(run["input_pins"] == reg["inputs"]
                and run["case_ids"] == [item[0] for item in POPULATION], "Run physical registry differs")
    require(old["inputs"] == new["inputs"], "Origin and current physical input registrations differ")
    require(new["legacy_import"] == dict(source_commit=OLD_SOURCE, run_sha256=OLD_RUN,
                                        receiver="daria", completed_cases=7148),
            "Original run is not the registered import origin")
    old_sources, new_sources = sources(old, 5608), sources(new, 629)
    old_paths = {row["path"]: row["sha256"] for row in old_sources.values()}
    new_paths = {row["path"]: row["sha256"] for row in new_sources.values()}
    common = old_paths.keys() & new_paths.keys()
    require(len(common) == 197 and all(old_paths[p] == new_paths[p] for p in common),
            "Shared registered source bytes differ")
    expected_old = {item[0] + ".toml" for item in POPULATION[:7148]}
    expected_new = {item[0] + ".toml" for item in POPULATION}
    for files, expected in ((original, expected_old), (current, expected_new)):
        for directory in ("cases/", "case_completion/"):
            prefix = ID_PREFIX + directory
            require({name[len(prefix):] for name in files if name.startswith(prefix)} == expected,
                    "Missing, extra or nonimported case receipt/marker")
    gate_path = ID_PREFIX + "validation/p05.toml"
    require(gate_path in original, "Original p05 gate report missing")
    gate = parse(original[gate_path])
    require(sha(original[gate_path]) == GATE_REPORT, "Original p05 report bytes differ")
    rows = {}; current_rows = {}; mapping = []
    for index, expected in enumerate(POPULATION, 1):
        now, now_sha, now_marker = receipt(current, expected, index, CURRENT_RUN, CURRENT_SOURCE, new)
        current_rows[expected[0]] = now
        if index > 7148:
            continue
        before, before_sha, before_marker = receipt(original, expected, index, OLD_RUN, OLD_SOURCE, old)
        rows[expected[0]] = before
        left = {key: value for key, value in before.items() if key not in ("source_commit", "run_sha256")}
        right = {key: value for key, value in now.items() if key not in ("source_commit", "run_sha256")}
        require(left == right, "Imported scientific record differs: " + expected[0])
        mapping.append(dict(case_id=expected[0], population_case_index=index, pilot_id=expected[1],
            origin_source_commit=OLD_SOURCE, origin_run_sha256=OLD_RUN,
            origin_receipt_sha256=before_sha, origin_marker_sha256=before_marker,
            current_source_commit=CURRENT_SOURCE, current_run_sha256=CURRENT_RUN,
            current_receipt_sha256=now_sha, current_marker_sha256=now_marker,
            state_sha256=now["state_sha256"], state_bytes=now["state_bytes"],
            configuration_sha256=now["input_identity"]["configuration_sha256"],
            canonical_case_metadata_sha256=now["input_identity"]["canonical_case_metadata_sha256"],
            graph_sha256=GRAPH, word_sha256=now["word_sha256"],
            physical_sha256={key: now["input_identity"][key + "_sha256"] for key in FIVE}))
    check_gate(gate, rows[GATE_CASE])
    p05 = {item[0] for item in POPULATION if item[1] == "p05"}
    mapped_p05 = {row["case_id"] for row in mapping if row["pilot_id"] == "p05"}
    require(mapped_p05 == p05 and len(p05) == 3008, "Unmapped or newly executed current p05 case")
    require(gate_path not in current, "Unexpected current-run p05 gate: review its independent origin")
    proposal = dict(status="origin_gate_import_proposal_metadata_verified_not_finalized",
        base_commit=BASE, configuration=dict(N=2048, rate="1/2", hydrophone=3, receiver="daria"),
        metadata_archives=dict(original=dict(path=OLD_PATH, bytes=OLD_ARCHIVE[0], sha256=OLD_ARCHIVE[1]),
            current=dict(path=CURRENT_PATH, bytes=CURRENT_ARCHIVE[0], sha256=CURRENT_ARCHIVE[1])),
        original_registration_sha256=OLD_REG, current_registration_sha256=CURRENT_REG,
        original_run_sha256=OLD_RUN, current_run_sha256=CURRENT_RUN,
        original_source_commit=OLD_SOURCE, current_source_commit=CURRENT_SOURCE,
        original_source_records=5608, current_source_records=629,
        original_source_registration_records_sha256=sha(encoded(old_sources)),
        current_source_registration_records_sha256=sha(encoded(new_sources)),
        registered_source_paths_shared_with_identical_hashes=len(common),
        canonical_input_registration=old["inputs"],
        exact_import_cases=7148, current_cases=9024, current_cases_not_mapped_as_imports=1876,
        exact_import_cases_by_pilot={pilot: sum(row["pilot_id"] == pilot for row in mapping) for pilot in BITS},
        p05_cases=3008, exact_import_p05_cases=3008, new_or_unmapped_p05_cases=0,
        permitted_receipt_binding_changes=["source_commit", "run_sha256"],
        gate=dict(origin="original_run_only", current_native_equivalence_claimed=False,
            case_id=GATE_CASE, run_sha256=OLD_RUN, source_commit=OLD_SOURCE,
            report_archive_member=gate_path, report_sha256=GATE_REPORT,
            state_path="validation/p05.jls.gz", state_sha256=GATE_STATE,
            origin_receipt_sha256=sha(original[ID_PREFIX + "cases/" + GATE_CASE + ".toml"]),
            physical_case_identity=rows[GATE_CASE]["input_identity"],
            input_object_sha256=rows[GATE_CASE]["input_sha256"],
            decoded_word_sha256=rows[GATE_CASE]["word_sha256"],
            first_pilot_native_gate=True, original_report_exactness_attested=True,
            report_contains_input_or_word_hash=False,
            binary_contents_to_physical_case_link_freshly_verified=False),
        imports_json_sha256=sha(encoded(mapping)),
        actual_gate_bytes_inspected=False, full_saved_state_bytes_inspected=False,
        original_source_bytes_inspected=False, physical_input_array_bytes_inspected=False,
        receiver_runs_started=0, input_objects_generated=0, original_results_modified=False,
        completion_proof_created=False, original_finalizer_modified=False,
        requires_before_any_finalization=[
            "Explicitly review and approve origin-specific gate acceptance; do not relabel the old gate.",
            "On Acer, verify the original p05 gate report and saved gate state against their pinned hashes.",
            "Inspect that saved original gate without decoding: bind case_id/run_sha256/input_sha256 and native/optimized decoded words to the original physical-case receipt; the report itself has no input or word hash.",
            "Verify the original source closure against its registered immutable snapshots and retain its origin.",
            "Verify the current source closure, all canonical registry pins and all 18,048 final saved case states.",
            "Verify the other five native gate report/state pairs under their own current-run bindings.",
            "Preserve prior failures, journals, import records and control files; do not overwrite completion metadata."
        ])
    return proposal, mapping


def public_archives(repository):
    repository = Path(repository)
    blobs = []
    for path, pin in ((OLD_PATH, OLD_ARCHIVE), (CURRENT_PATH, CURRENT_ARCHIVE)):
        result = subprocess.run(["git", "-C", str(repository), "show", BASE + ":" + path],
                                check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        blobs.append(archive_files(result.stdout, pin))
    return blobs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repository", type=Path, required=True,
                        help="Read only the two pinned public metadata archive blobs from this checkout")
    parser.add_argument("--output-directory", type=Path,
                        help="New, nonexistent directory for proposal.json and imports.json; otherwise print summary")
    args = parser.parse_args()
    try:
        proposal, mapping = build_proposal(*public_archives(args.repository))
        proposal["helper_sha256"] = sha(Path(__file__).read_bytes())
        if args.output_directory:
            args.output_directory.mkdir(parents=False, exist_ok=False)
            for name, record in (("imports.json", mapping), ("proposal.json", proposal)):
                with (args.output_directory / name).open("xb") as stream:
                    stream.write(encoded(record))
        print(json.dumps(proposal, indent=2, sort_keys=True, allow_nan=False))
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print(json.dumps(dict(status="evidence_hold_no_finalization", error=str(error),
            receiver_runs_started=0, original_results_modified=False), indent=2, sort_keys=True))
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
