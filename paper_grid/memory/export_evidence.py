#!/usr/bin/env python3
r"""Export verified derived memory evidence; never scan or package recordings.

Example (Python 3.11):
  export_evidence.py --run-root RUN/memory-001 --comparison RUN/memory-001/comparison.json \
    --baseline-worker RUN/execution-001/frozen/grid_worker.jl \
    --baseline-job RUN/execution-001/jobs/validating_worker-002b1f6caaff.toml \
    --tests-output RUN/memory-001/overlay-tests.txt --output paper_grid/evidence/memory-001

Candidate inputs default to this checkout and RUN/memory-001/candidate-job.toml.
The output must not exist. The archive uses fixed tar metadata and gzip mtime=0.
"""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import tarfile
import tomllib

from compare_memory import ROOT, compare, digest, load_run

MAX_ARCHIVE_BYTES = 95 * 1024 * 1024
CASE_PATH = r"n(?:1024-r05|2048(?:-r05)?)-p(?:025|05|15)-red[1-4]-h[1-3]/f(?:[1-9]|[1-3][0-9]|4[0-7])_s(?:[02468]|[12][02468]|30)"


def serialized(value):
    return (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()


def artifact_source(run_root, phase, name):
    if name == "report.toml":
        return run_root / (phase + "-profile") / name
    if name == "resources.txt":
        return run_root / (phase + ".resources.txt")
    if re.fullmatch(r"cases/" + CASE_PATH + r"/(completion\.toml|trace\.json)", name):
        return run_root / (phase + "-cases") / name.removeprefix("cases/")
    if re.fullmatch(r"profile/" + CASE_PATH + r"\.toml", name):
        return run_root / (phase + "-profile") / name.removeprefix("profile/")
    raise ValueError("Artifact outside derived-evidence allowlist: " + name)


def checked_file(path, sha=None, max_bytes=32*1024*1024):
    if path.is_symlink() or not path.is_file():
        raise ValueError("Expected a regular input file: " + str(path))
    if path.stat().st_size > max_bytes:
        raise ValueError("Input exceeds bounded derived-evidence size: " + str(path))
    actual = digest(path)
    if sha is not None and actual != sha:
        raise ValueError("Evidence hash differs: " + str(path))
    return actual


def deterministic_archive(destination, files, hashes):
    manifest = serialized(hashes)
    with destination.open("xb") as output:
        with gzip.GzipFile(filename="", fileobj=output, mode="wb", mtime=0, compresslevel=6) as compressed:
            with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as archive:
                for name in sorted([*files, "SHA256.json"]):
                    item = tarfile.TarInfo(name)
                    item.mode, item.uid, item.gid, item.mtime = 0o644, 0, 0, 0
                    if name == "SHA256.json":
                        item.size = len(manifest)
                        archive.addfile(item, io.BytesIO(manifest))
                    else:
                        path = files[name]
                        checked_file(path, hashes[name])
                        item.size = path.stat().st_size
                        with path.open("rb") as source:
                            archive.addfile(item, source)
                        checked_file(path, hashes[name])
    if destination.stat().st_size >= MAX_ARCHIVE_BYTES:
        raise ValueError("Archive exceeds 95 MiB publication limit; preserved for inspection")
    with tarfile.open(destination, "r:gz") as archive:
        entries = archive.getmembers()
        if len(entries) != len(files)+1 or {entry.name for entry in entries} != set(files) | {"SHA256.json"}:
            raise ValueError("Archived file population differs")
        for entry in entries:
            if not entry.isfile() or entry.name.startswith("/") or ".." in PurePosixPath(entry.name).parts:
                raise ValueError("Unsafe archive member")
            stream = archive.extractfile(entry)
            if entry.name == "SHA256.json":
                if stream.read() != manifest:
                    raise ValueError("Archived manifest differs")
            elif hashlib.file_digest(stream, "sha256").hexdigest() != hashes[entry.name]:
                raise ValueError("Archived bytes differ: " + entry.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--run-root", type=Path, required=True)
    parser.add_argument("--comparison", type=Path, required=True)
    parser.add_argument("--baseline-worker", type=Path, required=True)
    parser.add_argument("--baseline-job", type=Path, required=True)
    parser.add_argument("--candidate-worker", type=Path, default=ROOT / "grid_worker.jl")
    parser.add_argument("--candidate-job", type=Path)
    parser.add_argument("--overlay", type=Path, default=ROOT / "memory_overlay.jl")
    parser.add_argument("--profiler", type=Path, default=ROOT / "memory/profile_allocations.jl")
    parser.add_argument("--tests-output", type=Path, action="append", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output already exists")
    comparison = json.loads(args.comparison.read_text())
    if (comparison.get("status"), comparison.get("full_trace_byte_identity"), comparison.get("exact_scientific_receipts")) != ("passed", True, True):
        raise ValueError("Comparison is not an authenticated pass")
    comparator = Path(__file__).with_name("compare_memory.py")
    checked_file(comparator, comparison["comparison_script_sha256"])
    runs = {phase: load_run(args.run_root / (phase+"-cases"), args.run_root / (phase+"-profile"),
                           args.run_root / (phase+".resources.txt")) for phase in ("baseline", "candidate")}
    repeated = compare(runs["baseline"], runs["candidate"], extended_grid=comparison["cases"] > 18,
                       max_post_gc_growth_mib=comparison["post_gc_growth_limit_mib"])
    for name, value in repeated.items():
        if comparison.get(name) != value:
            raise ValueError("Comparison field no longer reproduces: " + name)
    files, hashes = {}, {}

    def add(name, path, sha=None):
        if name in files or name == "SHA256.json":
            raise ValueError("Duplicate archive path: " + name)
        checked = checked_file(path, sha)
        files[name], hashes[name] = path, checked

    add("comparison.json", args.comparison)
    for phase in ("baseline", "candidate"):
        provenance = comparison["provenance"][phase]
        if provenance["artifacts"] != runs[phase]["artifacts"]:
            raise ValueError("Comparison artifact inventory differs: " + phase)
        for field in ("source", "worker_sha256", "profiler_sha256", "job_sha256"):
            if provenance[field] != runs[phase]["report"][field]:
                raise ValueError("Comparison provenance differs: " + phase + "." + field)
        actual_overlays = sorted({row.get("memory_overlay_sha256", "") for row in runs[phase]["rows"].values()})
        if provenance["memory_overlay_sha256"] != actual_overlays or provenance["resources"] != runs[phase]["resources"]:
            raise ValueError("Comparison overlay/resources provenance differs: " + phase)
        for name, sha in provenance["artifacts"].items():
            add(phase + "/" + name, artifact_source(args.run_root, phase, name), sha)
        worker = args.baseline_worker if phase == "baseline" else args.candidate_worker
        job = args.baseline_job if phase == "baseline" else args.candidate_job or args.run_root / "candidate-job.toml"
        add("implementation/"+phase+"/grid_worker.jl", worker, provenance["worker_sha256"])
        add(phase+"/job.toml", job, provenance["job_sha256"])
        parsed_job = tomllib.loads(job.read_text())
        if parsed_job["worker_sha256"] != provenance["worker_sha256"]:
            raise ValueError("Job/worker provenance differs: " + phase)
        checked_file(args.profiler, provenance["profiler_sha256"])
    overlays = comparison["provenance"]["candidate"]["memory_overlay_sha256"]
    if len(overlays) != 1 or not overlays[0]:
        raise ValueError("Candidate must identify exactly one memory overlay")
    if comparison["provenance"]["baseline"]["memory_overlay_sha256"] != [""]:
        raise ValueError("Baseline unexpectedly contains a memory overlay")
    add("implementation/candidate/memory_overlay.jl", args.overlay, overlays[0])
    add("implementation/memory/profile_allocations.jl", args.profiler)
    add("implementation/memory/compare_memory.py", comparator, comparison["comparison_script_sha256"])
    add("implementation/memory/export_evidence.py", Path(__file__))
    dependencies = comparison["verifier_dependency_sha256"]
    if set(dependencies) != {"grid_common.py", "benchmark.py", "prepare.py"}:
        raise ValueError("Verifier dependency allowlist differs")
    for name, sha in dependencies.items():
        add("implementation/"+name, ROOT / name, sha)
    for name in ("test_compare_memory.py", "test_overlay.jl"):
        add("implementation/memory/"+name, ROOT / "memory" / name)
    for path in args.tests_output:
        if path.suffix not in (".txt", ".log") or path.stat().st_size > 4*1024*1024:
            raise ValueError("Expected bounded test stdout text")
        path.read_text(encoding="utf-8")
        add("tests/"+path.name, path)
    # Only the nine pinned configuration files needed by the included verifier.
    from prepare import CONFIGURATIONS
    for name, config in CONFIGURATIONS.items():
        add("implementation/plan/configs/"+name+".toml", ROOT / "plan/configs" / (name+".toml"), config[3])
    args.output.mkdir(parents=True, exist_ok=False)
    archive = args.output / "memory-evidence.tar.gz"
    deterministic_archive(archive, files, hashes)
    comparison_bytes = args.comparison.read_bytes()
    if hashlib.sha256(comparison_bytes).hexdigest() != hashes["comparison.json"]:
        raise ValueError("Comparison changed during export")
    (args.output / "comparison.json").write_bytes(comparison_bytes)
    report = dict(status="verified", cases=comparison["cases"],
        archive=archive.name, archive_sha256=digest(archive), archive_bytes=archive.stat().st_size,
        archive_files=len(files)+1, uncompressed_input_bytes=sum(path.stat().st_size for path in files.values()),
        comparison_sha256=hashes["comparison.json"], exporter_sha256=digest(Path(__file__)),
        contents="Derived case receipts, traces, allocation profiles, resources, jobs, test stdout, and exact implementation snapshots",
        recordings_included=False, deterministic_tar_metadata=True, gzip_mtime=0)
    (args.output / "report.json").write_bytes(serialized(report))
    index = {name: digest(args.output / name) for name in ("memory-evidence.tar.gz", "comparison.json", "report.json")}
    (args.output / "SHA256.json").write_bytes(serialized(index))
    print(f"Verified {report['archive_files']} archived files, {report['archive_bytes']} compressed bytes: {args.output}")


if __name__ == "__main__":
    main()
