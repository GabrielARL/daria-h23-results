"""Fail-closed assignment and scheduling rules; no receiver or array imports."""
import hashlib
import json
from pathlib import Path
import re
import stat

PLAN_SHA = "8324ec1c42b5838f8b18ecf75613fd57a2ec7c3ec7be16b08f277a98c5ab9285"
PARENT_SHA = "4833d88d4b355c65cc655c5cb9cba550d030ff70ae52636730061abd3b619a9f"
OWNERS = {1: "DESKTOP-BIIAJA2", 2: "DESKTOP-S3CP09N"}
RANGES = {1: [[1, 1504], [3009, 4512], [6017, 7520]],
          2: [[1505, 3008], [4513, 6016], [7521, 9024]]}
INPUT_PINS = {
    "completion": "4f91da83ff723bf18e2681fc344e6c9dd3ba567235392f0fe37fdc75a36b5aa6",
    "provenance": "13ddb82ece56115ded41ad53bf37339ef96f63e698846390501324c107ef6a74",
    "reference": "dd9c0cb71f8f9a3da5be86603700f4dd13662887a909a587fdd7286dbe0882d3",
    "preparation": "7f08e7c6cbc48e2b0989e7b688b7529d267f69459cc7f779664e2cba89daa97f",
    "verification": "5f39e784b33f08f6f33a2feb7e8fd719a7f9c05e09fb3132e57a3828808f235a",
}
INPUT_SOURCE = "2f3805e2bf37c10dc6e90864086f3b2689e0bd83"
SOURCE_INVENTORY = "8c632b97daf46b0bd381333088d3754e132b2c3e8dc426f0e94c55f6a47623e8"
EXPORTER = "bb309ed4b2d0dd5c5ad4f1c650f2f5c8b102ad0c4ecfe0acc481240910e71c86"
GRAPH = "49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997"
RESERVE = 10 * 1024**3


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    path = regular(path)
    before = path.stat()
    result = hashlib.sha256()
    with path.open("rb") as stream:
        opened = stream.fileno()
        import os
        P = os.fstat(opened)
        require((P.st_dev, P.st_ino, P.st_size, P.st_mtime_ns) ==
                (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns), "Evidence changed before hashing")
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
        after = os.fstat(opened)
    final = regular(path).stat()
    signature = lambda s: (s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)
    require(signature(before) == signature(after) == signature(final), "Evidence changed during hashing")
    return result.hexdigest()


def regular(path):
    path = Path(path).absolute()
    for p in (path, *path.parents):
        attributes = p.lstat()
        require(not p.is_symlink() and
                not (getattr(attributes, "st_file_attributes", 0) &
                     getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)), "Symlink/reparse evidence path")
    require(path.is_file(), f"Missing regular evidence file: {path}")
    return path


def digest(value):
    require(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value), "Invalid SHA-256")
    return value


def job_id(shard, receiver):
    require(type(shard) is int and shard in OWNERS, "Unknown shard")
    require(receiver in ("daria", "iris"), "Unknown receiver")
    return f'{"DARIA-S2LOG" if receiver == "daria" else "IRIS-BP"}-R14-N2048-H1-SHARD{shard}-001'


def assigned(shard):
    require(type(shard) is int and shard in OWNERS, "Unknown shard")
    return [i for first, last in RANGES[shard] for i in range(first, last + 1)]


def case_id(index):
    require(type(index) is int and 1 <= index <= 9024, "Invalid global ordinal")
    pilot, rest = divmod(index - 1, 3008)
    capture, rest = divmod(rest, 752)
    snr, frame = divmod(rest, 47)
    return f'{("p025", "p05", "p15")[pilot]}-snr{2 * snr:02d}-red{capture + 1}-h1-f{frame + 1:02d}'


def validate_indices(shard, indices, *, nonempty=True):
    require(isinstance(indices, list) and (indices or not nonempty), "Empty/invalid case list")
    require(all(type(i) is int for i in indices), "Ordinals must be integers")
    require(indices == sorted(set(indices)), "Unsorted or duplicate case ordinals")
    require(set(indices) <= set(assigned(shard)), "Case belongs to another owner")
    return indices


def preflight_indices(shard):
    # First/last SNR for p025 and p15, all inside the assigned Red capture.
    start = RANGES[shard][0][0]
    return [start, start + 705, start + 6016, start + 6721]


def binding(dispatch, shard, host, actual_host):
    require(type(shard) is int and shard in OWNERS, "Unknown shard")
    require(host == OWNERS[shard] and actual_host.upper() == host, "Host does not own this shard")
    dispatch = Path(dispatch)
    pointer_path = regular(dispatch / "ACTIVE_QUEUE.json")
    pointer = json.loads(pointer_path.read_text())
    require(pointer.get("kind") == "h1_redistribution" and
            pointer.get("plan_path") == "redistribution-h1-20261217-001/redistribution.json" and
            pointer.get("plan_sha256") == PLAN_SHA and pointer.get("parent_queue_sha256") == PARENT_SHA and
            pointer.get("automatic_consumer_installed") is False and
            pointer.get("automatic_launch_authorized") is False, "Active queue differs")
    plan_path = regular(dispatch / pointer["plan_path"])
    require(sha(plan_path) == PLAN_SHA and sha(regular(dispatch / "queue.json")) == PARENT_SHA,
            "Immutable assignment bytes differ")
    plan = json.loads(plan_path.read_text())
    jobs = [j for j in plan["jobs"] if j.get("shard") == shard]
    require(len(jobs) == 2 and {j["job_id"] for j in jobs} ==
            {job_id(shard, name) for name in ("daria", "iris")}, "Assignment jobs differ")
    for job in jobs:
        require(job["owner"] == host and job["hydrophone"] == 1 and
                job["case_ranges"] == RANGES[shard] and type(job["cases"]) is int and
                job["cases"] == 4512, "Assignment geometry differs")
    return dict(shard=shard, owner=host, hydrophone=1, assigned_cases=4512,
                assigned_case_indices=assigned(shard), case_ranges=RANGES[shard],
                assignment_plan_sha256=PLAN_SHA, active_queue_sha256=sha(pointer_path),
                parent_queue_sha256=PARENT_SHA,
                job_ids=[job_id(shard, name) for name in ("daria", "iris")])


def validate_run(run, expected):
    for key, value in expected.items():
        require(type(run.get(key)) is type(value) and run[key] == value, f"Run assignment differs: {key}")
    require(run.get("N") == 2048 and run.get("rate") == "1/4" and
            run.get("population_cases") == 9024 and run.get("threads") == 1,
            "Run geometry differs")
    require(not any(k.startswith("legacy_") for k in run), "Legacy receipt rebinding is forbidden")
    for name in ("completion", "provenance", "reference"):
        require(run.get("input_" + name + "_sha256") == INPUT_PINS[name], "Foreign canonical input population")
    return run


def validate_rows(rows, run, run_sha, receiver, references, *, preflight=False):
    require(receiver in ("daria", "iris"), "Unknown receiver")
    indices = []
    for row in rows:
        index = row.get("case_index")
        require(type(index) is int, "Receipt ordinal is not an integer")
        expected_id = case_id(index)
        require(row.get("case_id") == expected_id and row.get("receiver") == receiver and
                row.get("N") == 2048 and row.get("rate") == "1/4" and
                row.get("run_sha256") == run_sha and row.get("source_commit") == run["source_commit"],
                "Receipt registration differs; do not relabel old receipts")
        require(row.get("status") == "complete" and row.get("lossless_readback") is True and
                row.get("state_persisted_before_payload_scoring") is True,
                "Missing persisted-state readback evidence")
        identity = row.get("input_identity", {})
        require(isinstance(identity, dict) and all(identity.get(k) == v for k, v in references[expected_id].items()),
                "Receipt physical input identity differs")
        require(identity.get("population_case_index") == index and identity.get("hydrophone") == 1 and
                all(identity.get(name + "_sha256") == INPUT_PINS[name]
                    for name in ("completion", "provenance", "reference")), "Receipt input binding differs")
        require(identity.get("graph_sha256") == GRAPH and type(row.get("payload_bits")) is int and
                row["payload_bits"] == identity.get("payload_bits") and type(row.get("payload_errors")) is int and
                0 <= row["payload_errors"] <= row["payload_bits"], "Payload score differs")
        require(type(row.get("state_bytes")) is int and row["state_bytes"] > 0 and
                type(row.get("syndrome")) is int and row["syndrome"] >= 0 and
                type(row.get("strict_accepted")) is bool and type(row.get("false_accept")) is bool,
                "Invalid score/state record")
        strict = row.get("crc_valid") is True and row["syndrome"] == 0 and row.get("known_bits_valid") is True
        require(row["strict_accepted"] == strict and row["false_accept"] == (strict and row["payload_errors"] > 0),
                "Acceptance score differs")
        require(type(row.get("iterations_run")) is int and row["iterations_run"] > 0 and
                (receiver != "daria" or row["iterations_run"] == 50), "Fixed DARIA update schedule differs")
        if preflight:
            require(row.get("native_optimized_exact") is True, "Native/optimized equivalence missing")
        indices.append(index)
    require(len(set(indices)) == len(indices), "Duplicate completion ordinal")
    validate_indices(run["shard"], sorted(indices), nonempty=False)
    return set(indices)


def pending(shard, completed):
    completed = sorted(completed)
    validate_indices(shard, completed, nonempty=False)
    seen = set(completed)
    return [i for i in assigned(shard) if i not in seen]


def chunk(shard, completed, capacity, limit=47):
    require(type(capacity) is int and capacity >= 0 and type(limit) is int and limit > 0,
            "Invalid storage/chunk capacity")
    todo = pending(shard, completed)
    if not todo or not capacity:
        return []
    # Never bridge a nonowned interval in a worker invocation.
    result = [todo[0]]
    for index in todo[1:min(capacity, limit)]:
        if index != result[-1] + 1:
            break
        result.append(index)
    return validate_indices(shard, result)


def require_iris_predecessor(shard, daria_completed):
    require(set(daria_completed) == set(assigned(shard)), "Assigned DARIA predecessor is incomplete")


def storage_budget(shard, measurements, free_bytes, case_reserve_bytes):
    require(type(free_bytes) is int and type(case_reserve_bytes) is int and case_reserve_bytes >= 0,
            "Invalid disk measurement")
    available = free_bytes - RESERVE - case_reserve_bytes
    require(available > 0 and set(measurements) == {"daria", "iris"}, "No production storage budget")
    per_case = {}
    for name, measurement in measurements.items():
        size = measurement["max_state_bytes"]
        require(type(size) is int and size > 0, "Invalid measured state size")
        per_case[name] = size * 2 + 1024**2
        require(type(measurement["peak_rss_bytes"]) is int and measurement["peak_rss_bytes"] > 0,
                "Invalid peak RSS")
    count = len(assigned(shard))
    return dict(planned_cases_per_receiver=count, per_case_budget_bytes=per_case,
                retained_state_budget_bytes=available, reserve_bytes=RESERVE,
                two_receivers_assigned_population_estimated_bytes=count * sum(per_case.values()),
                max_initial_daria_cases=min(count, available // per_case["daria"]))


def validate_host_ack(ack, run, run_sha, readiness_sha, actual_host):
    require(type(ack.get("schema_version")) is int and ack["schema_version"] == 1 and ack.get("status") == "authorized" and
            ack.get("launch_authorized") is True and ack.get("actual_hostname") == actual_host.upper(),
            "Current owner launch ACK required")
    for key in ("owner", "shard", "job_ids", "assignment_plan_sha256", "active_queue_sha256"):
        require(type(ack.get(key)) is type(run[key]) and ack[key] == run[key], f"Host ACK differs: {key}")
    require(ack.get("run_sha256") == run_sha and ack.get("readiness_sha256") == readiness_sha and
            ack.get("source_commit") == run["source_commit"] and
            ack.get("numerical_lock_path") == run["numerical_lock_path"] and
            ack.get("same_lock_as_predecessors_verified") is True, "Host ACK registration/host-wide lock differs")
    require(type(ack.get("current_worker_count")) is int and ack["current_worker_count"] == 0 and
            type(ack.get("threads")) is int and ack["threads"] == 1 and
            isinstance(ack.get("authorization_reference"), str) and ack["authorization_reference"].strip(),
            "Explicit host approval and idle numerical worker required")
    h = run["shard"] + 1
    wanted = {f'{prefix}-{rate}-N2048-H{h}-001'
              for prefix in ("DARIA-S2LOG", "IRIS-BP") for rate in ("R12", "R14")}
    proofs = ack.get("predecessor_proofs", [])
    require(isinstance(proofs, list) and len(proofs) == 4 and
            {p.get("job_id") for p in proofs} == wanted, "Four own-hydrophone predecessor finalizations required")
    for proof in proofs:
        path = regular(proof["path"])
        require(sha(path) == digest(proof["sha256"]), "Predecessor proof changed")
        evidence = json.loads(path.read_text())
        if evidence.get("scope") == "h2_published_predecessor_packet_review":
            require(run["shard"] == 1 and evidence.get("job_id") == proof["job_id"], "Historical exception applies only to H2")
            import review_predecessors
            review_predecessors.validate_record(evidence)
            continue
        # This is an explicit reviewed-finalization interface, not an adapter
        # that treats a 9024-count progress.json as scientific authentication.
        # No producer for this interface is supplied here: until an owner has
        # a reviewed native/state finalizer report, launch stays on HOLD.
        require(evidence.get("schema_version") == 1 and
                evidence.get("scope") == "reviewed_receiver_finalization" and
                evidence.get("job_id") == proof["job_id"] and evidence.get("status") == "passed" and
                evidence.get("finalization_passed") is True and type(evidence.get("completed_cases")) is int and
                evidence["completed_cases"] == 9024 and type(evidence.get("failed_or_incomplete")) is int and
                evidence["failed_or_incomplete"] == 0, "Predecessor finalization not passed")
    return True
