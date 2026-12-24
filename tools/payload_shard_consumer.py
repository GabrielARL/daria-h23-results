#!/usr/bin/env python3
"""Host-bound WSL consumer of the sealed 24 December paired-input queue.

Parent numerical sources stay byte-identical. The new controller binds paths,
locks, owner scope, cross-host witnesses and storage before guarded execution.
"""
from __future__ import annotations

import argparse
import contextlib
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib

OWNER = "DESKTOP-BIIAJA2"
QUEUE_ID = "PAYLOAD-PILOT-FILL-3HOSTS-20261224-001"
RESERVE = 10 * 1024**3
INPUT_HASHES = ("payload_sha256", "transmitted_sha256", "replayed_sha256",
                "noise_sha256", "received_sha256", "corrected_sha256")
SCORES = ("payload_errors", "payload_bits", "syndrome", "crc_valid",
          "known_bits_valid", "strict_accepted", "word_sha256",
          "decoded_payload_sha256", "decoder_iterations")


def need(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def read(path):
    return json.loads(Path(path).read_bytes())


def toml(path):
    with Path(path).open("rb") as stream:
        return tomllib.load(stream)


def module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    obj = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(obj)
    return obj


def assignment(queue, host_alias="biiaja2"):
    Q = module(queue / "queue.py", "published_shard_queue")
    Q.verify(queue)
    assignment_file = queue / f"hosts/{host_alias}/assignment.json"
    a = read(assignment_file)
    need(a["queue_id"] == QUEUE_ID and
         a["input_cases"] == 4509 and a["receiver_evaluations"] == 9018,
         "Wrong shard population")
    need(digest(queue / a["case_csv"]) == a["case_csv_sha256"] and
         digest(queue / a["case_plan"]) == a["case_plan_sha256"],
         "Published owner cases changed")
    return a, assignment_file


def compare_witness_rows(rows, capsule):
    for row in rows:
        cid = row["case_id"]
        witness = capsule / "witness/cases" / cid
        original = toml(witness / "input.toml")
        need(row["input_hashes"] == {k: original[k] for k in INPUT_HASHES},
             "Cross-host input mismatch: " + cid)
        for key in ("configuration_sha256", "graph_sha256", "capture_sha256",
                    "snapshot", "payload_seed", "noise_seed", "reference_power", "noise_power"):
            need(row[key] == original[key], "Cross-host " + key + " mismatch: " + cid)
        for name in ("standard_ofdm", "partial_fft"):
            expected = toml(witness / (name + ".toml"))
            need(row["receiver_scores"][name] == {k: expected[k] for k in SCORES},
                 "Cross-host receiver score mismatch: " + cid + " " + name)


def source_entries(manifest, capsule, key):
    return [dict(path=str(capsule / row["path"]), sha256=row["sha256"], bytes=row["bytes"])
            for row in manifest[key]]


def prepare(args):
    need(sys.platform == "linux", "This consumer runs under WSL Linux")
    output, queue, capsule = (Path(x).resolve() for x in (args.output, args.queue, args.capsule))
    need(not output.exists(), "Use a new output directory; existing attempts are preserved")
    execution_host = os.environ.get("PAYLOAD_SHARD_WINDOWS_LOCK")
    need(execution_host, "Launch through the Windows host lock wrapper")
    a, queue_assignment_file = assignment(queue, args.host_alias)
    manifest = read(capsule / "CAPSULE_MANIFEST.json")
    for row in manifest["files"]:
        path = capsule / row["path"]
        need(path.is_file() and path.stat().st_size == row["bytes"] and digest(path) == row["sha256"],
             "Capsule extraction differs: " + row["path"])
    data = Path(args.data).resolve()
    captures = []
    for row in manifest["captures"]:
        path = data / ("red_%d.mat" % row["capture"])
        need(path.stat().st_size == row["bytes"] and digest(path) == row["sha256"], "Capture differs")
        captures.append(dict(capture=row["capture"], path=str(path), bytes=row["bytes"], sha256=row["sha256"]))
    need(shutil.disk_usage(output.parent).free >= RESERVE + 256*1024**2, "Insufficient preparation space")
    mem = {line.split(":")[0]: int(line.split()[1])*1024
           for line in Path("/proc/meminfo").read_text().splitlines()}
    need(mem["MemAvailable"] >= 4*1024**3, "At least 4 GiB available WSL RAM required")
    output.mkdir()
    shutil.copytree(capsule / "frozen", output / "frozen")
    shutil.copytree(capsule / "reference_source", output / "reference_source")
    shutil.copytree(capsule / "witness", output / "witness")
    shutil.copytree(queue, output / "queue", ignore=shutil.ignore_patterns("__pycache__", "capsule-offline-*"))
    adapter = output / "adapter"
    adapter.mkdir()
    for name in ("payload_shard_consumer.py", "payload_shard_guard.jl"):
        shutil.copy2(Path(__file__).with_name(name), adapter / name)
    P = module(output / "frozen/implementation/controller.py", "parent_control")
    C = P.C
    # Rebind the lock on this actual host. Never replace an existing inode.
    lock = Path("/tmp/jadejcade-r3-exclusive.lock")
    fd = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    os.close(fd)
    st = lock.stat()
    reference = toml(capsule / "frozen/provenance/reference_registration.toml")
    rebased = source_entries(manifest, output, "reference_source_map")
    reference.update(output_root=str(output), project_root=str(output / "frozen/project"),
                     package_root=str(output / "frozen/package"), source_root=str(output / "frozen/project"),
                     source_files=rebased, capture_files=captures, data_root=str(data))
    C.write_new(output / "reference-registration.toml", C.toml_bytes(reference))
    common = dict(schema_version=2, scope="payload_pilot_fill_fresh_complete_points",
        admitted_evidence_policy="fresh_complete_point", decoder_iterations=8, threads=1,
        automatic_retry=False, historical_sample_identity_verified=False,
        original_grid_source_sha256=P.C.ORIGINAL_GRID_SHA256, acquisition_mode="speed01",
        project_root=str(output / "frozen/project"), source_root=str(output / "frozen/project"),
        package_root=str(output / "frozen/package"), config_root=str(output / "frozen/configs"),
        implementation_root=str(output / "frozen/implementation"), data_root=str(data),
        julia=str(Path(args.julia).resolve()), lock_path=str(lock), lock_device=st.st_dev, lock_inode=st.st_ino,
        julia_sha256=digest(args.julia),
        minimum_free_disk_bytes=RESERVE, capture_files=captures,
        source_files=C.inventory(output / "frozen") + C.inventory(output / "reference_source") + C.inventory(adapter),
        reference_registration_path=str(output / "reference-registration.toml"),
        reference_registration_sha256=digest(output / "reference-registration.toml"),
        acquisition_file=str(output / "frozen/implementation/speed01_acquisition.jl"),
        acquisition_sha256=digest(output / "frozen/implementation/speed01_acquisition.jl"),
        gate_script_file=str(output / "frozen/implementation/generalized_gate.jl"),
        gate_script_sha256=digest(output / "frozen/implementation/generalized_gate.jl"))
    gates = toml(output / "witness/gate/cases.toml")["cases"]
    gate_root = output / "diagnostics"
    gate_root.mkdir()
    C.write_new(gate_root / "case-plan.toml", C.toml_bytes(dict(cases=gates)))
    gate_reg = dict(common, output_root=str(gate_root), input_cases=len(gates), receiver_decodes=2*len(gates),
        configurations=manifest["configurations"], case_plan_path=str(gate_root / "case-plan.toml"),
        case_plan_sha256=digest(gate_root / "case-plan.toml"))
    C.write_new(gate_root / "registration.toml", C.toml_bytes(gate_reg))
    assigned = toml(queue / a["case_plan"])["cases"]
    shutil.copy2(queue / a["case_plan"], output / "case-plan.toml")
    names = {row["configuration"] for row in assigned}
    assignment_file = output / "queue" / queue_assignment_file.relative_to(queue)
    reg = dict(common, output_root=str(output), owner=a["owner"], assignment_owner=a["owner"],
        execution_host=execution_host, host_alias=args.host_alias,
        input_cases=a["input_cases"], receiver_decodes=a["receiver_evaluations"],
        configurations=[x for x in manifest["configurations"] if x["configuration"] in names],
        case_plan_path=str(output / "case-plan.toml"), case_plan_sha256=a["case_plan_sha256"],
        assignment_case_plan_sha256=a["case_plan_sha256"], assignment_file=str(assignment_file),
        assignment_sha256=digest(assignment_file))
    C.write_new(output / "registration.toml", C.toml_bytes(reg))
    C.save_new(output / "host-ack.json", dict(owner=a["owner"], assignment_owner=a["owner"],
        execution_host=execution_host, host_alias=args.host_alias,
        assignment_sha256=reg["assignment_sha256"], case_plan_sha256=a["case_plan_sha256"],
        input_cases=a["input_cases"], receiver_evaluations=a["receiver_evaluations"],
        controller_sha256=digest(adapter / "payload_shard_consumer.py"),
        guard_sha256=digest(adapter / "payload_shard_guard.jl"), created_utc=C.utc()))
    C.save_new(output / "authorization.json", dict(user_statement=args.authorization, owner=a["owner"],
        execution_host=execution_host, host_alias=args.host_alias,
        scope="prepare_gate_and_launch_assigned_shard_only_if_all_gates_pass",
        registration_sha256=digest(output / "registration.toml"), automatic_retry=False,
        queue_flags_unchanged=True, created_utc=C.utc()))
    print(json.dumps(dict(status="prepared", output=str(output))), flush=True)


def load(output):
    P = module(output / "frozen/implementation/controller.py", "parent_control")
    r = toml(output / "registration.toml")
    P.C.check_entries(r["source_files"])
    P.C.check_entries(r["capture_files"])
    need(digest(r["julia"]) == r["julia_sha256"], "Julia executable changed")
    assignment(output / "queue", r["host_alias"])
    need(digest(r["case_plan_path"]) == r["case_plan_sha256"] and
         digest(r["assignment_file"]) == r["assignment_sha256"], "Owner binding changed")
    need(read(output / "authorization.json")["registration_sha256"] == digest(output / "registration.toml"),
         "Authorization registration changed")
    r["_sha256"] = digest(output / "registration.toml")
    return P, r


def disk_budget(P, r, cases, completed, maxima, output):
    budget = P.disk_estimate(cases, set(completed), maxima, shutil.disk_usage(output).free)
    P.C.replace_json(output / "current-disk-budget.json", budget)
    need(budget["sufficient"], "Projected storage would breach the 10 GiB reserve")
    return budget


def run(args):
    output = Path(args.output).resolve()
    execution_host = os.environ.get("PAYLOAD_SHARD_WINDOWS_LOCK")
    need(execution_host, "Windows host lock required")
    P, r = load(output)
    C = P.C
    lock = Path(r["lock_path"])
    with C.numerical_lock(lock, (r["lock_device"], r["lock_inode"])) as fd:
        gate_root = output / "diagnostics"
        gr = toml(gate_root / "registration.toml")
        gr["_sha256"] = digest(gate_root / "registration.toml")
        gate = gate_root / "gate"
        # Gate attempts are never automatically repeated after failure.
        if not gate.exists():
            P.gate(gate_root, gr, fd)
        P.check_gate(gate_root, gr)
        result = toml(gate / "result.toml")
        compare_witness_rows(result["cases"], output)
        if not (output / "cross-host-witness.json").exists():
            C.save_new(output / "cross-host-witness.json", dict(status="passed", cases=14,
                input_hash_equalities=84, receiver_score_equalities=252,
                gate_result_sha256=digest(gate / "result.toml"), verified_utc=C.utc()))
        # A distinct wrapper guards each batch before the unchanged parent worker.
        original = P.julia_command
        def command(registration, script, *arguments):
            cmd = original(registration, script, *arguments)
            if script == "baseline_worker.jl":
                cmd[4] = str(output / "adapter/payload_shard_guard.jl")
            return cmd
        P.julia_command = command
        cases = toml(r["case_plan_path"])["cases"]
        completed, _ = P.collect_completed(output, r, strict=True)
        P.validate_attempts(output, r, completed=completed)
        selected = [next(c for c in cases if c["configuration"] == name)
                    for name in sorted({c["configuration"] for c in cases})]
        selected_ids = {c["case_id"] for c in selected}
        if not (output / "preflight.json").exists():
            need(not completed, "Existing preflight needs explicit review")
            completed.update(P.run_batch(output, r, selected, fd, "preflight"))
            maxima = P.observed_artifact_maxima(output, selected, selected_ids)
            budget = disk_budget(P, r, cases, completed, maxima, output)
            C.save_new(output / "preflight.json", dict(status="passed", cases=len(selected),
                registration_sha256=r["_sha256"], disk_budget=budget, completed_utc=C.utc()))
        maxima = P.observed_artifact_maxima(output, cases, set(completed))
        need(read(output / "preflight.json")["registration_sha256"] == r["_sha256"], "Preflight pin changed")
        def status(state):
            C.replace_json(output / "status.json", dict(status=state, owner=r["owner"],
                assignment_owner=r["assignment_owner"], execution_host=r["execution_host"],
                host_alias=r["host_alias"],
                complete_input_cases=len(completed), complete_receiver_evaluations=2*len(completed),
                assigned_input_cases=r["input_cases"], assigned_receiver_evaluations=r["receiver_decodes"],
                registration_sha256=r["_sha256"], observed_utc=C.utc(), automatic_retry=False))
        status("running")
        for offset in range(0, len(cases), 141):
            pending = [c for c in cases[offset:offset+141] if c["case_id"] not in completed]
            if pending:
                disk_budget(P, r, cases, completed, maxima, output)
                completed.update(P.run_batch(output, r, pending, fd, "campaign"))
                maxima = P.observed_artifact_maxima(output, pending, set(completed), maxima)
                status("running")
        P.validate_attempts(output, r, completed=completed)
        need(len(completed) == r["input_cases"], "Incomplete owner assignment")
        C.save_new(output / "campaign-finished.json", dict(status="complete", input_cases=r["input_cases"],
            receiver_evaluations=r["receiver_decodes"], registration_sha256=r["_sha256"],
            completed_utc=C.utc()))
        status("complete")


def windows_launch(args):
    import msvcrt
    execution_host = os.environ.get("PAYLOAD_SHARD_WINDOWS_LOCK", OWNER)
    need(os.environ.get("COMPUTERNAME") == execution_host, "Wrong Windows execution host")
    with open(r"C:\DARIA_H23\results\.run.lock", "a+b") as lock:
        if lock.tell() == 0:
            lock.write(b"\0")
            lock.flush()
        lock.seek(0)
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        try:
            script = "/mnt/c/Users/ARL/.codex/worktrees/r14-prepare-r4-20261217/tools/payload_shard_consumer.py"
            if args.wsl_action == "run":
                script = args.output.rstrip("/") + "/adapter/payload_shard_consumer.py"
            cmd = ["wsl.exe", "-d", "Ubuntu", "--exec", "env", "PAYLOAD_SHARD_WINDOWS_LOCK=" + execution_host,
                   "JULIA_DEPOT_PATH=/opt/daria-depot:/mnt/c/DARIA_H23/runtime/depot",
                   "JULIA_PKG_OFFLINE=true", "JULIA_PKG_PRECOMPILE_AUTO=0"]
            cmd += [k + "=1" for k in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "FFTW_NUM_THREADS",
                                      "OMP_NUM_THREADS", "MKL_NUM_THREADS", "BLIS_NUM_THREADS")]
            cmd += ["python3", "-B", script, args.wsl_action, "--output", args.output]
            if args.wsl_action == "prepare":
                cmd += ["--queue", args.queue, "--capsule", "/mnt/c/payload-host",
                        "--data", "/mnt/c/DARIA_H23/inputs/data", "--julia",
                        "/mnt/c/DARIA_H23/runtime/julia-linux/bin/julia", "--authorization", args.authorization,
                        "--host-alias", args.host_alias]
            return subprocess.call(cmd)
        finally:
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "run", "windows"))
    parser.add_argument("--output", required=True)
    parser.add_argument("--queue")
    parser.add_argument("--capsule")
    parser.add_argument("--data")
    parser.add_argument("--julia")
    parser.add_argument("--authorization")
    parser.add_argument("--host-alias", default="biiaja2")
    parser.add_argument("--wsl-action", choices=("prepare", "run"))
    args = parser.parse_args()
    if args.action == "windows":
        return windows_launch(args)
    if args.action == "prepare":
        prepare(args)
    else:
        try:
            run(args)
        except BaseException as error:
            output = Path(args.output)
            if output.is_dir():
                P = module(output / "frozen/implementation/controller.py", "failure_control")
                P.C.replace_json(output / "hold.json", dict(status="held_requires_review", error=str(error),
                    automatic_retry=False, observed_utc=P.C.utc()))
            raise
    return 0


if __name__ == "__main__":
    sys.exit(main())
