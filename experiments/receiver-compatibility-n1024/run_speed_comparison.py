#!/usr/bin/env python3
"""Run the fixed-objective DARIA comparison offline, with durable case checkpoints.

Run under Linux/WSL; preparing a plan is also supported on Windows. The caller
may detach this controller. No download, package installation, or Git operation
occurs here, so loss of internet does not interrupt the benchmark.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import tomllib

ROOT = Path(__file__).resolve().parent
VARIANTS = ["speed_s1", "speed_s2", "speed_s5", "speed_s6"]
SCRIPTS = [
    "run_speed_comparison.py", "speed_compare.jl", "speed_analysis.py",
    "benchmark.jl", "fixtures.jl", "daria_adapter.jl", "run_julia.sh",
    "prepare_sources.py", "speed_s6_owned.jl", "speed_s6_owned_manifest.toml",
    "runtime_compatibility.jl", "Project.toml", "Manifest.toml",
]
SCRIPTS += sorted(path.name for path in ROOT.glob("daria_speed_*.jl"))
MANIFESTS = [
    "sources/daria/manifest.toml", "sources/decoder/manifest.json",
    "sources/rebecca/source_manifest.json",
    "sources/runtime/manifest.json",
]
PLAN_TABLES = (
    "source_hashes", "variant_source_hashes", "variant_implementation_source_hashes",
    "variant_effective_source_hashes", "variant_implementation_revisions",
)


def utc_now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def atomic_json(path, data):
    temporary = path.with_name(path.name + ".tmp")
    with temporary.open("w", encoding="utf-8", newline="\n") as stream:
        json.dump(data, stream, indent=2, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(path)


def comparison_cases():
    cases = []
    pilot_indices = {"p025": 0, "p05": 1, "p15": 2}
    for pilot in ("p15", "p05", "p025"):
        for capture in range(1, 5):
            for hydrophone in (2, 1, 3):
                index = (capture - 1 + hydrophone - 1 + pilot_indices[pilot] - 1) % 3
                snr = (0, 18, 30)[index]
                cases.append(dict(
                    case_id=f"{pilot}-snr{snr:02d}-red{capture}-h{hydrophone}-f01",
                    pilot=pilot, hydrophone=hydrophone, capture=capture,
                    snr_db=snr, frame=1,
                ))
    return cases


def source_inventory(root=ROOT):
    """Hash actual cached bytes as well as the manifests that pin their origin."""
    inventory = {}
    for relative in SCRIPTS + MANIFESTS:
        inventory[relative] = hashlib.sha256((root / relative).read_bytes()).hexdigest()
    for relative in MANIFESTS:
        manifest = root / relative
        data = (tomllib.loads(manifest.read_text(encoding="utf-8"))
                if manifest.suffix == ".toml"
                else json.loads(manifest.read_text(encoding="utf-8")))
        for item in data.get("sources", data.get("files", [])):
            target = (manifest.parent / item.get("file", item.get("path"))).resolve()
            if not target.is_relative_to(manifest.parent.resolve()):
                raise ValueError(f"Source cache escapes manifest directory: {target}")
            digest = hashlib.sha256(target.read_bytes()).hexdigest()
            if digest != item["sha256"]:
                raise ValueError(f"Source cache hash mismatch: {target}")
            inventory[target.relative_to(root.resolve()).as_posix()] = digest
    return inventory


def write_plan(path, plan):
    # This schema contains only scalar values, arrays of scalars, mappings,
    # and the cases table array. JSON string escaping is also valid TOML here.
    def scalar(value):
        return json.dumps(value, ensure_ascii=True)

    lines = []
    for key, value in plan.items():
        if key not in (*PLAN_TABLES, "cases"):
            lines.append(f"{key} = {scalar(value)}")
    for table in PLAN_TABLES:
        lines.append(f"\n[{table}]")
        for key, value in sorted(plan[table].items()):
            lines.append(f"{scalar(key)} = {scalar(value)}")
    for case in plan["cases"]:
        lines.append("\n[[cases]]")
        lines.extend(f"{key} = {scalar(value)}" for key, value in case.items())
    temporary = path.with_name(path.name + ".tmp")
    with temporary.open("w", encoding="utf-8", newline="\n") as stream:
        stream.write("\n".join(lines) + "\n")
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(path)


def implementation_provenance(variant_sources, root=ROOT):
    manifest = tomllib.loads((root / "speed_s6_owned_manifest.toml").read_text(encoding="utf-8"))
    for field in ("archive_source_sha256", "implementation_source_sha256", "effective_source_sha256"):
        value = manifest.get(field)
        if not isinstance(value, str) or len(value) != 64 or any(c not in "0123456789abcdef" for c in value):
            raise ValueError(f"Owned S6 manifest has invalid {field}")
    if manifest["archive_source_sha256"] != variant_sources["speed_s6"]:
        raise ValueError("Owned S6 manifest differs from the pinned archival S6 source")
    actual = hashlib.sha256((root / "speed_s6_owned.jl").read_bytes()).hexdigest()
    if manifest["implementation_source_sha256"] != actual:
        raise ValueError("Owned S6 helper hash differs from its manifest")
    implementations = dict(variant_sources, speed_s6=actual)
    effective = dict(variant_sources, speed_s6=manifest["effective_source_sha256"])
    revisions = {variant: "archived" for variant in VARIANTS}
    revisions["speed_s6"] = "s6_owned_cholmod_workspaces"
    inventory = {"experiments/receiver-compatibility-n1024/" + path.name:
                 hashlib.sha256(path.read_bytes()).hexdigest()
                 for path in sorted(root.glob("daria_speed_*.jl"))}
    if not inventory:
        raise ValueError("Missing existing-runner DARIA workspace helpers")
    for variant in ("speed_s1", "speed_s2"):
        digest = hashlib.sha256(variant_sources[variant].encode())
        for name, value in sorted(inventory.items()):
            digest.update(name.encode())
            digest.update(value.encode())
        implementations[variant] = effective[variant] = digest.hexdigest()
        revisions[variant] = "decode_owned_julia_workspaces"
    return implementations, effective, revisions


def prepare_plan(output, root=ROOT):
    cases = comparison_cases()
    manifest = tomllib.loads((root / "sources/daria/manifest.toml").read_text(encoding="utf-8"))
    variant_sources = {item["id"]: item["sha256"] for item in manifest["sources"]
                       if item["id"] in VARIANTS}
    if set(variant_sources) != set(VARIANTS):
        raise ValueError("DARIA manifest must pin all four comparison variants")
    implementation_hashes, effective_hashes, revisions = implementation_provenance(variant_sources, root)
    expected = dict(
        schema_version=1, run_id=output.name, iterations=50, repetitions=4,
        variants=VARIANTS, target_cases=len(cases),
        expected_case_ids=[case["case_id"] for case in cases],
        N=1024, rate_numerator=1, rate_denominator=4,
        early_stop_on_accepted=False, julia_threads=1,
        blas_threads=1, fftw_threads=1, heap_size_hint="1600M", soft_rss_limit_mib=2400,
        gc_policy="full_gc_and_allocator_trim_before_each_arm",
        source_hashes=source_inventory(root), variant_source_hashes=variant_sources,
        variant_implementation_source_hashes=implementation_hashes,
        variant_effective_source_hashes=effective_hashes,
        variant_implementation_revisions=revisions, cases=cases,
    )
    path = output / "plan.toml"
    if path.exists():
        plan = tomllib.loads(path.read_text(encoding="utf-8"))
        differing = [key for key, value in expected.items() if plan.get(key) != value]
        if differing:
            raise ValueError("Existing plan differs; use a new output directory: " + ", ".join(differing))
        return plan
    if (output / "cases").exists() and any((output / "cases").iterdir()):
        raise ValueError("Refusing to create a plan over existing case results")
    output.mkdir(parents=True, exist_ok=True)
    plan = dict(expected, created_utc=utc_now())
    write_plan(path, plan)
    return plan


def complete_cases(output, plan):
    expected = set(plan["expected_case_ids"])
    plan_sha256 = hashlib.sha256((output / "plan.toml").read_bytes()).hexdigest()
    complete = []
    for path in sorted((output / "cases").glob("*.toml")):
        receipt = tomllib.loads(path.read_text(encoding="utf-8"))
        case_id = receipt.get("case_id")
        if case_id not in expected or receipt.get("run_id") != plan["run_id"]:
            raise ValueError(f"Foreign receipt in output directory: {path}")
        if receipt.get("plan_sha256") != plan_sha256:
            raise ValueError(f"Receipt belongs to a different plan: {path}")
        if path.stem != case_id:
            raise ValueError(f"Receipt filename differs from case ID: {path}")
        if receipt.get("status") == "complete":
            rows = receipt.get("rows", [])
            keys = {(r.get("variant_id"), r.get("repetition")) for r in rows}
            wanted = {(variant, repetition) for variant in VARIANTS for repetition in range(1, 5)}
            if len(rows) != 16 or keys != wanted:
                raise ValueError(f"Completed receipt has incomplete repetitions: {path}")
            complete.append(case_id)
    return complete


def rss_mib(pid):
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) / 1024
    except FileNotFoundError:
        pass
    return 0.0


def stop_worker(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=15)


def analyze(output, root=ROOT):
    with (output / "analysis.log").open("a", encoding="utf-8") as log:
        return subprocess.run(
            [sys.executable, "-B", str(root / "speed_analysis.py"), "--input", str(output)],
            stdout=log, stderr=subprocess.STDOUT, check=False,
        ).returncode


def worker_environment(plan):
    environment = os.environ.copy()
    environment.update(JULIA_PKG_OFFLINE="true", JULIA_PKG_PRECOMPILE_AUTO="0",
                       JULIA_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1",
                       OMP_NUM_THREADS="1", FFTW_NUM_THREADS="1",
                       JULIA_HEAP_SIZE_HINT=plan["heap_size_hint"],
                       DARIA_SPEED_SOFT_RSS_MIB=str(plan["soft_rss_limit_mib"]))
    return environment


def run(output, plan, hard_rss_limit_mib=2800, root=ROOT):
    if os.name != "posix":
        raise ValueError("Run this controller inside Linux/WSL; --prepare-only works on Windows")
    import fcntl

    # flock releases automatically on process exit and prevents duplicate workers.
    with (output / "controller.lock").open("a+") as lock:
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise RuntimeError("Another controller is already running this comparison") from exc
        return run_locked(output, plan, hard_rss_limit_mib, root)


def run_locked(output, plan, hard_rss_limit_mib, root=ROOT):
    (output / "cases").mkdir(exist_ok=True)
    (output / "logs").mkdir(exist_ok=True)
    completed = complete_cases(output, plan)
    started = utc_now()
    state = dict(run_id=plan["run_id"], controller_pid=os.getpid(),
                 started_utc=started, target_cases=plan["target_cases"],
                 hard_rss_limit_mib=hard_rss_limit_mib, network_required=False)

    def heartbeat(status, **extra):
        state.update(status=status, updated_utc=utc_now(), completed_cases=len(completed), **extra)
        atomic_json(output / "status.json", state)

    failures = restarts_without_progress = attempts = 0
    process = None
    try:
        while len(completed) < plan["target_cases"]:
            if source_inventory(root) != plan["source_hashes"]:
                raise ValueError("Source files changed after the plan was frozen")
            attempts += 1
            if attempts > plan["target_cases"] + 3:
                raise RuntimeError("Worker restart limit exceeded")
            count_before = len(completed)
            log_path = output / "logs" / f"worker-{time.time_ns()}.log"
            environment = worker_environment(plan)
            memory_stopped = False
            with log_path.open("ab", buffering=0) as log:
                process = subprocess.Popen(
                    ["bash", str(root / "run_julia.sh"), str(root / "speed_compare.jl"),
                     "--plan", str(output / "plan.toml")],
                    cwd=root, env=environment, stdin=subprocess.DEVNULL,
                    stdout=log, stderr=subprocess.STDOUT,
                )
                heartbeat("running", worker_pid=process.pid, worker_log=str(log_path), attempt=attempts)
                while process.poll() is None:
                    rss = rss_mib(process.pid)
                    if rss > hard_rss_limit_mib:
                        memory_stopped = True
                        stop_worker(process)
                    new_completed = complete_cases(output, plan)
                    if new_completed != completed:
                        completed = new_completed
                        analysis_exit = analyze(output, root)
                        heartbeat("running", rss_mib=rss, analysis_exit_code=analysis_exit)
                    else:
                        heartbeat("running", rss_mib=rss)
                    if process.poll() is None:
                        time.sleep(10)
                code = process.wait()
            completed = complete_cases(output, plan)
            analysis_exit = analyze(output, root)
            heartbeat("between_workers", worker_pid=None, worker_exit_code=code,
                      memory_stopped=memory_stopped, analysis_exit_code=analysis_exit)
            if len(completed) == plan["target_cases"]:
                if code not in (0, 75):
                    raise RuntimeError(f"Worker exited {code} despite all case receipts being complete")
                break
            made_progress = len(completed) > count_before
            restarts_without_progress = 0 if made_progress else restarts_without_progress + 1
            if code != 75:
                failures += 1
            if failures >= 3 or restarts_without_progress >= 3:
                raise RuntimeError(f"Worker failed repeatedly (last exit {code}); see {log_path}")
            print(f"Restarting worker: {len(completed)}/{plan['target_cases']} cases; exit={code}", flush=True)
        analysis_exit = analyze(output, root)
        if analysis_exit:
            raise RuntimeError(f"Final analysis failed with exit code {analysis_exit}; see analysis.log")
        summary = json.loads((output / "summary.json").read_text(encoding="utf-8"))
        if summary.get("winner_eligible") is not True:
            raise RuntimeError("Final analysis rejected coverage or validation; see REPORT.md and summary.json")
        heartbeat("complete", worker_pid=None, completed_utc=utc_now(), analysis_exit_code=0)
        print(f"Complete: {len(completed)}/{plan['target_cases']} cases; {output / 'REPORT.md'}", flush=True)
        return 0
    except BaseException as exc:
        if process is not None:
            stop_worker(process)
        heartbeat("failed", worker_pid=None, error=f"{type(exc).__name__}: {exc}")
        analyze(output, root)
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--hard-rss-limit-mib", type=int, default=2800)
    args = parser.parse_args()
    if args.hard_rss_limit_mib < 512:
        parser.error("RSS limit must be at least 512 MiB")
    output = args.output.resolve()
    plan = prepare_plan(output)
    print(f"Verified offline plan: {output / 'plan.toml'} ({plan['target_cases']} cases)", flush=True)
    if not args.prepare_only:
        return run(output, plan, args.hard_rss_limit_mib)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
