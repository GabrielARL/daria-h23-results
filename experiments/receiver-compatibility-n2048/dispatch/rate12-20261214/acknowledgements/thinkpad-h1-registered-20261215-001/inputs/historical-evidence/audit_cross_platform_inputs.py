#!/usr/bin/env python3.11
"""Read-only H1/H2 source and completed-receipt comparison; write a fresh audit only."""
import argparse, gzip, hashlib, io, json, platform, subprocess, tarfile, tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent
COMMIT = "1d5abcf759b5430f0bd65b0c09a4b2d918403ad5"
PUBLIC = "experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/h2/inputs-001"
BASE = "experiments/receiver-compatibility-n1024"
N2048 = "experiments/receiver-compatibility-n2048"

def require(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def regular(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), f"Unsafe or absent file: {path}")
    return path

def local_bytes(path):
    return regular(path).read_bytes()

def public_bytes(name):
    return subprocess.check_output(["git", "-C", str(ROOT / "frozen-source"), "show", f"{COMMIT}:{PUBLIC}/{name}"])

def public_record(name, data):
    return {"git_commit": COMMIT, "git_path": f"{PUBLIC}/{name}", "sha256": digest(data),
            "bytes": len(data), "url": f"https://github.com/GabrielARL/daria-h23-results/blob/{COMMIT}/{PUBLIC}/{name}"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    require(output.is_relative_to(ROOT) and not output.exists(), "Use a new audit filename within the dedicated run root")
    h2_prov_bytes = public_bytes("provenance.json")
    h2_completion_gz = public_bytes("completion.toml.gz")
    h2_completion_bytes = gzip.decompress(h2_completion_gz)
    h2_archive = public_bytes("receipts-and-source.tar.gz")
    h2_reference_gz = public_bytes("reference.toml.gz")
    h2_reference_bytes = gzip.decompress(h2_reference_gz)
    h2_pins = json.loads(public_bytes("pins.json"))
    require(digest(h2_prov_bytes) == h2_pins["provenance_sha256"], "Published H2 provenance pin differs")
    require(digest(h2_completion_bytes) == h2_pins["completion_sha256"], "Published H2 completion pin differs")
    require(digest(h2_reference_bytes) == h2_pins["reference_sha256"], "Published H2 reference pin differs")
    h2 = json.loads(h2_prov_bytes)
    h2_done = tomllib.loads(h2_completion_bytes.decode())
    h2_ref = tomllib.loads(h2_reference_bytes.decode())
    h1_prov_bytes = local_bytes(ROOT / "inputs/provenance.json")
    h1 = json.loads(h1_prov_bytes)
    cfg = json.loads(local_bytes(ROOT / "input-config.json"))
    launch = json.loads(local_bytes(ROOT / "input-launch.json"))
    require(digest(local_bytes(ROOT / "input-config.json")) == launch["config_sha256"], "H1 launch configuration differs")
    require(h1["producer_commit"] == COMMIT and h1["hydrophone"] == 1 and h2["hydrophone"] == 2, "Foreign input provenance")
    manifest = json.loads(local_bytes(ROOT / "frozen-source" / BASE / "sources/runtime/manifest.json"))
    comparisons = []
    for entry in manifest["files"]:
        key = "runtime/" + str(Path(entry["path"]).relative_to("cache"))
        require(h2["sources"][key]["sha256"] == h1["sources"][key]["sha256"] == entry["sha256"], "Runtime source hash differs")
        require(digest(local_bytes(h1["sources"][key]["path"])) == entry["sha256"], "H1 runtime source bytes changed")
        comparisons.append({"key": key, "sha256": entry["sha256"]})
    exact = []
    differences = []
    with tarfile.open(fileobj=io.BytesIO(h2_archive), mode="r:gz") as archive:
        for key in sorted(set(h1["sources"]) & set(h2["sources"])):
            a, b = h2["sources"][key], h1["sources"][key]
            require(digest(local_bytes(b["path"])) == b["sha256"], "Live H1 source differs")
            if a["sha256"] == b["sha256"]:
                exact.append({"key": key, "sha256": a["sha256"]})
            else:
                member = archive.getmember("source_snapshot/" + a["sha256"])
                require(member.isfile(), "Nonregular H2 source snapshot")
                old = archive.extractfile(member).read()
                require(digest(old) == a["sha256"], "Archived H2 source digest differs")
                new = local_bytes(b["path"])
                normalized_old, normalized_new = old.replace(b"\r\n", b"\n"), new.replace(b"\r\n", b"\n")
                differences.append({"key": key, "h2_sha256": a["sha256"], "h1_sha256": b["sha256"],
                    "crlf_normalized_equal": normalized_old == normalized_new,
                    "h2_crlf_normalized_sha256": digest(normalized_old),
                    "h1_crlf_normalized_sha256": digest(normalized_new),
                    "h2_source_archive_member": member.name})
    config_checks = {p: {"sha256": h1["configs"][p], "equal": h1["configs"][p] == h2["configs"][p]}
                     for p in ("p025", "p05", "p15")}
    require(all(v["equal"] for v in config_checks.values()), "Modem configuration differs")
    exporter_key = N2048 + "/inputs/export_inputs.jl"
    require(h1["sources"][exporter_key]["sha256"] == h2_done["exporter_sha256"] == h2["sources"][exporter_key]["sha256"], "Physical exporter differs")
    environment = {name: {"sha256": h1["sources"]["environment/" + name]["sha256"],
                    "equal": h1["sources"]["environment/" + name]["sha256"] == h2["sources"]["environment/" + name]["sha256"]}
                   for name in ("Project.toml", "Manifest.toml")}
    require(all(v["equal"] for v in environment.values()), "Project or Manifest differs")
    require(h1["graph_sha256"] == h2["graph_sha256"] and h1["captures"] == h2["captures"], "Graph/capture registration differs")
    receipts = sorted((ROOT / "inputs/cases").glob("*.toml"))
    required_fields = ("payload_sha256", "payload_seed", "payload_bits", "configuration_sha256", "graph_sha256", "capture_sha256")
    counts = {name: 0 for name in required_fields + ("transmitted_sha256",)}
    mismatches = []
    for path in receipts:
        row = tomllib.loads(local_bytes(path).decode())
        identity = row["canonical_identity"]
        other_id = row["case_id"].replace("-h1-", "-h2-")
        other = h2_ref["cases"][other_id]
        require(row["no_receiver_solve"] and row["N"] == 2048 and row["hydrophone"] == 1, "Foreign receipt")
        require(row["provenance_sha256"] == digest(h1_prov_bytes), "Receipt provenance differs")
        for name in counts:
            counts[name] += identity[name] == other[name]
        require(all(identity[k] == other[k] for k in required_fields), "Logical transmitter/capture identity differs")
        if identity["transmitted_sha256"] != other["transmitted_sha256"] and len(mismatches) < 6:
            mismatches.append({"h1_case_id": row["case_id"], "h2_case_id": other_id,
                "h1_transmitted_sha256": identity["transmitted_sha256"], "h2_transmitted_sha256": other["transmitted_sha256"],
                "elements": row["arrays"]["transmitted"]["elements"], "dtype": row["arrays"]["transmitted"]["dtype"]})
    h1_done_path = ROOT / "inputs/completion.toml"
    h1_native = None
    if h1_done_path.is_file():
        h1_native = tomllib.loads(local_bytes(h1_done_path).decode())
    cpu_model = next((line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines()
                      if line.startswith("model name")), None)
    report = {
        "schema_version": 1, "status": "source_and_logical_identity_comparison_recorded",
        "N": 2048, "rate": "1/2", "hydrophone": 1, "receiver_solves_performed_by_audit": 0,
        "audit_implementation_sha256": digest(local_bytes(__file__)),
        "h2_public_evidence": {"provenance": public_record("provenance.json", h2_prov_bytes),
            "completion_gzip": public_record("completion.toml.gz", h2_completion_gz),
            "source_receipt_archive": public_record("receipts-and-source.tar.gz", h2_archive),
            "reference_gzip": public_record("reference.toml.gz", h2_reference_gz),
            "completion_uncompressed_sha256": digest(h2_completion_bytes),
            "reference_uncompressed_sha256": digest(h2_reference_bytes)},
        "h1_evidence": {"provenance_path": str(ROOT / "inputs/provenance.json"), "provenance_sha256": digest(h1_prov_bytes),
            "source_commit": COMMIT, "input_config_sha256": launch["config_sha256"],
            "receiver_source_closure_sha256": digest(local_bytes(ROOT / "receiver-source-closure.json")),
            "input_runtime_libraries_sha256": digest(local_bytes(ROOT / "input-runtime-libraries.json"))},
        "source_comparison": {"runtime_manifest_records_exact": len(comparisons),
            "runtime_unique_paths_exact": len({r["key"] for r in comparisons}),
            "runtime_duplicate_manifest_path": "cache/sonique/research/jade/JadeCore/Project.toml",
            "runtime_manifest_records": comparisons, "all_shared_exact_sources": exact,
            "shared_source_differences": differences, "h1_only_source_keys": sorted(set(h1["sources"]) - set(h2["sources"])),
            "modem_configs": config_checks, "environment": environment,
            "exporter_sha256_exact": h2_done["exporter_sha256"], "graph_sha256_exact": h1["graph_sha256"],
            "captures_sha256_exact": h1["captures"]},
        "execution": {"h2": {k: h2_done[k] for k in ("julia_version", "fftw_version", "kernel", "cpu_name")},
            "h1": {"julia_version": "1.12.6", "julia_version_evidence": "pinned runtime library registration and prior zero-solve import",
                "native_completion_observed": h1_native is not None, "kernel": platform.system(), "host_cpu_model": cpu_model,
                "native_cpu_name": None if h1_native is None else h1_native["cpu_name"],
                "native_fftw_version": None if h1_native is None else h1_native["fftw_version"], "execution_registration": h1["execution"]}},
        "logical_receipt_comparison": {"available_receipts_checked": len(receipts), "population_cases": 9024,
            "full_population_checked": len(receipts) == 9024, "exact_counts": counts, "transmitted_mismatch_examples": mismatches,
            "replayed_noise_received_equality_expected": False},
        "source_semantics": {"construction": "payload bits -> Jade.modulate -> TwoLFM.wrap -> saved transmitted array -> capture replay -> noise addition",
            "payload_seed_formula": "4 + 100000*capture + frame", "noise_seed_formula": "4 + 10000000 + 100000*capture + 1000*hydrophone + frame",
            "hydrophone_enters": ["captured channel selection", "noise seed"], "transmitter_has_hydrophone_input": False,
            "transmitter_numerical_operations": ["FFTW ifft", "standard-deviation normalization", "complex chirp trigonometry", "power normalization"],
            "source_paths": [N2048 + "/inputs/export_inputs.jl", N2048 + "/fixtures.jl",
                "runtime/sonique/research/jade/JadeCore/src/juna/common.jl", "runtime/sonique/research/jade/experiments/two_lfm/frontend.jl"]},
        "conclusions": {"transmitter_byte_equivalence_established": counts["transmitted_sha256"] == len(receipts) == 9024,
            "difference_cause_proved": False, "difference_magnitude_measured": False,
            "platform_rounding_is_a_hypothesis_only": True, "h2_actual_signal_bytes_available_to_this_audit": False,
            "new_h1_physical_input_registration": True, "archived_waveform_equivalence_claimed": False,
            "original_array_verifier_must_pass_before_receiver_launch": True,
            "both_receivers_must_consume_identical_saved_h1_arrays": True,
            "producer_or_crosscheck_gate_modified_by_audit": False}}
    with output.open("x") as stream:
        json.dump(report, stream, indent=2, sort_keys=True)
        stream.write("\n")
    print(json.dumps({"output": str(output), "sha256": digest(local_bytes(output)),
                      "receipts_checked": len(receipts), "tx_exact": counts["transmitted_sha256"], "source_runtime_records_exact": len(comparisons)}))

if __name__ == "__main__":
    main()
