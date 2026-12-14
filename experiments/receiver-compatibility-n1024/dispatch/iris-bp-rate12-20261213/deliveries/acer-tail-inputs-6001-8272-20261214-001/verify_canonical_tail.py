#!/usr/bin/env python3.11
"""Offline gates for the independently registered H3 half-rate cases 6001-8272."""
from pathlib import Path
import argparse
import hashlib
import importlib.util
import json
import math
import re
import struct
import tomllib

REQUEST_DIRECTORY = Path("/home/gabiel/Documents/GitHub/daria-h23-results-s2log-h3-tail-publish/experiments/receiver-compatibility-n1024/requests/h3-r05-canonical-inputs-6000-20261213-001")
REQUEST_SHA = "cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f"
REQUEST_COUNT = 2272
REQUEST_OFFSET = 6000
ORIGINAL_VERIFIER = REQUEST_DIRECTORY / "verify_h3_half_canonical_inputs.py"
ORIGINAL_VERIFIER_SHA = "02a49a88500e6766cbc4e228ea993591ee2a93d1b6b063a632cd735d8aa72dc9"
RUNNER_SHA = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
SOURCE_ARCHIVE_SHA = "5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6"
GRAPH_SHA = "a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
CAPTURES = {
    1: "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2: "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3: "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4: "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
}
FIVE = ("payload", "transmitted", "replayed", "noise", "received")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), f"Expected nonsymlink file: {path}")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def digest(value):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value) is not None


def request_artifact(name):
    """Portable handoff helpers are siblings; Linux checkout is only a fallback."""
    sibling = Path(__file__).resolve().parent / name
    return sibling if sibling.exists() or sibling.is_symlink() else REQUEST_DIRECTORY / name


def original_verifier():
    path = request_artifact("verify_h3_half_canonical_inputs.py")
    require(sha(path) == ORIGINAL_VERIFIER_SHA, "Original verifier source changed")
    spec = importlib.util.spec_from_file_location("published_half_rate_input_verifier", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def canonical_ids():
    return [f"{p}-snr{s:02d}-red{c}-h3-f{f:02d}"
            for p in ("p025", "p05", "p15") for c in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)][REQUEST_OFFSET:REQUEST_OFFSET + REQUEST_COUNT]


def check_tree(bundle, ids, objects):
    bundle = Path(bundle)
    require(bundle.is_dir() and not bundle.is_symlink() and bundle.resolve() == bundle,
            "Bundle directory must be canonical and nonsymlink")
    paths = list(bundle.rglob("*"))
    require(not any(p.is_symlink() for p in paths), "Symlink inside bundle")
    require(all(p.is_file() or p.is_dir() for p in paths), "Special bundle member")
    directories = {p.relative_to(bundle).as_posix() for p in paths if p.is_dir()}
    files = {p.relative_to(bundle).as_posix() for p in paths if p.is_file()}
    expected = {"completion.toml", "source-provenance.toml"}
    expected.update("cases/" + identifier + ".toml" for identifier in ids)
    expected.update("objects/" + h + ".bin" for h in objects)
    require(directories == {"cases", "objects"} and files == expected,
            "Foreign, missing, or temporary bundle members")


def check_provenance(bundle, completion, req):
    path = bundle / "source-provenance.toml"
    require(digest(completion.get("provenance_sha256"))
            and sha(path) == completion["provenance_sha256"], "Source provenance binding differs")
    provenance = tomllib.loads(path.read_text())
    require(provenance.get("schema_version") == 1 and provenance.get("request_sha256") == REQUEST_SHA
            and type(provenance.get("production_receiver_solves")) is int
            and provenance["production_receiver_solves"] == 0, "Provenance request/zero-solve gate differs")
    require(provenance.get("canonical_runner_sha256") == RUNNER_SHA
            and provenance.get("source_archive_sha256") == SOURCE_ARCHIVE_SHA,
            "Canonical source identity differs")
    require(provenance.get("julia_version") == "1.12.6"
            and provenance.get("endianness") == "little"
            and all(type(provenance.get(k)) is int and provenance[k] == 1
                    for k in ("julia_threads", "blas_threads", "fftw_threads")),
            "Frozen numerical runtime/thread metadata differs")
    sources = provenance.get("source_files")
    require(isinstance(sources, list) and sources, "Missing source closure")
    require(all(isinstance(r, dict) and isinstance(r.get("path"), str) and r["path"]
                and isinstance(r.get("label"), str) and r["label"] and digest(r.get("sha256"))
                for r in sources), "Malformed source inventory")
    require(len({r["label"] for r in sources}) == len(sources), "Duplicate source labels")
    hashes = {r["sha256"] for r in sources}
    required = {RUNNER_SHA} | {r["configuration_sha256"] for r in req["cases"].values()}
    require(required <= hashes, "Runner/configuration missing from source closure")
    runtime = provenance.get("runtime")
    require(isinstance(runtime, dict) and all(digest(runtime.get(k))
                for k in ("project_sha256", "manifest_sha256")), "Runtime environment pins missing")
    libraries, packages = runtime.get("numerical_libraries"), runtime.get("package_versions")
    require(isinstance(libraries, dict) and libraries and all(isinstance(k, str) and k
                and digest(v.get("sha256") if isinstance(v, dict) else v)
                for k, v in libraries.items()), "Numerical-library pins missing")
    require(isinstance(packages, dict) and packages
            and all(isinstance(k, str) and k and isinstance(v, str) and v for k, v in packages.items()),
            "Package versions missing")
    # Absolute producer paths are provenance labels, never opened on the consumer.
    return provenance


def finite_complex(path):
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            require(len(block) % 16 == 0, "ComplexF64 byte alignment differs")
            require(all(math.isfinite(real) and math.isfinite(imag)
                        for real, imag in struct.iter_unpack("<dd", block)), "Nonfinite ComplexF64 array")


def verify(request, bundle):
    request, bundle = Path(request).absolute(), Path(bundle).absolute()
    require(sha(request) == REQUEST_SHA, "Not the approved canonical input request")
    req = tomllib.loads(request.read_text())
    ids = req["case_ids"]
    require(ids == canonical_ids() and len(ids) == len(set(ids)) == REQUEST_COUNT
            and set(req["cases"]) == set(ids), "Approved tail cases 6001-8272 population differs")
    objects = {row[stage + "_sha256"] for row in req["cases"].values() for stage in FIVE}
    require(all(digest(h) for h in objects), "Malformed requested object digest")
    check_tree(bundle, ids, objects)
    completion = tomllib.loads((bundle / "completion.toml").read_text())
    require(completion.get("schema_version") == 1
            and completion.get("ofdm_n") == 1024 and completion.get("code_rate") == 0.5
            and completion.get("hydrophone") == 3 and completion.get("julia_version") == "1.12.6"
            and type(completion.get("production_receiver_solves")) is int
            and completion["production_receiver_solves"] == 0,
            "Completion scientific/zero-solve fields differ")
    provenance = check_provenance(bundle, completion, req)
    checked = set()
    for identifier in ids:
        metadata = tomllib.loads((bundle / "cases" / (identifier + ".toml")).read_text())
        match = re.fullmatch(r"(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h3-f([0-9]{2})", identifier)
        require(match is not None and metadata.get("capture_sha256") == CAPTURES[int(match[3])],
                "Capture hash differs")
        require(metadata.get("no_receiver_solve") is True, "Per-case zero-solve gate differs")
        require(metadata.get("graph_sha256") == GRAPH_SHA and metadata.get("sample_rate_hz") == 9600.0,
                "Half-rate graph/sample-rate gate differs")
        for stage in FIVE[1:]:
            path = bundle / metadata["arrays"][stage]["path"]
            # Exact requested content-addressed path before opening any object.
            expected = req["cases"][identifier][stage + "_sha256"]
            require(metadata["arrays"][stage]["path"] == "objects/" + expected + ".bin",
                    "Unsafe object path")
            if expected not in checked:
                finite_complex(path)
                checked.add(expected)
    # The unmodified published verifier is deliberately the final admission gate.
    native = original_verifier().verify(request, bundle)
    require(sha(request) == REQUEST_SHA and sha(bundle / "source-provenance.toml") == completion["provenance_sha256"],
            "Request/provenance changed during verification")
    check_tree(bundle, ids, objects)
    return dict(native, stronger_verifier_sha256=sha(Path(__file__)),
                source_provenance_sha256=completion["provenance_sha256"],
                finite_complex_objects_checked=len(checked), capture_hashes_verified=True,
                source_runtime_provenance_bound=True, production_receiver_solves=0,
                provenance_source_entries=len(provenance["source_files"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("request", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = verify(args.request, args.bundle)
    text = json.dumps(result, indent=2, sort_keys=True) + "\n"
    if args.output:
        require(not args.output.absolute().is_relative_to(args.bundle.absolute()),
                "Validation receipt must stay outside the immutable bundle")
        with args.output.open("x") as stream:
            stream.write(text)
    print(text)


if __name__ == "__main__":
    main()
