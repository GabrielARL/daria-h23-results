#!/usr/bin/env python3
"""Inspect or run the joint-gradient Red12 queue."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
PLAN = HERE / "plan.json"
RECEIVERS = ("receiver6", "joint_cwz")
RECEIVER_ALIASES = {
    "joint_cz": "receiver6",
    "joint-cz": "receiver6",
    "joint_CZ": "receiver6",
}
OWNERS = {"gabiel-thinkpad-l440": 1, "desktop-18to2oc": 2, "desktop-biiaja2": 3}
KNOWN_MACHINES = {"gabiel-ThinkPad-L440", "DESKTOP-18TO2OC", "DESKTOP-BIIAJA2"}
SOURCE_COPY_EXCLUDES = (
    "paper/",
    "experiments/joint_gradient_red12/results/",
)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def normalized_sha(path):
    return hashlib.sha256(Path(path).read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, value):
    path = Path(path)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")
    temporary.replace(path)


def include_source_file(name):
    normalized = name.replace("\\", "/")
    return not any(normalized.startswith(prefix) for prefix in SOURCE_COPY_EXCLUDES)


def parse_list(value, allowed, kind, aliases=None):
    if value is None:
        return tuple(allowed)
    aliases = aliases or {}
    items = tuple(aliases.get(item.strip(), item.strip()) for item in value.split(",") if item.strip())
    if len(items) != len(set(items)):
        raise argparse.ArgumentTypeError(f"duplicate {kind}")
    unknown = sorted(set(items) - set(allowed))
    if unknown:
        raise argparse.ArgumentTypeError(f"unknown {kind}: {', '.join(unknown)}")
    return items


def parse_ints(value, allowed, kind):
    if value is None:
        return tuple(allowed)
    try:
        items = tuple(int(item.strip()) for item in value.split(",") if item.strip())
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"{kind} must be comma-separated integers") from exc
    if len(items) != len(set(items)):
        raise argparse.ArgumentTypeError(f"duplicate {kind}")
    unknown = sorted(set(items) - set(allowed))
    if unknown:
        raise argparse.ArgumentTypeError(f"unknown {kind}: {unknown}")
    return items


def check_sources(plan, root=ROOT):
    for name, digest in plan["source_sha256"].items():
        path = root / name
        if not path.is_file():
            raise ValueError("missing pinned source: " + name)
        if normalized_sha(path) != digest:
            raise ValueError("source differs from joint-gradient Red12 assignment: " + name)


def plan_configurations(plan):
    return tuple(plan["configurations"])


def plan_receivers(plan):
    return tuple(plan["receivers"])


def check_plan(plan):
    import itertools
    if plan["study"] != "joint_gradient_red12" or plan["status"] != "queued":
        raise ValueError("wrong joint-gradient Red12 plan")
    configs = plan_configurations(plan)
    receivers = plan_receivers(plan)
    if not receivers or set(receivers) - set(RECEIVERS):
        raise ValueError("wrong receiver set")
    actual = [(j["configuration"], j["capture"], j["hydrophone"], j["receiver"]) for j in plan["jobs"]]
    allowed = set(itertools.product(configs, range(1, 5), range(1, 4), receivers))
    matrix_policy = plan.get("matrix_policy", "full_cartesian")
    if matrix_policy == "full_cartesian":
        expected = allowed
    elif matrix_policy == "explicit_jobs":
        expected = set(actual)
        if not expected or not expected <= allowed:
            raise ValueError("explicit job is outside the declared matrix")
        if {item[0] for item in expected} != set(configs):
            raise ValueError("explicit plan has an unused configuration")
    else:
        raise ValueError("unknown matrix policy")
    total_jobs = int(plan["total_jobs"])
    if len(actual) != total_jobs or len(set(actual)) != total_jobs or set(actual) != expected:
        raise ValueError("wrong job matrix")
    if len({j["id"] for j in plan["jobs"]}) != total_jobs:
        raise ValueError("duplicate job IDs")
    frames = int(plan["frames"])
    snr_db = list(plan["snr_db"])
    evaluations_per_job = frames * len(snr_db)
    if frames <= 0 or not snr_db:
        raise ValueError("empty frame/SNR matrix")
    for job in plan["jobs"]:
        if job["machine"] not in KNOWN_MACHINES:
            raise ValueError("job assigned to unknown machine")
        if (job["receiver_evaluations"] != evaluations_per_job or
                job["frames"] != frames or job["snr_db"] != snr_db):
            raise ValueError("wrong job dimensions")
    if plan["receiver_evaluations"] != total_jobs * evaluations_per_job:
        raise ValueError("wrong evaluation count")
    check_sources(plan)


def resolve_plan(path):
    path = Path(path).expanduser()
    if not path.is_absolute():
        path = (Path.cwd() / path).resolve()
    return path


def load_plan(path=PLAN):
    plan_path = resolve_plan(path)
    plan = read_json(plan_path)
    check_plan(plan)
    return plan, plan_path


def selected_jobs(plan, hydrophone, configs, captures, receivers, nfft_values):
    selected = []
    for job in plan["jobs"]:
        if job["hydrophone"] == hydrophone and job["configuration"] in configs and job["capture"] in captures and job["receiver"] in receivers and job["nfft"] in nfft_values:
            selected.append(job)
    return selected


def copy_jobs(jobs):
    return [dict(job, status="queued") for job in jobs]


def published_job_ids(package):
    if package is None:
        return set()
    jobs_dir = Path(package) / "jobs"
    if not jobs_dir.is_dir():
        return set()
    return {path.name for path in jobs_dir.iterdir() if (path / "completion.json").is_file()}


def launch(plan, plan_path, args):
    hydrophone = args.hydrophone or OWNERS.get(socket.gethostname().lower())
    if hydrophone is None:
        raise ValueError("unknown machine; specify --hydrophone")
    configs = parse_list(args.configs, plan_configurations(plan), "configuration")
    captures = parse_ints(args.captures, (1, 2, 3, 4), "capture")
    receivers = parse_list(args.receivers, plan_receivers(plan), "receiver", RECEIVER_ALIASES)
    nfft_values = parse_ints(args.nfft, tuple(plan["nfft_values"]), "N")
    jobs = selected_jobs(plan, hydrophone, configs, captures, receivers, nfft_values)
    skipped = sorted(set(job["id"] for job in jobs) & published_job_ids(args.skip_published))
    if skipped:
        jobs = [job for job in jobs if job["id"] not in set(skipped)]
    if not jobs:
        raise ValueError("selection has no unpublished jobs")
    output = args.output.expanduser().resolve()
    data = args.data_dir.expanduser().resolve()
    if output == ROOT or ROOT in output.parents or output.exists():
        raise ValueError("output must be a new directory outside this checkout")
    check_sources(plan)
    for capture in range(1, 5):
        path = data / f"red_{capture}.mat"
        if not path.is_file() or path.is_symlink():
            raise ValueError(f"missing regular input: {path}")
        if sha(path) != plan["input_sha256"][path.name]:
            raise ValueError(f"input hash differs: {path}")
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    dirty = subprocess.check_output(["git", "status", "--porcelain=v1", "--untracked-files=all"], cwd=ROOT, text=True)
    output.mkdir(parents=True)
    dirty_file = output / "source_dirty_state.txt"
    dirty_file.write_text(dirty, encoding="utf-8")
    dirty_notice = (
        "stored in source_dirty_state.txt; "
        f"sha256={sha(dirty_file)}; bytes={dirty_file.stat().st_size}"
    )
    source = output / "source" / "JunaV2"
    source.mkdir(parents=True)
    paths = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    paths += [str(p.relative_to(ROOT)) for p in HERE.rglob("*") if p.is_file()]
    paths += list(plan["source_sha256"])
    hashes = {}
    for name in sorted(n for n in set(filter(None, paths)) if include_source_file(n)):
        origin = ROOT / name
        if not origin.is_file():
            continue
        target = source / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(origin, target)
        hashes[name] = sha(target)
    check_sources(plan, source)
    state = {
        "created_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "pid": os.getpid(),
        "machine": socket.gethostname(),
        "study": "joint_gradient_red12",
        "source_commit": commit,
        "source_dirty_state": dirty,
        "source_dirty_state_file": str(dirty_file),
        "source_dirty_state_sha256": sha(dirty_file),
        "source_sha256": hashes,
        "scope": "smoke" if args.smoke else "full",
        "hydrophone": hydrophone,
        "configurations": list(configs),
        "captures": list(captures),
        "receivers": list(receivers),
        "nfft_values": list(nfft_values),
        "plan_file": str(plan_path),
        "plan_total_jobs": int(plan["total_jobs"]),
        "plan_receiver_evaluations": int(plan["receiver_evaluations"]),
        "plan_package_root": plan.get("package_root"),
        "plan_sha256": sha(plan_path),
        "skip_published_package": str(args.skip_published) if args.skip_published else None,
        "skipped_published_jobs": skipped,
        "data_dir": str(data),
        "source": str(source),
        "jobs": copy_jobs(jobs),
        "status": "preparing",
    }
    write_json(output / "queue.json", state)
    environment = output / "environment"
    environment.mkdir()
    shutil.copy2(source / "experiments/receiver_diagnostics/Project.toml", environment / "Project.toml")
    env = os.environ.copy()
    env.update(JULIA_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1", OMP_NUM_THREADS="1",
               JUNA_CORE_ROOT=str(source / "JunaCore"), PYTHONDONTWRITEBYTECODE="1",
               JUNA_JOINT_GRADIENT_RED12_SOURCE_COMMIT=commit,
               JUNA_JOINT_GRADIENT_RED12_SOURCE_DIRTY=dirty_notice)
    setup = "using Pkg; Pkg.develop(path=ARGS[1]); Pkg.instantiate()"
    try:
        with (output / "setup.log").open("w", encoding="utf-8") as log:
            subprocess.run([args.julia, "--startup-file=no", f"--project={environment}", "-e", setup,
                            str(source / "JunaCore")], env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
        state["status"] = "running"
        write_json(output / "queue.json", state)
        for job in state["jobs"]:
            job["status"] = "running"
            job["started_utc"] = dt.datetime.now(dt.timezone.utc).isoformat()
            write_json(output / "queue.json", state)
            destination = output / "results" / job["id"]
            command = [args.julia, "--startup-file=no", f"--project={environment}",
                       str(source / "experiments/joint_gradient_red12/run.jl"),
                       str(source / f"experiments/two_lfm/configs/{job['configuration']}.toml"),
                       str(data), str(destination), str(job["capture"]), str(job["hydrophone"]), job["receiver"]]
            if args.smoke:
                command.append("--smoke")
            job["command"] = command
            write_json(output / "queue.json", state)
            with (output / f"{job['id']}.log").open("w", encoding="utf-8") as log:
                subprocess.run(command, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
                subprocess.run([sys.executable, "-B", str(source / "experiments/joint_gradient_red12/validate.py"), str(destination)],
                               env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
            job["status"] = "validated"
            job["finished_utc"] = dt.datetime.now(dt.timezone.utc).isoformat()
            write_json(output / "queue.json", state)
        state["status"] = "complete"
    except BaseException as exc:
        state["status"] = "failed"
        state["error"] = str(exc)
        for job in state["jobs"]:
            if job.get("status") == "running":
                job["status"] = "failed"
        raise
    finally:
        write_json(output / "queue.json", state)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", type=Path, default=PLAN, help="queue plan JSON; defaults to experiments/joint_gradient_red12/plan.json")
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--data-dir", type=Path)
    parser.add_argument("--julia", default="julia")
    parser.add_argument("--hydrophone", type=int, choices=(1, 2, 3))
    parser.add_argument("--configs", help="comma-separated configuration IDs")
    parser.add_argument("--captures", help="comma-separated Red capture numbers")
    parser.add_argument("--receivers", help="comma-separated receivers in the current plan")
    parser.add_argument("--nfft", help="comma-separated N values in the current plan")
    parser.add_argument("--skip-published", type=Path, help="result package whose completed jobs should be skipped")
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()
    plan, plan_path = load_plan(args.plan)
    if args.run:
        if args.output is None or args.data_dir is None:
            parser.error("--run requires --output and --data-dir")
        launch(plan, plan_path, args)
    else:
        print(json.dumps({
            "status": plan["status"],
            "study": plan["study"],
            "plan": str(plan_path),
            "package_root": plan.get("package_root"),
            "jobs": len(plan["jobs"]),
            "receiver_evaluations": plan["receiver_evaluations"],
            "assignments": plan["assignments"],
            "launch_requested": False,
        }, indent=2))


if __name__ == "__main__":
    main()
