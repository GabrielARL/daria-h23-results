"""Authenticate Acer's R14 H1 input shard; never generate or launch a receiver.

All 9,024 metadata receipts must come from the externally pinned BIIA manifest.
Only the 4,512 Red3--4 cases' deduplicated physical objects are required locally.
The subset objects directory must contain exactly that union, not all H1 objects;
the full-manifest and subset directories may coincide only under that condition.
Passing this checker does not register inputs or change any queue/launch flag.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sys

try:
    import tomllib
except ModuleNotFoundError:  # Existing Python 3.10/NumPy installation on the hosts.
    import tomli as tomllib

RUNTIME = "d6f9d89390480658a077822fb8cd6b2b34f8322c"
RUNTIME_MANIFEST = "efe5c8dddea48f625c9a36188f98ae6b31388f3b3331883c47e60f2066510e01"
GRAPH = "49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997"
CONFIG = {
    "p025": "4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6",
    "p05": "c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258",
    "p15": "55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566",
}
PAYLOAD = {"p025": 2744, "p05": 2432, "p15": 1208}
CAPTURES = [
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
]
FIVE = ("payload", "transmitted", "replayed", "noise", "received")
RANGES = ((1505, 3008), (4513, 6016), (7521, 9024))
PRODUCER = "DESKTOP-BIIAJA2"
EXPORTER_KEY = "closure/experiments/receiver-compatibility-n2048/inputs/export_inputs.jl"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(value, length=64):
    require(isinstance(value, str) and re.fullmatch(f"[0-9a-f]{{{length}}}", value),
            "Invalid external or declared digest")
    return value


def sha(path):
    result = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def inventory_sha(sources):
    return hashlib.sha256(json.dumps(sources, sort_keys=True, separators=(",", ":"),
                                    allow_nan=False).encode()).hexdigest()


def regular(root, relative):
    """Reject traversal and symlink aliases instead of trusting supplied paths."""
    root = Path(root).resolve(strict=True)
    relative = Path(relative)
    require(not relative.is_absolute() and relative.parts and
            all(p not in (".", "..") for p in relative.parts), "Unsafe relative path")
    current = root
    for part in relative.parts:
        current = current / part
        require(not current.is_symlink(), "Symlink in authenticated path")
    require(current.is_file(), f"Missing regular file: {relative}")
    require(current.resolve().is_relative_to(root), "Path escapes bundle")
    return current


def load_toml(path):
    with Path(path).open("rb") as stream:
        return tomllib.load(stream)


def load_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def int_fields(mapping, names):
    require(all(type(mapping[name]) is int for name in names), "Integer field is not an integer")


def population():
    return [(f"{p}-snr{s:02d}-red{c}-h1-f{f:02d}", p, c, s, f)
            for p in PAYLOAD for c in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


def selected(index):
    return any(first <= index <= last for first, last in RANGES)


def check_metadata(done, prov, reference, provenance_sha, reference_sha):
    meta = done["metadata"]
    int_fields(done, ("production_receiver_solves",))
    int_fields(meta, ("N", "code_n", "code_k", "frame_ofdm_symbols", "hydrophone",
                      "population_cases", "cases"))
    int_fields(prov, ("N", "hydrophone", "receiver_solves"))
    require(all(type(i) is int for i in meta["case_indices"] + prov["case_indices"]),
            "Case index is not an integer")
    require(done["status"] == "complete" and done["production_receiver_solves"] == 0,
            "Input generation is not complete without receiver solves")
    require(done["julia_version"] == "1.12.6", "Unapproved Julia version")
    require((meta["N"], meta["rate"], meta["code_n"], meta["code_k"],
             meta["frame_ofdm_symbols"], meta["hydrophone"]) ==
            (2048, "1/4", 12240, 3060, 3, 1), "Wrong quarter-rate H1 geometry")
    ids = [row[0] for row in population()]
    indices = list(range(1, 9025))
    require(meta["population_complete"] is True and meta["population_cases"] == 9024 and
            meta["cases"] == 9024 and meta["case_indices"] == indices and
            meta["case_ids"] == ids, "Full canonical 9,024-case manifest required")
    require(set(done["cases"]) == set(ids) and set(reference["cases"]) == set(ids),
            "Missing, extra or foreign manifest cases")
    require(reference["metadata"] == meta and done["reference_sha256"] == reference_sha and
            meta["provenance_sha256"] == provenance_sha, "Full manifest binding differs")
    require(prov["N"] == 2048 and prov["rate"] == "1/4" and prov["hydrophone"] == 1 and
            prov["case_indices"] == indices, "Provenance population differs")
    require(prov["producer_hostname"] == PRODUCER, "H1 must be produced once on BIIA")
    require(prov["runtime_revision"] == RUNTIME and prov["configs"] == CONFIG and
            prov["captures"] == CAPTURES and prov["graph_sha256"] == GRAPH,
            "Unapproved runtime, configuration, capture or graph")
    require(prov["receiver_solves"] == 0 and prov["offline"] is True,
            "Input-only offline provenance required")
    execution = prov["execution"]
    int_fields(execution, ("julia_threads", "gc_threads", "blas_threads", "fftw_threads"))
    require(all(execution[name] == 1 for name in
                ("julia_threads", "gc_threads", "blas_threads", "fftw_threads")) and
            execution["compiled_modules"] is False, "Input runtime settings differ")
    digest(execution["julia_sha256"])


def check_runtime_manifest(root, sources, entry):
    manifest = load_json(regular(root, f"source_snapshot/{entry['sha256']}"))
    require(manifest["revision"] == RUNTIME and len(manifest["files"]) == 196,
            "Runtime manifest requires the pinned 196-file revision")
    expected = {}
    for item in manifest["files"]:
        relative = item["path"]
        require(isinstance(relative, str) and relative.startswith("cache/") and
                all(part not in ("", ".", "..") for part in relative.split("/")) and
                "\\" not in relative, "Unsafe runtime manifest path")
        key = "runtime/" + relative[len("cache/"):]
        value = digest(item["sha256"])
        if key in expected:
            # The pinned runtime manifest contains one historical alias twice.
            # It is safe only when both entries resolve to the same immutable
            # bytes; conflicting duplicate paths must still be rejected.
            require(expected[key] == value,
                    "Conflicting repeated runtime manifest path")
            continue
        expected[key] = value
    require({key for key in sources if key.startswith("runtime/")} == set(expected),
            "Incomplete or extra runtime source closure")
    for key, value in expected.items():
        require(sources[key]["sha256"] == value and
                sha(regular(root, f"source_snapshot/{value}")) == value,
                "Runtime source bytes differ from pinned manifest")


def check_sources(root, done, prov, preparation, preparation_sha,
                  source_commit, source_inventory, exporter_sha):
    require(prov["producer_commit"] == digest(source_commit, 40), "Producer commit differs")
    require(prov["source_commit"] == source_commit and preparation["source_commit"] == source_commit,
            "Preparation/source commit differs")
    sources = prov["sources"]
    require(isinstance(sources, dict) and bool(sources) and
            inventory_sha(sources) == digest(source_inventory), "Source inventory differs")
    require(preparation["sources"] == sources and
            preparation["source_inventory_sha256"] == source_inventory and
            prov["source_inventory_sha256"] == source_inventory and
            prov["preparation_sha256"] == digest(preparation_sha), "Preparation closure differs")
    int_fields(preparation, ("N", "code_n", "code_k", "frame_ofdm_symbols", "receiver_runs_started"))
    require((preparation["kind"], preparation["runtime_revision"],
             preparation["runtime_source_manifest_sha256"], preparation["N"],
             preparation["rate"], preparation["code_n"], preparation["code_k"],
             preparation["frame_ofdm_symbols"]) ==
            ("r14_input_preparation_only", RUNTIME, RUNTIME_MANIFEST, 2048, "1/4", 12240, 3060, 3) and
            preparation["configs"] == CONFIG and preparation["graph_sha256"] == GRAPH and
            preparation["captures"] == CAPTURES, "Preparation scientific pins differ")
    require(preparation["receiver_runs_started"] == 0 and
            preparation["execution_confirmed"] is False and
            preparation["automatic_launch_authorized"] is False,
            "Preparation is not an input-only source closure")
    require(prov["runtime_source_manifest_sha256"] == RUNTIME_MANIFEST and
            prov["mode"] == "full", "Full quarter-rate construction provenance required")
    require(done["exporter_sha256"] == digest(exporter_sha), "Exporter pin differs")
    require(prov["exporter_sha256"] == exporter_sha, "Provenance exporter differs")
    runtime_manifests = [entry for name, entry in sources.items()
                         if name.endswith("sources/runtime/manifest.json")]
    require(len(runtime_manifests) == 1 and runtime_manifests[0]["sha256"] == RUNTIME_MANIFEST,
            "Runtime manifest pin differs")
    check_runtime_manifest(root, sources, runtime_manifests[0])
    require(EXPORTER_KEY in sources and sources[EXPORTER_KEY]["sha256"] == exporter_sha,
            "Exporter missing from source closure")
    for p, expected in CONFIG.items():
        require(any(entry["sha256"] == expected for entry in sources.values()),
                f"Pinned {p} configuration missing from closure")
    unique = set()
    for entry in sources.values():
        value = digest(entry["sha256"])
        require(isinstance(entry["path"], str) and bool(entry["path"]), "Missing source origin")
        if value not in unique:
            require(sha(regular(root, f"source_snapshot/{value}")) == value,
                    "Source snapshot bytes differ")
            unique.add(value)
    return len(sources), len(unique)


def descriptor(obj, name, identity):
    value = digest(obj["sha256"])
    n = obj["elements"]
    require(type(n) is int and n > 0 and type(obj["bytes"]) is int and obj["bytes"] > 0 and
            isinstance(obj["shape"], list) and all(type(i) is int for i in obj["shape"]),
            "Invalid array length or byte count")
    require(obj["path"] == f"objects/{value}.bin" and
            obj["dtype"] == ("UInt8" if name == "payload" else "ComplexF64") and
            obj["endianness"] == "little" and obj["storage_order"] == "column-major" and
            obj["shape"] == [n] and obj["bytes"] == n * (1 if name == "payload" else 16) and
            identity[name + "_sha256"] == value, "Array descriptor or physical identity differs")
    return value


def check_receipt(row, expected, index, identity, provenance_sha):
    case, p, c, s, f = expected
    int_fields(row, ("population_case_index", "N", "hydrophone", "capture", "snr_db", "frame"))
    require(type(row["sample_rate_hz"]) in (int, float) and
            math.isfinite(row["sample_rate_hz"]) and row["sample_rate_hz"] == 9600,
            "Finite 9,600-Hz sample rate required")
    int_fields(identity, ("payload_bits", "payload_seed", "noise_seed", "snapshot"))
    require((row["case_id"], row["population_case_index"], row["N"], row["rate"],
             row["hydrophone"], row["pilot"], row["capture"], row["snr_db"], row["frame"]) ==
            (case, index, 2048, "1/4", 1, p, c, s, f), "Receipt selection or geometry differs")
    require(row["canonical_identity"] == identity and row["provenance_sha256"] == provenance_sha and
            row["no_receiver_solve"] is True and row["sample_rate_hz"] == 9600,
            "Receipt identity or provenance differs")
    require(identity["case_id"] == case and identity["configuration"] == f"n2048-{p}" and
            identity["configuration_sha256"] == CONFIG[p] and identity["graph_sha256"] == GRAPH and
            identity["capture_sha256"] == CAPTURES[c - 1] and identity["payload_bits"] == PAYLOAD[p],
            "Receipt configuration, graph, capture or payload differs")
    require(identity["payload_seed"] == 4 + 100000 * c + f and
            identity["noise_seed"] == 4 + 10000000 + 100000 * c + 1000 + f,
            "Receipt seeds differ")
    require(type(identity["snapshot"]) is int and identity["snapshot"] > 0,
            "Invalid capture snapshot")
    require(set(row["arrays"]) == set(FIVE), "Five physical arrays required")
    for name in FIVE:
        descriptor(row["arrays"][name], name, identity)
    require(row["arrays"]["payload"]["elements"] == PAYLOAD[p], "Payload bit count differs")
    require(row["arrays"]["transmitted"]["elements"] == 9600, "One-second transmitted waveform must have 9,600 samples")


def check_arrays(root, row, checked, frame_noise):
    import numpy as np
    arrays = {}
    added_bytes = 0
    for name in FIVE:
        obj = row["arrays"][name]
        value = obj["sha256"]
        path = regular(root, obj["path"])
        require(path.stat().st_size == obj["bytes"], "Physical object size differs")
        if value not in checked:
            require(sha(path) == value, f"Physical object SHA differs: {name}")
            checked.add(value)
            added_bytes += obj["bytes"]
        array = np.fromfile(path, dtype="u1" if name == "payload" else "<c16")
        require(len(array) == obj["elements"] and bool(np.isfinite(array).all()),
                "Invalid or nonfinite physical object")
        arrays[name] = array
    require(bool((arrays["payload"] <= 1).all()), "Payload contains non-bit values")
    require(arrays["replayed"].shape == arrays["noise"].shape == arrays["received"].shape,
            "Replay/noise/received dimensions differ")
    require(np.array_equal(arrays["replayed"] + arrays["noise"], arrays["received"]),
            "Received is not the exact recorded replay-plus-noise sum")
    power = float(np.mean(np.abs(arrays["replayed"]) ** 2))
    require(math.isfinite(power) and power > 0 and
            bool(np.isclose(power, row["reference_power"], rtol=1e-12, atol=0)),
            "Replay power differs")
    s = row["snr_db"]
    require(bool(np.isclose(row["noise_power"], power / 10 ** (s / 10), rtol=1e-12, atol=0)),
            "Declared noise power differs")
    key = (row["pilot"], row["capture"], row["frame"])
    if key in frame_noise:
        snr0, initial = frame_noise[key]
        require(bool(np.allclose(arrays["noise"], initial * 10 ** (-(s - snr0) / 20),
                                 rtol=1e-12, atol=1e-14)), "Recorded noise scaling differs")
    else:
        frame_noise[key] = (s, arrays["noise"].copy())
    return added_bytes


def check_object_inventory(root, required):
    path = Path(root) / "objects"
    require(path.is_dir() and not path.is_symlink(), "Missing physical object directory")
    entries = list(path.iterdir())
    require(all(p.is_file() and not p.is_symlink() for p in entries), "Unsafe object entry")
    require({p.name for p in entries} == {f"{v}.bin" for v in required},
            "Subset objects contain missing, extra or incomplete objects")


def verify_handoff(full_manifest_dir, subset_dir, *, completion_sha256, provenance_sha256,
                   reference_sha256, preparation_sha256, source_commit,
                   source_inventory_sha256, exporter_sha256):
    full, subset = Path(full_manifest_dir), Path(subset_dir)
    for name, expected in (("completion.toml", completion_sha256),
                           ("provenance.json", provenance_sha256),
                           ("reference.toml", reference_sha256),
                           ("preparation.json", preparation_sha256)):
        require(sha(regular(full, name)) == digest(expected), f"External {name} pin differs")
    done = load_toml(regular(full, "completion.toml"))
    reference = load_toml(regular(full, "reference.toml"))
    prov = load_json(regular(full, "provenance.json"))
    preparation = load_json(regular(full, "preparation.json"))
    check_metadata(done, prov, reference, provenance_sha256, reference_sha256)
    source_count, source_objects = check_sources(full, done, prov, preparation, preparation_sha256,
                                                source_commit, source_inventory_sha256, exporter_sha256)
    cases_dir = full / "cases"
    entries = list(cases_dir.iterdir())
    require(all(p.is_file() and not p.is_symlink() for p in entries) and
            {p.name for p in entries} == {f"{case}.toml" for case in done["cases"]},
            "Full receipt directory contains missing, extra or incomplete files")
    required, shard, snapshots, dimensions, frame_hashes = set(), [], {}, {}, {}
    for index, expected in enumerate(population(), 1):
        case, p, c, s, f = expected
        path = regular(full, f"cases/{case}.toml")
        require(sha(path) == digest(done["cases"][case]), f"Receipt SHA differs: {case}")
        row = load_toml(path)
        check_receipt(row, expected, index, reference["cases"][case], provenance_sha256)
        key = (p, c, f)
        snapshot = row["canonical_identity"]["snapshot"]
        require(key not in snapshots or snapshots[key] == snapshot, "Capture snapshot changes across SNR")
        snapshots[key] = snapshot
        unscaled = tuple(row["canonical_identity"][name + "_sha256"]
                         for name in ("payload", "transmitted", "replayed"))
        require(key not in frame_hashes or frame_hashes[key] == unscaled,
                "Payload/transmitted/replayed identity changes across SNR")
        frame_hashes[key] = unscaled
        shape = tuple(row["arrays"][name]["elements"] for name in FIVE)
        require(key not in dimensions or dimensions[key] == shape, "Frame dimensions change across SNR")
        dimensions[key] = shape
        if selected(index):
            require(c in (3, 4), "Acer range is not Red3--4")
            shard.append(row)
            required.update(row["arrays"][name]["sha256"] for name in FIVE)
    require(len(shard) == 4512, "Acer must receive all 4,512 assigned cases")
    check_object_inventory(subset, required)
    checked, frame_noise, object_bytes = set(), {}, 0
    for row in shard:
        object_bytes += check_arrays(subset, row, checked, frame_noise)
    # No other source or metadata may change during a potentially long scan.
    check_sources(full, done, prov, preparation, preparation_sha256,
                  source_commit, source_inventory_sha256, exporter_sha256)
    for case, expected in done["cases"].items():
        require(sha(regular(full, f"cases/{case}.toml")) == expected,
                "Case metadata changed during intake")
    check_object_inventory(subset, required)
    # Recheck external roots after the scan; no manifest mutation is admitted.
    for name, expected in (("completion.toml", completion_sha256),
                           ("provenance.json", provenance_sha256),
                           ("reference.toml", reference_sha256),
                           ("preparation.json", preparation_sha256)):
        require(sha(regular(full, name)) == expected, "Manifest changed during intake")
    return dict(status="passed", scope="intake_only_not_registration_readiness_or_launch",
                N=2048, rate="1/4", hydrophone=1, producer_hostname=PRODUCER,
                manifest_cases=9024, assigned_cases=4512, captures=[3, 4],
                global_case_ranges=[list(pair) for pair in RANGES],
                unique_objects=len(checked), object_bytes=object_bytes,
                source_files=source_count, unique_source_snapshots=source_objects,
                completion_sha256=completion_sha256, provenance_sha256=provenance_sha256,
                reference_sha256=reference_sha256, source_commit=source_commit,
                preparation_sha256=preparation_sha256,
                source_inventory_sha256=source_inventory_sha256, exporter_sha256=exporter_sha256,
                runtime_revision=RUNTIME, graph_sha256=GRAPH, configurations=CONFIG,
                reconstructed_inputs=False, receiver_solves=0, queue_or_ack_flags_changed=False)


def write_report(path, report):
    # Exclusive creation: failure evidence or an earlier report is never replaced.
    with Path(path).open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(report, stream, sort_keys=True, indent=2, allow_nan=False)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full-manifest-dir", required=True, type=Path)
    parser.add_argument("--subset-dir", required=True, type=Path)
    for name in ("completion", "provenance", "reference", "preparation", "source-inventory", "exporter"):
        parser.add_argument(f"--{name}-sha256", required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--report", type=Path, help="Optional NEW report path; never overwritten")
    args = vars(parser.parse_args(argv))
    output = args.pop("report")
    if output is not None:
        require(not output.exists() and not output.is_symlink(), "Report path already exists")
    result = verify_handoff(**args)
    if output is not None:
        write_report(output, result)
    print(json.dumps(result, sort_keys=True, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, TypeError) as error:
        print(f"INTAKE REFUSED: {error}", file=sys.stderr)
        sys.exit(1)
