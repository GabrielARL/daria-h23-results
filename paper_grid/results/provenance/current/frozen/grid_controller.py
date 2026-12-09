#!/usr/bin/env python3
"""EXP-04: one worker, bounded chunks, durable per-case receipts, fail-stop."""
import argparse
from collections import Counter
import fcntl
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time
import tomllib
import uuid

from benchmark import ANCHORS, SOURCE_COMMIT, PLAN_SHA, digest, write_json
from grid_common import ROOT, case_name, read_case, write_job
from continuation import current_worker_overlays, freeze_prior, load_prior_cases, merge_cases
from prepare import jobs

NO_TIMING = {"decode_seconds", "allocated_bytes", "case_seconds", "rss_after_case_kib", "rss_after_gc_kib"}
BENCHMARK_METADATA = {"historical_anchor_verified", "warmup"}


def compare_gate_row(reference, row):
    """Require every scientific benchmark field; omit benchmark bookkeeping and resources."""
    for field, value in reference.items():
        if field not in NO_TIMING | BENCHMARK_METADATA and (field not in row or row[field] != value):
            raise ValueError("Worker differs from benchmark: " + field)


def verify_deployment(root):
    manifest = json.loads((root / "deployment.json").read_text())
    for name, sha in manifest["files"].items():
        path = (root / "frozen" / name).resolve()
        if not path.is_relative_to((root / "frozen").resolve()) or digest(path) != sha:
            raise ValueError("Deployed source changed: " + name)
    return manifest


def load_cases(case_root, worker_sha=None, worker_overlays=None):
    found = {}
    if not case_root.exists():
        return found
    for curve in sorted(case_root.iterdir()):
        if not curve.is_dir():
            raise ValueError("Unexpected case-root entry")
        for directory in sorted(curve.iterdir()):
            if not directory.is_dir():
                raise ValueError("Unexpected curve entry")
            row = read_case(directory, worker_sha, worker_overlays)
            if row is None:
                continue
            key = (row["curve_id"], row["frame"], int(row["snr_db"]))
            if key in found or directory.name != case_name(key[1], key[2]) or curve.name != key[0]:
                raise ValueError("Duplicate or misplaced case")
            found[key] = row
    return found


def make_status(done, state, active=None, error=None):
    counts = Counter(r["origin"] for r in done.values())
    eligible = sum(r["numerical_status"] == "passed" for r in done.values())
    return dict(approval="EXP-04", host_approval="EXP-04-HOST", status=state,
                planned_cases=81216, completed_cases=len(done), imported_cases=counts["import"],
                new_cases=counts["new"], ber_eligible_cases=eligible,
                numerically_ineligible_cases=len(done)-eligible, active=active, error=error,
                updated_unix=time.time(), workers=1, maximum_updates=50)


def batches(done, width=8):
    for job in jobs():
        for first in range(1, 48, width):
            cases = [[f, s] for f in range(first, min(first+width, 48)) for s in range(0, 31, 2)
                     if (job["curve_id"], f, s) not in done]
            if cases:
                yield dict(job, cases=cases)


def worker_command(config, job_path, case_root, resource):
    return ["/usr/bin/time", "-v", "-o", str(resource), config["julia"],
            "--startup-file=no", "--history-file=no", "--threads=1", "--heap-size-hint=3G",
            "--project=" + config["source"], str(ROOT / "grid_worker.jl"), config["source"],
            config["data_root"], str(job_path), str(case_root)]


def run_worker(root, config, jobs_to_run, case_root, done, stage):
    verify_deployment(root)
    if shutil.disk_usage(root).free < 15 * 1024**3:
        raise RuntimeError("Less than 15 GiB disk headroom; stopped before next chunk")
    worker_sha = digest(ROOT / "grid_worker.jl")
    worker_overlays = current_worker_overlays(root)
    token = stage + "-" + uuid.uuid4().hex[:12]
    job_path = root / "jobs" / (token + ".toml")
    write_job(job_path, jobs_to_run, worker_sha)
    env = os.environ.copy()
    env.update({name: "1" for name in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS", "MKL_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS")})
    env.update(PAPER_FILL_SOURCE_BASE=SOURCE_COMMIT, JULIA_PKG_PRECOMPILE_AUTO="0", LC_ALL="C",
               PAPER_FILL_CONFIG_ROOT=str(ROOT / "plan/configs"))
    expected = [(j["curve_id"], f, s) for j in jobs_to_run for f, s in j["cases"]]
    # Uncommitted case directories are retained separately before a retry.
    for key in expected:
        path = case_root / key[0] / case_name(key[1], key[2])
        if path.exists():
            if read_case(path, worker_sha, worker_overlays) is not None:
                raise ValueError("Refusing to rerun a committed case")
            backup = root / "interrupted" / (key[0] + "-" + path.name + "-" + token)
            shutil.move(str(path), backup)
    active = dict(job_id=token, curves=[j["curve_id"] for j in jobs_to_run], cases=len(expected), stage=stage)
    write_json(root / "status.json", make_status(done, stage, active))
    print(json.dumps(active), flush=True)
    started = time.monotonic()
    seen = set()
    with (root / "logs" / (token + ".log")).open("x") as log:
        process = subprocess.Popen(worker_command(config, job_path, case_root, root / "logs" / (token + ".resources.txt")),
            cwd=config["source"], env=env, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            while process.poll() is None:
                if time.monotonic() - started > 1800:
                    raise TimeoutError("Chunk exceeded 30 minutes")
                for key in expected:
                    if key in seen:
                        continue
                    path = case_root / key[0] / case_name(key[1], key[2])
                    if not (path / "completion.toml").exists():
                        continue
                    row = read_case(path, worker_sha, worker_overlays)
                    if stage == "running":
                        if key in done:
                            raise ValueError("Worker duplicated existing case")
                        done[key] = row
                    seen.add(key)
                active.update(worker_pid=process.pid, committed_in_chunk=len(seen))
                write_json(root / "status.json", make_status(done, stage, active))
                time.sleep(5)
            if process.returncode:
                raise RuntimeError(f"Worker {token} exited {process.returncode}; inspect its retained log")
        except BaseException:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
            raise
    receipt = tomllib.loads(Path(str(job_path) + ".completion.toml").read_text())
    if receipt["status"] != "complete" or receipt["cases"] != len(expected) or receipt["job_sha256"] != digest(job_path):
        raise ValueError("Chunk receipt differs")
    for key in expected:
        row = read_case(case_root / key[0] / case_name(key[1], key[2]), worker_sha, worker_overlays)
        if row is None:
            raise ValueError("Chunk lacks committed case")
        if stage == "running":
            done[key] = row
    verify_deployment(root)
    return job_path


def gate(root, config, done):
    path = root / "gate.json"
    worker_sha = digest(ROOT / "grid_worker.jl")
    worker_overlays = current_worker_overlays(root)
    if path.exists():
        record = json.loads(path.read_text())
        if (record["status"] != "passed" or record["worker_sha256"] != worker_sha or
                record.get("memory_overlay_sha256", "") != worker_overlays[worker_sha]):
            raise ValueError("Worker validation gate differs")
        # Reauthenticate both gate and benchmark records on every resume.
    else:
        selected = []
        completed = load_cases(root / "gate_cases", worker_sha, worker_overlays)
        historical = tomllib.loads((Path(config["historical_run"]) / "plan/manifest.toml").read_text())
        baselines = {j["curve_id"]: j for j in historical["jobs"]}
        for job in jobs():
            if job["curve_id"] in ANCHORS:
                prior = baselines[job["curve_id"]]
                pending = [[f, s] for f, s in ((1,18), (1,0), (1,30), (2,0), (2,18), (2,30))
                           if (job["curve_id"], f, s) not in completed]
                if pending:
                    selected.append(dict(job, cases=pending, baseline_packet=prior["baseline_packet"],
                                         baseline_hashes=prior["baseline_hashes"]))
        if selected:
            run_worker(root, config, selected, root / "gate_cases", done, "validating_worker")
    rows = load_cases(root / "gate_cases", worker_sha, worker_overlays)
    if len(rows) != 18:
        raise ValueError("Worker gate coverage differs")
    for key, row in rows.items():
        reference_path = Path(config["warm_output"]) / "cases" / key[0] / case_name(key[1], key[2]) / "completion.toml"
        reference = tomllib.loads(reference_path.read_text())
        trace = reference_path.with_name("trace.json")
        if digest(trace) != reference["trace_sha256"]:
            raise ValueError("Benchmark trace changed")
        compare_gate_row(reference, row)
    if not path.exists():
        write_json(path, dict(status="passed", cases=18, worker_sha256=worker_sha,
                             memory_overlay_sha256=worker_overlays[worker_sha],
                             warm_report_sha256=config["warm_report_sha256"], verified_unix=time.time()))


def run(root):
    root = root.resolve()
    verify_deployment(root)
    config = json.loads((root / "execution.json").read_text())
    if ROOT != root / "frozen":
        raise ValueError("Run the deployed controller, not the mutable checkout")
    if digest(Path(config["warm_output"]) / "report.json") != config["warm_report_sha256"]:
        raise ValueError("Benchmark report changed")
    plan_path = Path(config["historical_run"]) / "plan/manifest.toml"
    if digest(plan_path) != PLAN_SHA:
        raise ValueError("Historical baseline plan changed")
    baselines = {j["curve_id"]: j for j in tomllib.loads(plan_path.read_text())["jobs"]}
    lock = (root / "controller.lock").open("a+")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    worker_sha = digest(ROOT / "grid_worker.jl")
    done = load_cases(Path(config["imports"]) / "cases")
    merge_cases(done, load_prior_cases(root, config))
    new = load_cases(root / "cases", worker_sha, current_worker_overlays(root))
    merge_cases(done, new)
    try:
        gate(root, config, done)
        write_json(root / "records.json", list(done.values()))
        write_json(root / "status.json", make_status(done, "running"))
        subprocess.run([config["python"], "-B", str(ROOT / "publish_grid.py"), "--root", str(root)], check=True)
        for job in batches(done):
            prior = baselines.get(job["curve_id"])
            if prior:
                job.update(baseline_packet=prior["baseline_packet"], baseline_hashes=prior["baseline_hashes"])
            run_worker(root, config, [job], root / "cases", done, "running")
            write_json(root / "status.json", make_status(done, "running"))
            if sum(k[0] == job["curve_id"] for k in done) == 752:
                write_json(root / "records.json", list(done.values()))
                subprocess.run([config["python"], "-B", str(ROOT / "publish_grid.py"), "--root", str(root)], check=True)
        if len(done) != 81216:
            raise ValueError("Final grid coverage differs")
        write_json(root / "status.json", make_status(done, "complete"))
        write_json(root / "records.json", list(done.values()))
        subprocess.run([config["python"], "-B", str(ROOT / "publish_grid.py"), "--root", str(root), "--final"], check=True)
    except BaseException as error:
        write_json(root / "status.json", make_status(done, "stopped_on_error", error=str(error)))
        raise


def validate_memory_report(data, source_root):
    report = json.loads(data)
    candidate = report.get("provenance", {}).get("candidate", {})
    if (report.get("status") != "passed" or report.get("cases") != 18 or
            report.get("full_trace_byte_identity") is not True or
            report.get("exact_scientific_receipts") is not True):
        raise ValueError("Memory validation requires 18 exact cases and a passed comparison")
    if candidate.get("worker_sha256") != digest(source_root / "grid_worker.jl"):
        raise ValueError("Memory validation candidate worker differs")
    if candidate.get("memory_overlay_sha256") != [digest(source_root / "memory_overlay.jl")]:
        raise ValueError("Memory validation candidate overlay differs")
    if candidate.get("source", {}).get("commit") != SOURCE_COMMIT:
        raise ValueError("Memory validation candidate receiver source differs")


def deploy(args):
    warm = json.loads((args.warm_output / "report.json").read_text())
    if warm["status"] != "passed" or warm["cases"] != 18:
        raise ValueError("Resource benchmark gate not passed")
    imports = json.loads((args.imports / "imports.json").read_text())
    if imports["source_commit"] != SOURCE_COMMIT:
        raise ValueError("Import source differs")
    memory_report = getattr(args, "memory_report", None)
    memory_data = None
    if (ROOT / "memory_overlay.jl").exists():
        if memory_report is None:
            raise ValueError("--memory-report is required when a memory overlay is present")
        memory_data = memory_report.read_bytes()
        validate_memory_report(memory_data, ROOT)
    elif memory_report is not None:
        raise ValueError("A memory report requires a matching memory overlay")
    root = args.root.resolve()
    root.mkdir(parents=True, exist_ok=False)
    frozen = root / "frozen"
    frozen.mkdir()
    for path in sorted(ROOT.glob("*.py")) + sorted(ROOT.glob("*.jl")):
        shutil.copyfile(path, frozen / path.name)
    shutil.copytree(ROOT / "plan", frozen / "plan")
    shutil.copyfile(ROOT / "experiment.json", frozen / "experiment.json")
    if memory_data is not None:
        validate_memory_report(memory_data, frozen)
        (frozen / "memory_validation.json").write_bytes(memory_data)
    prior_runs = []
    for i, prior in enumerate(getattr(args, "prior_run", [])):
        relative = "prior_runs/" + str(i + 1)
        freeze_prior(prior, frozen / relative)
        prior_runs.append(dict(root=str(prior.resolve()), evidence=relative))
    manifest = {str(p.relative_to(frozen)): digest(p) for p in sorted(frozen.rglob("*")) if p.is_file()}
    write_json(root / "deployment.json", dict(files=manifest, source_commit=SOURCE_COMMIT,
        archive_commit=subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip()))
    for name in ("jobs", "logs", "cases", "interrupted", "gate_cases"):
        (root / name).mkdir()
    config = {name: str(getattr(args, name).resolve()) for name in (
        "source", "data_root", "julia", "warm_output", "historical_run", "imports", "publish_repo")}
    config.update(python="/usr/bin/python3.11", plot_python="/usr/bin/python3",
                  warm_report_sha256=digest(args.warm_output / "report.json"), prior_runs=prior_runs)
    write_json(root / "execution.json", config)
    write_json(root / "status.json", dict(status="prepared", approval="EXP-04", host_approval="EXP-04-HOST",
        planned_cases=81216, imported_cases=imports["imported_cases"], new_cases=0, workers=1))
    print(root / "frozen/grid_controller.py")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    setup = sub.add_parser("deploy")
    for name in ("root", "source", "data-root", "julia", "warm-output", "historical-run", "imports", "publish-repo"):
        setup.add_argument("--" + name, type=Path, required=True)
    setup.add_argument("--prior-run", type=Path, action="append", default=[])
    setup.add_argument("--memory-report", type=Path)
    execute = sub.add_parser("run")
    execute.add_argument("--root", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "deploy":
        deploy(args)
    else:
        run(args.root)


if __name__ == "__main__":
    main()
