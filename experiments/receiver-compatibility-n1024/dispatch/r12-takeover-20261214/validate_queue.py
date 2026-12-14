"""Read-only validation of the accepted, not-yet-armed N1024 takeover."""

import argparse
import hashlib
import json
from pathlib import Path


OWNER = "gabiel-ThinkPad-L440"
PINS = {
    "completion_sha256": "f2af95703d6cd471b414e0bc453ba28f8b0e184c72c44e2a22bf989e56ec6663",
    "request_sha256": "cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f",
    "provenance_sha256": "abfc5e2055ae96f854be5af72eeb777692c167d05bdc599c6ca11639bfcb3084",
    "reference_sha256": "70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d",
}
JOBS = {
    "TAKEOVER-DARIA-R12-H2-8988-9024":
        ("DARIA s2-log", 2, "DESKTOP-BIIAJA2", 8988, 9024, "pending_input_reference", False),
    "TAKEOVER-DARIA-R12-H3-6001-8272":
        ("DARIA s2-log", 3, "DESKTOP-S3CP09N", 6001, 8272,
         "preparing_bounded_runner_waiting_h1", True),
    "TAKEOVER-DARIA-R12-H3-8273-9024":
        ("DARIA s2-log", 3, "DESKTOP-S3CP09N", 8273, 9024, "pending_input_reference", False),
    "TAKEOVER-IRIS-R12-H2-8273-9024":
        ("IRIS-BP", 2, "DESKTOP-BIIAJA2", 8273, 9024, "pending_input_reference", False),
    "TAKEOVER-IRIS-R12-H3-8273-9024":
        ("IRIS-BP", 3, "DESKTOP-S3CP09N", 8273, 9024, "pending_input_reference", False),
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def exact(record, key, expected, context):
    require(key in record and type(record[key]) is type(expected)
            and record[key] == expected, f"{context}.{key} must be {expected!r}")


def nonempty(value, context):
    require(isinstance(value, str) and bool(value.strip()), f"{context} must be nonempty text")


def validate_queue(queue):
    require(isinstance(queue, dict), "queue must be an object")
    for key, expected in {
        "schema_version": 1, "N": 1024, "rate": "1/2",
        "campaign_id": "DARIA-IRIS-R12-N1024-TAKEOVER-20261214-001",
        "authorization_id": "TAKEOVER02", "state": "transfer_accepted_runner_preparation",
        "new_owner": OWNER, "user_confirmed_remote_hold": True,
        "remote_transfer_ack_received": False, "remote_processes_inspected_live": False,
        "remote_campaign_controls_modified": False, "n2048_ownership_changed": False,
        "predecessor_policy": "finish_current_local_h1_first",
        "local_h1_action": "continue_existing_execution_unchanged",
        "local_h1_service_modified": False, "planned_transferred_cases": 4565,
        "runnable_input_cases": 2272, "queued_after_h1_cases": 2272,
        "pending_input_reference_cases": 2293, "takeover_execution_confirmed": False,
        "runner_armed": False, "runner_source_commit": None,
        "worker_count_per_machine": 1, "numerical_threads": 1,
        "minimum_free_disk_bytes": 10737418240, "preflight_new_cases": 2,
        "preserve_original_outputs": True, "rerun_completed_cases": False,
        "scientific_source_commit": "6840bb2a8076d50f799940da3f5107b42b555b0c",
        "input_loader_source_commit": "047ce5e2afce1acbc4822b0ef711ca55f68e41fb",
    }.items():
        exact(queue, key, expected, "queue")
    nonempty(queue.get("authorization"), "queue.authorization")
    nonempty(queue.get("publication_rule"), "queue.publication_rule")
    settings = queue.get("scientific_settings")
    require(isinstance(settings, dict), "scientific_settings must be an object")
    for key, expected in {"daria_variant": "s2-log", "forced_outer_updates": 50,
                          "precision": "Float64/ComplexF64", "retune_receiver": False}.items():
        exact(settings, key, expected, "scientific_settings")
    bundle = queue.get("h3_input_bundle")
    require(isinstance(bundle, dict), "h3_input_bundle must be an object")
    for key, expected in {
        "case_start": 6001, "case_end": 8272, "cases": 2272,
        "completion_relative_path": "completion.toml",
        "provenance_relative_path": "source-provenance.toml",
        "independent_reference_case_end": 8272,
        "physical_inputs_are_existing_registered_inputs": True,
        "metadata_pin_check_is_full_object_audit": False, **PINS,
    }.items():
        exact(bundle, key, expected, "h3_input_bundle")
    for key in ("local_bundle_root", "request_path", "reference_path"):
        nonempty(bundle.get(key), f"h3_input_bundle.{key}")
        require(Path(bundle[key]).is_absolute(), f"h3_input_bundle.{key} must be absolute")
    exact(bundle, "registration_git_path",
          "experiments/receiver-compatibility-n1024/requests/"
          "h3-r05-canonical-tail-6001-8272-20261214-001/delivery-registration.json",
          "h3_input_bundle")
    gates = queue.get("launch_gates")
    require(isinstance(gates, list) and len(gates) >= 6, "six explicit launch gates are required")
    for gate in gates:
        nonempty(gate, "launch gate")
    jobs = queue.get("jobs")
    require(isinstance(jobs, list) and len(jobs) == 5, "exactly five transferred ranges required")
    seen = set()
    intervals = {}
    for index, job in enumerate(jobs):
        context = f"jobs[{index}]"
        require(isinstance(job, dict), f"{context} must be an object")
        job_id = job.get("job_id")
        require(isinstance(job_id, str) and job_id in JOBS, f"{context}.job_id is not registered")
        require(job_id not in seen, f"duplicate job: {job_id}")
        seen.add(job_id)
        receiver, hydrophone, previous_owner, start, end, state, ready = JOBS[job_id]
        for key, expected in {
            "receiver": receiver, "hydrophone": hydrophone, "previous_owner": previous_owner,
            "owner": OWNER, "case_start": start, "case_end": end, "cases": end - start + 1,
            "state": state, "input_reference_ready": ready, "execution_confirmed": False,
        }.items():
            exact(job, key, expected, context)
        nonempty(job.get("reason"), f"{context}.reason")
        by_receiver = intervals.setdefault((receiver, hydrophone), [])
        require(all(end < other_start or start > other_end
                    for other_start, other_end in by_receiver), "overlapping transferred ranges")
        by_receiver.append((start, end))
    require(seen == set(JOBS), "registered transferred range missing")
    total = sum(job["cases"] for job in jobs)
    ready = sum(job["cases"] for job in jobs if job["input_reference_ready"])
    blocked = sum(job["cases"] for job in jobs if not job["input_reference_ready"])
    require((total, ready, blocked) == (4565, 2272, 2293), "transfer count reconciliation failed")
    return {"status": "valid_accepted_transfer_not_armed", "transferred_cases": total,
            "runnable_input_cases": ready, "pending_input_reference_cases": blocked,
            "takeover_execution_confirmed": False, "n2048_ownership_changed": False}


def verify_local_pins(queue):
    """Check four metadata bindings, without claiming a full input-object audit."""
    bundle = queue["h3_input_bundle"]
    root = Path(bundle["local_bundle_root"])
    paths = {
        "completion_sha256": root / bundle["completion_relative_path"],
        "request_sha256": Path(bundle["request_path"]),
        "provenance_sha256": root / bundle["provenance_relative_path"],
        "reference_sha256": Path(bundle["reference_path"]),
    }
    for key, path in paths.items():
        require(path.is_file() and not path.is_symlink(), f"missing or symlinked pin: {path}")
        with path.open("rb") as stream:
            actual = hashlib.file_digest(stream, "sha256").hexdigest()
        require(actual == bundle[key], f"metadata pin mismatch: {key}")
    return {"metadata_pins_verified": 4, "full_input_object_audit": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("queue", nargs="?", type=Path,
                        default=Path(__file__).with_name("queue.json"))
    parser.add_argument("--verify-local-pins", action="store_true")
    args = parser.parse_args()
    try:
        raw = args.queue.read_bytes()
        queue = json.loads(raw)
        result = validate_queue(queue)
        if args.verify_local_pins:
            result.update(verify_local_pins(queue))
    except (OSError, ValueError) as error:
        parser.exit(1, f"Invalid takeover registration: {error}\n")
    result["queue_sha256"] = hashlib.sha256(raw).hexdigest()
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
