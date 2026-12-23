"""New-source H1 shard preparation/controller; never edit or relabel old runs.

Windows bootstrap/native preflight remains mandatory. This module is not an
automatic queue consumer and creates no launch authorization.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tomllib

import shard_policy as P

HERE = Path(__file__).resolve().parent
DISPATCH = HERE.parent.parent
REPO = DISPATCH.parents[3]
BASE_PATH = DISPATCH / "implementation/r14_controller.py"


def backend():
    spec = importlib.util.spec_from_file_location("immutable_r14_base_controller", P.regular(BASE_PATH))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def write(path, record, *, exclusive=False):
    path = Path(path)
    text = json.dumps(record, sort_keys=True, indent=2, allow_nan=False) + "\n"
    if exclusive:
        with path.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(text)
    else:
        temporary = path.with_name(path.name + ".tmp")
        with temporary.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(text)
        os.replace(temporary, path)


def manifest_text(run):
    # Existing base schema contains scalars/lists plus [[files]], not tables.
    lines = [key + " = " + json.dumps(value, allow_nan=False)
             for key, value in run.items() if key != "files"]
    for entry in run["files"]:
        lines.extend(["", "[[files]]", "path = " + json.dumps(entry["path"]),
                      "sha256 = " + json.dumps(entry["sha256"])])
    result = "\n".join(lines) + "\n"
    P.require(tomllib.loads(result) == run, "Manifest serialization changed registration")
    return result


def intake_record(path, expected_sha, assignment, input_root):
    path = P.regular(path)
    P.require(P.sha(path) == P.digest(expected_sha), "Intake receipt changed")
    record = json.loads(path.read_text())
    for key, value in assignment.items():
        P.require(type(record.get(key)) is type(value) and record[key] == value, "Foreign intake assignment")
    P.require(record.get("status") == "passed" and record.get("scope") == "shard_intake_not_launch" and
              record.get("input_root") == str(Path(input_root).resolve(strict=True)) and
              record.get("actual_hostname") == assignment["owner"] and
              record.get("canonical_input_pins") == P.INPUT_PINS and record.get("graph_sha256") == P.GRAPH and
              record.get("receiver_solves") == 0 and record.get("reconstructed_inputs") is False,
              "Current on-host shard intake is required")
    return record


def source_additions(commit):
    # Include every new Python/Julia entry point and the exact policy inputs.
    paths = [*HERE.glob("*.py"), *HERE.glob("*.jl"),
             DISPATCH / "ACTIVE_QUEUE.json", DISPATCH / "queue.json",
             DISPATCH / "redistribution-h1-20261217-001/redistribution.json",
             DISPATCH / "handoff/acer/verify_handoff.py", HERE / "predecessor_packets.json"]
    paths.extend((DISPATCH.parents[1] / "inputs").glob("*.py"))
    result = []
    for path in sorted(set(p.resolve() for p in paths)):
        P.regular(path)
        relative = path.relative_to(REPO).as_posix()
        data = subprocess.check_output(["git", "-C", str(REPO), "cat-file", "blob", commit + ":" + relative])
        value = P.sha(path)
        P.require(hashlib.sha256(data).hexdigest() == value, "Uncommitted orchestration source: " + relative)
        result.append(dict(path=str(path), sha256=value))
    return result


def prepare(args, assignment):
    P.require(os.name == "nt", "This bootstrap requires the assigned Windows host")
    P.require(not any(k in os.environ for k in ("DARIA_LEGACY_RUN_SHA256", "DARIA_LEGACY_SOURCE_COMMIT")),
              "Legacy import environment is forbidden for new H1 shards")
    root = args.output.resolve()
    P.require(not root.exists(), "Use a fresh output root; never mutate existing execution registrations")
    P.require(args.inputs is not None and args.intake_report is not None and args.intake_report_sha256 is not None,
              "Pinned current shard intake is required")
    intake_record(args.intake_report, args.intake_report_sha256, assignment, args.inputs)
    commit = subprocess.check_output(["git", "-C", str(REPO), "rev-parse", "HEAD"], text=True).strip()
    additions = source_additions(commit)  # Fail before base creates anything if new code is uncommitted.
    base = backend()
    args.hydrophone = 1
    base.prepare(args)
    run = tomllib.loads((root / "run.toml").read_text())
    P.require(run["source_commit"] == commit, "Source HEAD changed during bootstrap")
    run.update(assignment)
    run.update(orchestration_kind="h1_assigned_shard_v1", shard_controller_path=str(HERE / "shard_controller.py"),
               shard_worker_path=str(HERE / "shard_receiver_worker.jl"), base_worker_path=str(DISPATCH / "implementation/r14_receiver_worker.jl"),
               preflight_case_indices=P.preflight_indices(args.shard), intake_report_path=str(args.intake_report.resolve()),
               intake_report_sha256=args.intake_report_sha256, numerical_lock_path=str(args.lock.resolve()))
    existing = {entry["path"]: entry["sha256"] for entry in run["files"]}
    for entry in additions:
        P.require(entry["path"] not in existing or existing[entry["path"]] == entry["sha256"], "Conflicting source pin")
        existing[entry["path"]] = entry["sha256"]
        snapshot = root / "source_snapshot" / entry["sha256"]
        if not snapshot.exists():
            shutil.copyfile(entry["path"], snapshot)
        P.require(P.sha(snapshot) == entry["sha256"], "New source snapshot differs")
    run["files"] = [dict(path=path, sha256=value) for path, value in sorted(existing.items())]
    P.validate_run(run, assignment)
    # No receiver receipts exist: preserve the base preparation record, then
    # register the genuinely NEW manifest instead of accepting legacy states.
    (root / "run.toml").rename(root / "base-preparation-run.toml")
    (root / "registration.json").rename(root / "base-preparation-registration.json")
    with (root / "run.toml").open("x", encoding="utf-8", newline="\n") as stream:
        stream.write(manifest_text(run))
    write(root / "registration.json", dict(status="prepared_not_native_verified", run_sha256=P.sha(root / "run.toml"),
          source_commit=commit, files=len(run["files"]), assignment=assignment,
          intake_report_sha256=args.intake_report_sha256, campaign_launched=False), exclusive=True)
    print(json.dumps(dict(status="prepared_not_native_verified", output=str(root), run_sha256=P.sha(root / "run.toml"))))


def registered(root, assignment):
    root = Path(root).resolve(strict=True)
    run = tomllib.loads(P.regular(root / "run.toml").read_text())
    P.validate_run(run, assignment)
    P.require(run.get("orchestration_kind") == "h1_assigned_shard_v1" and
              run.get("preflight_case_indices") == P.preflight_indices(run["shard"]), "Foreign orchestration registration")
    run_sha = P.sha(root / "run.toml")
    registration = json.loads(P.regular(root / "registration.json").read_text())
    P.require(registration["run_sha256"] == run_sha and registration["source_commit"] == run["source_commit"] and
              registration["assignment"] == assignment, "Run registration changed")
    files = run["files"]
    P.require(isinstance(files, list) and len({entry["path"] for entry in files}) == len(files), "Duplicate/invalid source closure")
    required = {str(HERE / name) for name in ("shard_controller.py", "shard_policy.py", "shard_intake.py", "shard_receiver_worker.jl", "shard_guard.jl", "review_predecessors.py", "predecessor_packets.json")}
    required.add(str(DISPATCH / "implementation/r14_receiver_worker.jl"))
    P.require(required <= {entry["path"] for entry in files}, "Incomplete shard source closure")
    for entry in files:
        P.require(P.sha(P.regular(entry["path"])) == P.digest(entry["sha256"]) and
                  P.sha(P.regular(root / "source_snapshot" / entry["sha256"])) == entry["sha256"], "Registered source changed")
    P.require(run["shard_worker_path"] == str(HERE / "shard_receiver_worker.jl") and
              run["base_worker_path"] == str(DISPATCH / "implementation/r14_receiver_worker.jl"), "Unregistered worker entry point")
    intake_record(run["intake_report_path"], run["intake_report_sha256"], assignment, run["input_root"])
    references = tomllib.loads(P.regular(Path(run["input_root"]) / "reference.toml").read_text())
    P.require(P.sha(Path(run["input_root"]) / "reference.toml") == P.INPUT_PINS["reference"], "Reference population changed")
    return run, run_sha, references["cases"]


def rows(base, root, run, run_sha, references, receiver, *, preflight=False):
    output = root / (("preflight-" if preflight else "") + receiver)
    markers = list((output / "completion").glob("*.toml"))
    receipts = list((output / "cases").glob("*.toml"))
    P.require({p.name for p in markers} == {p.name for p in receipts},
              "Incomplete receipt/marker pair retained; manual review required")
    for marker in markers:
        complete = tomllib.loads(P.regular(marker).read_text())
        record = tomllib.loads(P.regular(output / "cases" / marker.name).read_text())
        index, identity = record["case_index"], record["case_id"]
        P.validate_indices(run["shard"], [index])
        P.require(identity == P.case_id(index) and marker.name == identity + ".toml" and
                  complete["run_sha256"] == run_sha and complete["case_id"] == identity and complete["case_index"] == index and
                  record["state_path"] == "states/" + identity + ".jls.xz", "Completion marker/state path differs")
    result = base.completed(output)  # Existing full saved-state SHA checks, unchanged.
    for record in result:
        path = P.regular(output / record["state_path"])
        P.require(path.resolve().is_relative_to(output.resolve()) and path.stat().st_size == record["state_bytes"],
                  "Saved-state size/path differs")
    indices = P.validate_rows(result, run, run_sha, receiver, references, preflight=preflight)
    return result, indices


def import_preflight(base, root, run, run_sha, references):
    """Reuse same-run completed preflights verbatim, with explicit provenance."""
    imports = []
    for receiver in ("daria", "iris"):
        records, indices = rows(base, root, run, run_sha, references, receiver, preflight=True)
        P.require(indices == set(P.preflight_indices(run["shard"])), "Incomplete preflight import source")
        source, target = root / ("preflight-" + receiver), root / receiver
        for record in records:
            identity = record["case_id"]
            relative_paths = [Path("cases") / (identity + ".toml"), Path("completion") / (identity + ".toml"),
                              Path("attempts") / (identity + ".toml"), Path(record["state_path"])]
            attempt = tomllib.loads(P.regular(source / "attempts" / (identity + ".toml")).read_text())
            P.require(attempt["case_id"] == identity and attempt["case_index"] == record["case_index"] and
                      attempt["receiver"] == receiver and attempt["run_sha256"] == run_sha,
                      "Preflight attempt registration differs")
            copied = {}
            for relative in relative_paths:
                original = P.regular(source / relative)
                P.require(original.resolve().is_relative_to(source.resolve()), "Preflight path escapes source")
                value = P.sha(original)
                destination = target / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                if destination.exists():
                    P.require(P.sha(P.regular(destination)) == value, "Existing import differs; preserve and review")
                else:
                    try:
                        os.link(original, destination)
                    except OSError:
                        with original.open("rb") as src, destination.open("xb") as dst:
                            shutil.copyfileobj(src, dst)
                    P.require(P.sha(destination) == value, "Preflight import bytes differ")
                copied[relative.as_posix()] = value
            imports.append(dict(receiver=receiver, case_index=record["case_index"], case_id=identity,
                                source=str(source), destination=str(target), copied_sha256=copied,
                                same_run_sha256=run_sha, receipt_bytes_unchanged=True))
    receipt = dict(schema_version=1, status="authenticated_same_run_preflight_imports", run_sha256=run_sha,
                   assigned_cases_per_receiver=4512, imported_cases_per_receiver=4,
                   remaining_new_cases_per_receiver=4508, imports=imports)
    path = root / "preflight-imports.json"
    if path.exists():
        P.require(json.loads(P.regular(path).read_text()) == receipt, "Preflight import registration differs")
    else:
        write(path, receipt, exclusive=True)
    return receipt


def worker(base, root, run, receiver, indices, mode, label):
    P.validate_indices(run["shard"], indices)
    if mode == "preflight":
        P.require(indices == P.preflight_indices(run["shard"]), "Foreign preflight indices")
    output = root / (("preflight-" if mode == "preflight" else "") + receiver)
    output.mkdir(exist_ok=True)
    return base.run_process(root, run, label, run["shard_worker_path"],
                            [root / "run.toml", P.sha(root / "run.toml"), receiver, output, ",".join(map(str, indices)), mode])


def preflight(base, root, run, run_sha, references):
    P.require(not (root / "readiness.json").exists(), "Preflight already registered; retain earlier attempt")
    geometry = root / "geometry-iris-equivalence.toml"
    base.run_process(root, run, "shard-geometry-iris", "r14_geometry_and_iris.jl",
                     extra_env={"N2048_GEOMETRY_TEST_RECEIPT": str(geometry)})
    measured = {}
    for receiver in ("daria", "iris"):
        proof = worker(base, root, run, receiver, P.preflight_indices(run["shard"]), "preflight", receiver + "-shard-preflight")
        records, indices = rows(base, root, run, run_sha, references, receiver, preflight=True)
        P.require(indices == set(P.preflight_indices(run["shard"])), "Four exact assigned preflight cases required")
        measured[receiver] = dict(proof, case_indices=sorted(indices), max_state_bytes=max(r["state_bytes"] for r in records),
                                  receipts={r["case_id"]: P.sha(root / ("preflight-" + receiver) / "cases" / (r["case_id"] + ".toml"))
                                            for r in records})
    budget = P.storage_budget(run["shard"], measured, shutil.disk_usage(root).free, run["case_reserve_bytes"])
    P.require(budget["max_initial_daria_cases"] >= 1, "No assigned case fits storage budget")
    readiness = dict(budget, status="passed", run_sha256=run_sha, source_commit=run["source_commit"],
                     geometry_receipt_sha256=P.sha(geometry), receivers=measured,
                     campaign_launched=False, assignment_plan_sha256=run["assignment_plan_sha256"],
                     active_queue_sha256=run["active_queue_sha256"], shard=run["shard"], owner=run["owner"])
    write(root / "readiness.json", readiness, exclusive=True)
    write(root / "progress.json", dict(status="preflight_passed_not_armed", updated_utc=base.utc()))


def campaign(base, root, run, run_sha, references, ack_path, ack_sha):
    ready_path = P.regular(root / "readiness.json")
    readiness = json.loads(ready_path.read_text())
    P.require(readiness["status"] == "passed" and readiness["run_sha256"] == run_sha and
              readiness["planned_cases_per_receiver"] == 4512, "Shard readiness differs")
    P.require(P.sha(P.regular(root / "geometry-iris-equivalence.toml")) == readiness["geometry_receipt_sha256"],
              "Native geometry proof changed")
    for receiver in ("daria", "iris"):
        proof_rows, proof_indices = rows(base, root, run, run_sha, references, receiver, preflight=True)
        expected_receipts = {r["case_id"]: P.sha(root / ("preflight-" + receiver) / "cases" / (r["case_id"] + ".toml"))
                             for r in proof_rows}
        P.require(proof_indices == set(P.preflight_indices(run["shard"])) and
                  readiness["receivers"][receiver]["case_indices"] == sorted(proof_indices) and
                  readiness["receivers"][receiver]["receipts"] == expected_receipts,
                  "Readiness preflight receipts changed")
    P.require(P.sha(P.regular(ack_path)) == P.digest(ack_sha), "Host ACK changed")
    ack = json.loads(Path(ack_path).read_text())
    P.validate_host_ack(ack, run, run_sha, P.sha(ready_path), socket.gethostname())
    import_preflight(base, root, run, run_sha, references)
    for name in ("daria", "iris"):
        (root / name).mkdir(exist_ok=True)
        records, indices = rows(base, root, run, run_sha, references, name)
        if name == "iris":
            _, daria = rows(base, root, run, run_sha, references, "daria")
            P.require_iris_predecessor(run["shard"], daria)
        while P.pending(run["shard"], indices):
            P.require(not (root / "STOP").exists(), "Operator stop requested")
            available = shutil.disk_usage(root).free - P.RESERVE - run["case_reserve_bytes"]
            capacity = max(0, available // readiness["per_case_budget_bytes"][name])
            selected = P.chunk(run["shard"], indices, capacity, run["chunk_cases"])
            if not selected:
                write(root / "progress.json", dict(status="storage_hold", receiver=name,
                      next_global_case=P.pending(run["shard"], indices)[0], assigned_completed=len(indices)))
                return
            # Do not automatically retry any recorded unfinished attempt/failure.
            for index in selected:
                identity = P.case_id(index)
                P.require(not (root / name / "attempts" / (identity + ".toml")).exists() and
                          not (root / name / ("failure-" + str(index) + ".toml")).exists(),
                          "Unfinished attempt retained; manual review required before any retry")
            worker(base, root, run, name, selected, "campaign", f"{name}-shard-{selected[0]:04d}-{selected[-1]:04d}")
            records, indices = rows(base, root, run, run_sha, references, name)
            base.summarize(root)
        P.require(indices == set(P.assigned(run["shard"])), "Assigned completion coverage differs")
    write(root / "progress.json", dict(status="complete_assigned_shard_only", completed=base.summarize(root),
          assigned_cases_per_receiver=4512, population_cases=9024, shard=run["shard"], finished_utc=base.utc()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "preflight", "campaign"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--shard", type=int, choices=(1, 2), required=True)
    parser.add_argument("--host", choices=tuple(P.OWNERS.values()), required=True)
    parser.add_argument("--inputs", type=Path)
    parser.add_argument("--package", type=Path, default=Path("C:/DARIA_H23"))
    parser.add_argument("--intake-report", type=Path)
    parser.add_argument("--intake-report-sha256")
    parser.add_argument("--host-ack", type=Path)
    parser.add_argument("--host-ack-sha256")
    parser.add_argument("--julia", type=Path)
    parser.add_argument("--depot", type=Path)
    parser.add_argument("--lock", type=Path, required=True)
    args = parser.parse_args()
    assignment = P.binding(DISPATCH, args.shard, args.host, socket.gethostname())
    if args.action == "prepare":
        prepare(args, assignment)
        return
    P.require(os.name == "nt", "Receiver orchestration requires the assigned Windows host")
    root = args.output.resolve(strict=True)
    run, run_sha, references = registered(root, assignment)
    P.require(str(args.lock.resolve()) == run["numerical_lock_path"], "Use the registered host-wide lock only")
    base = backend()
    if args.julia:
        os.environ["DARIA_JULIA"] = str(args.julia.resolve())
    if args.depot:
        os.environ["DARIA_DEPOT"] = str(args.depot.resolve())
    with base.numerical_lock(args.lock):
        try:
            if args.action == "preflight":
                preflight(base, root, run, run_sha, references)
            else:
                P.require(args.host_ack is not None and args.host_ack_sha256 is not None, "Explicit owner host ACK required")
                campaign(base, root, run, run_sha, references, args.host_ack, args.host_ack_sha256)
        except BaseException as error:
            write(root / "progress.json", dict(status="stopped" if (root / "STOP").exists() else "failed",
                  error=str(error), updated_utc=base.utc(), automatic_retry=False))
            raise


if __name__ == "__main__":
    main()
