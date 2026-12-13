#!/usr/bin/env python3
"""Supervise one immutable IRIS-BP assignment; never retry a failed case."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import tomllib

from prepare_iris_campaign import population, EXPORT_SHA256

HERE = Path(__file__).resolve().parent


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def utc():
    return datetime.now(timezone.utc).isoformat()


def read_toml(path):
    with Path(path).open("rb") as stream:
        return tomllib.load(stream)


def read_progress(path):
    for attempt in range(8):
        try:
            return read_toml(path)
        except (FileNotFoundError, tomllib.TOMLDecodeError):
            if attempt == 7:
                if not Path(path).exists():
                    return None
                raise
            time.sleep(.01)


def atomic_json(path, document):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump(document, stream, indent=2, sort_keys=True, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


@contextmanager
def exclusive_lock(path):
    """Keep the inode in place after close so competitors cannot bypass it."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a+b") as stream:
        if os.name == "nt":
            import msvcrt
            stream.seek(0, os.SEEK_END)
            if stream.tell() == 0:
                stream.write(b"\0")
                stream.flush()
            stream.seek(0)
            msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            yield stream.fileno()
        finally:
            if os.name == "nt":
                stream.seek(0)
                msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(stream.fileno(), fcntl.LOCK_UN)


def identity(args):
    require(re.fullmatch(r"[0-9a-f]{40}", args.source_commit), "Exact source commit required")
    require(re.fullmatch(r"[0-9a-f]{64}", args.reference_sha256), "Reference SHA-256 required")
    require(args.output.is_absolute() and args.reference_index.is_absolute(), "Use absolute output/reference paths")
    require(1 <= args.case_start <= args.case_end <= 9024, "Invalid case interval")
    require(args.max_new_cases >= 0, "Negative case limit")
    require(args.reference_sha256 == EXPORT_SHA256[args.hydrophone], "Unregistered reference export")
    require(digest(args.reference_index) == args.reference_sha256, "Reference export hash differs")
    refs = read_toml(args.reference_index)
    require(refs["metadata"]["hydrophone"] == args.hydrophone and refs["metadata"]["rate"] == "1/2"
            and refs["metadata"]["N"] == 1024, "Reference geometry differs")
    selected = population(args.hydrophone)[args.case_start-1:args.case_end]
    require(all(identifier in refs["cases"] for identifier in selected), "Selected cases lack canonical references")
    bundle = getattr(args, "input_bundle", None)
    bundle_pin = {}
    if bundle is not None:
        require(bundle.is_absolute() and bundle.is_dir(), "Input bundle path must be an absolute existing directory")
        completion = read_toml(bundle / "completion.toml")
        require(completion["status"] == "complete" and completion["hydrophone"] == args.hydrophone
                and completion["code_rate"] == .5 and completion["ofdm_n"] == 1024,
                "Canonical input bundle geometry differs")
        require(set(selected) <= set(completion["case_ids"]), "Input bundle lacks selected cases")
        bundle_pin = {name: digest(bundle / name) for name in ("completion.toml", "source-provenance.toml")
                      if (bundle / name).is_file()}
    return dict(schema_version=1, receiver="IRIS-BP", rate="1/2", N=1024,
                hydrophone=args.hydrophone, source_commit=args.source_commit,
                case_start=args.case_start, case_end=args.case_end, total_cases=len(selected),
                case_ids=selected, reference_index=str(args.reference_index),
                reference_sha256=args.reference_sha256, runner_dir=str(HERE),
                input_bundle="" if bundle is None else str(bundle), input_bundle_metadata_sha256=bundle_pin,
                source_sha256={name: digest(HERE / name) for name in
                               ("iris_controller.py", "iris_campaign.jl", "prepare_iris_campaign.py", "run_julia.sh")})


def worker_command(args):
    tail = ["--hydrophone", str(args.hydrophone), "--rate", "1/2", "--output", str(args.output),
            "--source-commit", args.source_commit, "--reference-index", str(args.reference_index),
            "--reference-sha256", args.reference_sha256, "--case-start", str(args.case_start),
            "--case-end", str(args.case_end), "--max-new-cases", str(args.max_new_cases)]
    if getattr(args, "input_bundle", None) is not None:
        tail += ["--input-bundle", str(args.input_bundle)]
    if os.name != "nt":
        return ["bash", str(HERE / "run_julia.sh"), "--depwarn=error", "iris_campaign.jl", *tail]
    julia = os.environ.get("JULIA_BIN") or shutil.which("julia")
    require(julia, "Julia 1.12.6 is required locally; no runtime download is permitted")
    project = os.environ.get("DARIA_JULIA_PROJECT", str(HERE))
    return [str(julia), "--startup-file=no", "--threads=1", f"--project={project}",
            "--depwarn=error", str(HERE / "iris_campaign.jl"), *tail]


def verify_artifacts(args, plan, complete):
    run_path = args.output / "run.toml"
    run = read_toml(run_path)
    require(run["source_commit"] == plan["source_commit"] and run["hydrophone"] == plan["hydrophone"]
            and run["rate"] == "1/2" and run["case_ids"] == plan["case_ids"], "Run registration differs")
    full_population = args.case_start == 1 and args.case_end == 9024
    range_record = dict(case_start=args.case_start, case_end=args.case_end, population_total_cases=9024,
                        total_cases=plan["total_cases"], scope="population" if full_population else "case_range",
                        canonical_population_sha256=hashlib.sha256(
                            ("\n".join(population(args.hydrophone)) + "\n").encode("ascii")).hexdigest())
    require(all(run.get(k) == v for k, v in range_record.items()) and run.get("population_complete") is False,
            "Run population registration differs")
    require(run["attempt_id"] == "IRIS-BP-R12-N1024-20261213-001"
            and run["reference_sha256"] == plan["reference_sha256"]
            and run["baseline_likelihood"] == "legacy" and run["native_strict_early_stopping"] is True
            and run["source_snapshot_before_decode"] is True, "Run profile/reference differs")
    require(bool(run["sources"]), "Missing source closure")
    for name, expected in plan["source_sha256"].items():
        binding = run["sources"].get("runner/" + name)
        require(binding is not None and binding["sha256"] == expected
                and Path(binding["path"]).resolve() == (HERE / name).resolve(),
                f"Missing/different registered source: {name}")
    for record in run["sources"].values():
        snapshot = (args.output / record["snapshot"]).resolve()
        require(snapshot.is_relative_to(args.output.resolve()) and snapshot.is_file(), "Source snapshot escapes output")
        require(digest(snapshot) == record["sha256"] == digest(record["path"]), "Source closure changed")
    run_hash = digest(run_path)
    receipt_dir, marker_dir = args.output / "cases", args.output / "case_completion"
    receipts = sorted(receipt_dir.iterdir()) if receipt_dir.exists() else []
    markers = sorted(marker_dir.iterdir()) if marker_dir.exists() else []
    require(all(p.is_file() and p.suffix == ".toml" for p in (*receipts, *markers)), "Unknown receipt/marker artifact")
    require({p.stem for p in receipts} == {p.stem for p in markers}, "Receipt/marker coverage differs")
    actual = set()
    population_indices = {identifier: index for index, identifier in enumerate(population(args.hydrophone), 1)}
    selected_ids = set(plan["case_ids"])
    for path in receipts:
        record = read_toml(path)
        identifier = path.stem
        require(identifier in selected_ids and record["case_id"] == identifier
                and record["status"] == "complete" and record["source_commit"] == plan["source_commit"]
                and record["run_sha256"] == run_hash, f"Foreign receipt: {identifier}")
        state = (args.output / record["state_path"]).resolve()
        require(state.is_relative_to(args.output.resolve()) and state.is_file(), "State path escapes output")
        require(state == (args.output / "states" / f"{identifier}.jls.gz").resolve(),
                "State path does not belong to its case")
        state_hash = digest(state)
        marker = read_toml(args.output / "case_completion" / f"{identifier}.toml")
        require(state_hash == record["state_sha256"] == marker["state_sha256"]
                and digest(path) == marker["receipt_sha256"] and marker["case_id"] == identifier
                and marker["run_sha256"] == run_hash
                and marker["population_case_index"] == population_indices[identifier]
                == record["population_case_index"], f"Corrupt checkpoint: {identifier}")
        actual.add(identifier)
    states_dir = args.output / "states"
    expected_states = {f"{identifier}.jls.gz" for identifier in actual}
    require((set(p.name for p in states_dir.iterdir()) if states_dir.exists() else set()) == expected_states,
            "Orphan/incomplete state artifacts")
    require(actual == set(plan["case_ids"][:len(actual)]), "Completed cases are not a contiguous prefix")
    progress = read_toml(args.output / "progress.toml")
    require(progress["completed_cases"] == len(actual) and progress["total_cases"] == plan["total_cases"],
            "Progress differs from authenticated receipt count")
    require(progress["source_commit"] == plan["source_commit"] and progress["hydrophone"] == args.hydrophone
            and progress["rate"] == "1/2" and progress["case_start"] == args.case_start
            and progress["case_end"] == args.case_end, "Progress belongs to a different assignment")
    require(all(progress.get(k) == v for k, v in range_record.items())
            and progress.get("population_complete") is (complete and full_population), "Progress population scope differs")
    if complete:
        final = read_toml(args.output / "completion.toml")
        require(actual == set(plan["case_ids"]) and final["status"] == "complete"
                and final["completed_cases"] == final["total_cases"] == plan["total_cases"]
                and final["source_commit"] == plan["source_commit"] and final["hydrophone"] == args.hydrophone
                and final["rate"] == "1/2"
                and final["run_sha256"] == run_hash
                and final["summary_sha256"] == digest(args.output / "summary.toml"), "Invalid completion")
        summary = read_toml(args.output / "summary.toml")
        require(all(final.get(k) == v and summary.get(k) == v for k, v in range_record.items())
                and final.get("population_complete") is full_population
                and summary.get("population_complete") is full_population, "Completion population scope differs")
        require(summary["status"] == "complete" and summary["source_commit"] == plan["source_commit"]
                and summary["run_sha256"] == run_hash and summary["hydrophone"] == args.hydrophone
                and summary["rate"] == "1/2" and summary["completed_cases"] == len(actual)
                and summary["total_cases"] == plan["total_cases"], "Foreign summary")
        expected_hashes = {p.stem: digest(p) for p in receipts}
        require(summary["case_receipt_sha256"] == expected_hashes, "Summary case inventory differs")
        rows = [read_toml(p) for p in receipts]
        totals = dict(cases=len(rows), payload_bits=sum(r["payload_bits"] for r in rows),
                      payload_errors=sum(r["payload_errors"] for r in rows),
                      strict_successes=sum(r["strict_accepted"] for r in rows),
                      false_accepts=sum(r["false_accept"] for r in rows),
                      exact_payloads=sum(r["payload_errors"] == 0 for r in rows))
        require(summary["totals"] == totals, "Summary totals differ from receipts")
    else:
        require(not (args.output / "completion.toml").exists(), "Incomplete run has a completion receipt")
    return len(actual)


def run(args):
    plan = identity(args)
    args.output.mkdir(parents=True, exist_ok=True)
    require(not (args.output / "STOP").exists(), "STOP exists; preserve it until explicit resume")
    require(not (args.output / "failure.toml").exists(), "Worker failure is preserved; do not retry silently")
    require(not (args.output / "controller_failure.json").exists(),
            "Controller failure is preserved; review before resuming")
    route_lock = Path(os.environ.get("DARIA_IRIS_NUMERICAL_LOCK",
                                   str(Path(tempfile.gettempdir()) / "jadejcade-r3-exclusive.lock")))
    with exclusive_lock(args.output / "controller.lock"), exclusive_lock(route_lock) as route_fd:
        plan_path = args.output / "controller_plan.json"
        if plan_path.exists():
            require(json.loads(plan_path.read_text()) == plan, "Immutable controller plan differs")
        else:
            atomic_json(plan_path, plan)
        env = dict(os.environ, JULIA_PKG_OFFLINE="true", JULIA_PKG_PRECOMPILE_AUTO="0",
                   JULIA_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1", OMP_NUM_THREADS="1",
                   FFTW_NUM_THREADS="1", MALLOC_ARENA_MAX="2")
        env.setdefault("DARIA_PYTHON", sys.executable)
        command = worker_command(args)
        launch = dict(started_utc=utc(), hostname=socket.gethostname(), controller_pid=os.getpid(),
                      command=command, max_new_cases=args.max_new_cases,
                      controller_plan_sha256=digest(plan_path), numerical_lock=str(route_lock))
        atomic_json(args.output / "controller_launch.json", launch)
        requested_stop = False
        def request_stop(signum, frame):
            nonlocal requested_stop
            requested_stop = True
            with (args.output / "STOP").open("a", encoding="utf-8") as stream:
                stream.write(f"Controller signal {signum} at {utc()}\n")
        previous = {sig: signal.signal(sig, request_stop) for sig in (signal.SIGTERM, signal.SIGINT)}
        child = None
        try:
            with (args.output / "worker.log").open("a", encoding="utf-8") as log:
                kwargs = {"pass_fds": (route_fd,)} if os.name != "nt" else {}
                child = subprocess.Popen(command, cwd=HERE, env=env, stdout=log, stderr=subprocess.STDOUT, **kwargs)
                launch["worker_pid"] = child.pid
                atomic_json(args.output / "controller_launch.json", launch)
                while child.poll() is None:
                    progress_path = args.output / "progress.toml"
                    progress = read_progress(progress_path)
                    atomic_json(args.output / "status.json", dict(state="stopping" if requested_stop else "running",
                        updated_utc=utc(), hostname=socket.gethostname(), worker_pid=child.pid,
                        source_commit=args.source_commit, hydrophone=args.hydrophone, rate="1/2", progress=progress))
                    time.sleep(2)
                require(child.returncode == 0, f"Worker exited {child.returncode}; inspect preserved worker.log/failure.toml")
            progress = read_toml(args.output / "progress.toml")
            require(progress["status"] in ("complete", "paused"), "Worker exit lacks a terminal receipt")
            count = verify_artifacts(args, plan, progress["status"] == "complete")
            result = dict(state=progress["status"], updated_utc=utc(), completed_cases=count,
                          total_cases=plan["total_cases"], population_total_cases=9024,
                          population_complete=progress["status"] == "complete" and plan["total_cases"] == 9024,
                          source_commit=args.source_commit, hydrophone=args.hydrophone, rate="1/2",
                          authenticated_case_state_hashes=True, worker_exit_code=child.returncode)
            atomic_json(args.output / "status.json", result)
            print(json.dumps(result))
        except BaseException as error:
            if child is not None and child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            atomic_json(args.output / "controller_failure.json", dict(state="failed", updated_utc=utc(),
                error=repr(error), source_commit=args.source_commit, hydrophone=args.hydrophone,
                worker_exit_code=None if child is None else child.returncode))
            raise
        finally:
            for sig, handler in previous.items():
                signal.signal(sig, handler)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hydrophone", type=int, choices=(1, 2, 3), required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--reference-index", type=Path, required=True)
    parser.add_argument("--reference-sha256", required=True)
    parser.add_argument("--input-bundle", type=Path)
    parser.add_argument("--case-start", type=int, default=1)
    parser.add_argument("--case-end", type=int, default=9024)
    parser.add_argument("--max-new-cases", type=int, default=0)
    parser.add_argument("--check-only", action="store_true")
    options = parser.parse_args()
    if options.check_only:
        checked = identity(options)
        print(json.dumps(dict(status="pass", receiver_runs=0, hydrophone=options.hydrophone,
                              case_start=options.case_start, case_end=options.case_end,
                              total_cases=checked["total_cases"], source_commit=options.source_commit,
                              reference_sha256=options.reference_sha256)))
    else:
        run(options)
