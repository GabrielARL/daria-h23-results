"""Validate the unlaunched, six-job N=2048 rate-1/2 Git handoff.

This checks a queue registration, not scientific results or host readiness.
No runner is started, and no file is changed.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re


OWNERS = {
    1: "gabiel-ThinkPad-L440",
    2: "DESKTOP-BIIAJA2",
    3: "DESKTOP-S3CP09N",
}
RECEIVERS = ("DARIA s2-log", "IRIS-BP")
PAYLOAD_BITS = {"p025": 5804, "p05": 5492, "p15": 4268}
RUNTIME_CONFIG_SHA256 = {
    "p025": "2e35fc85c42a862bb01a188399259636170da0c1a91306b4be9d74a8a45f8153",
    "p05": "f1cda1796544e866a73bad486f31cd9e84fd2657ee48f857e6349a9ae5c6e948",
    "p15": "ad765479f4e22ce43ddd718b79568266de938046a69ca7fd824c34323023157b",
}
RUNTIME_MANIFEST = "experiments/receiver-compatibility-n1024/sources/runtime/manifest.json"
RUNTIME_CONFIG_ROOT = "sonique/research/jade/experiments/two_lfm/configs"
FROZEN_RUNTIME_ROOT = "rebecca/archive/consolidated/runs/ls-parity-admm-red-h1-curve-001/frozen"
STATE = "queued_pending_n2048_preflight"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def exact(record: dict, key: str, expected: object, context: str) -> None:
    actual = record.get(key)
    require(type(actual) is type(expected) and actual == expected,
            f"{context}.{key} must be {expected!r}")


def nonempty_string(value: object, context: str) -> None:
    require(isinstance(value, str) and bool(value.strip()),
            f"{context} must be a nonempty string")


def validate_queue(queue: object) -> dict:
    """Reject malformed registration or claims of an executable/running queue."""
    require(isinstance(queue, dict), "queue must be a JSON object")
    fixed = {
        "schema_version": 1,
        "campaign_id": "DARIA-IRIS-R12-N2048-20261214-001",
        "N": 2048,
        "rate": "1/2",
        "planned_cases_per_job": 9024,
        "planned_total_cases": 54144,
        "dispatch_transport": "published_git_handoff",
        "automatic_consumer_installed": False,
        "automatic_launch_authorized": False,
        "predecessor_policy": "finish_runnable_n1024_work_first",
        "blocked_prior_cases_do_not_count_as_complete": True,
        "min_free_disk_bytes": 10737418240,
        "worker_count_per_machine": 1,
        "threads": 1,
        "preflight_new_cases": 2,
    }
    for key, expected in fixed.items():
        exact(queue, key, expected, "queue")
    for key in ("runner_ready", "source_ready", "independent_reference_ready",
                "execution_confirmed"):
        if key in queue:
            exact(queue, key, False, "queue")
    require(isinstance(queue.get("base_commit"), str)
            and re.fullmatch(r"[0-9a-f]{40}", queue["base_commit"]) is not None,
            "queue.base_commit must be a full lowercase Git commit hash")

    configs = queue.get("configs")
    require(isinstance(configs, list) and len(configs) == 3,
            "queue.configs must contain exactly three configurations")
    pilots = set()
    for index, config in enumerate(configs):
        context = f"configs[{index}]"
        require(isinstance(config, dict), f"{context} must be an object")
        pilot = config.get("pilot")
        require(isinstance(pilot, str) and pilot in PAYLOAD_BITS,
                f"{context}.pilot must be p025, p05 or p15")
        require(pilot not in pilots, f"duplicate pilot configuration: {pilot}")
        pilots.add(pilot)
        exact(config, "config_id", f"n2048-r05-{pilot}", context)
        exact(config, "git_path", f"paper_grid/plan/configs/n2048-r05-{pilot}.toml", context)
        require(isinstance(config.get("sha256"), str)
                and re.fullmatch(r"[0-9a-f]{64}", config["sha256"]) is not None,
                f"{context}.sha256 must be a full lowercase SHA-256")
        geometry = config.get("geometry")
        require(isinstance(geometry, dict), f"{context}.geometry must be an object")
        for key, expected in {
            "nc": 2048, "ldpc_k": 6120, "ldpc_n": 12240,
            "frame_ofdm_symbols": 3, "payload_bits": PAYLOAD_BITS[pilot],
        }.items():
            exact(geometry, key, expected, f"{context}.geometry")

    runtime_configs = queue.get("runtime_configs")
    require(isinstance(runtime_configs, list) and len(runtime_configs) == 3,
            "queue.runtime_configs must separately pin all three executable configurations")
    runtime_pilots = set()
    for index, config in enumerate(runtime_configs):
        context = f"runtime_configs[{index}]"
        require(isinstance(config, dict), f"{context} must be an object")
        pilot = config.get("pilot")
        require(isinstance(pilot, str) and pilot in RUNTIME_CONFIG_SHA256,
                f"{context}.pilot must be p025, p05 or p15")
        require(pilot not in runtime_pilots, f"duplicate runtime configuration: {pilot}")
        runtime_pilots.add(pilot)
        config_suffix = f"{RUNTIME_CONFIG_ROOT}/n2048-r05-{pilot}.toml"
        for key, expected in {
            "manifest_git_path": RUNTIME_MANIFEST,
            "cache_path": f"cache/{config_suffix}",
            "source_git_path": f"{FROZEN_RUNTIME_ROOT}/{config_suffix}",
            "sha256": RUNTIME_CONFIG_SHA256[pilot],
        }.items():
            exact(config, key, expected, context)

    jobs = queue.get("jobs")
    require(isinstance(jobs, list) and len(jobs) == 6,
            "queue.jobs must contain exactly six jobs")
    ids = set()
    by_pair = {}
    for index, job in enumerate(jobs):
        context = f"jobs[{index}]"
        require(isinstance(job, dict), f"{context} must be an object")
        job_id = job.get("job_id")
        nonempty_string(job_id, f"{context}.job_id")
        require(job_id not in ids, f"duplicate job ID: {job_id}")
        ids.add(job_id)
        hydrophone = job.get("hydrophone")
        require(type(hydrophone) is int and hydrophone in OWNERS,
                f"{context}.hydrophone must be 1, 2 or 3")
        receiver = job.get("receiver")
        require(isinstance(receiver, str) and receiver in RECEIVERS,
                f"{context}.receiver is not a registered receiver")
        pair = (hydrophone, receiver)
        require(pair not in by_pair, f"duplicate hydrophone/receiver job: {pair}")
        by_pair[pair] = job
        exact(job, "owner", OWNERS[hydrophone], context)
        nonempty_string(job.get("host_alias"), f"{context}.host_alias")
        if hydrophone == 3:
            exact(job, "host_alias", "Acer", context)
        for key, expected in {
            "case_start": 1, "case_end": 9024, "cases": 9024,
            "state": STATE, "source_commit": None, "source_ready": False,
            "independent_reference_ready": False, "execution_confirmed": False,
            "host_ack_required": True,
        }.items():
            require(key in job, f"{context}.{key} is required")
            exact(job, key, expected, context)
        reasons = job.get("gate_reasons")
        require(isinstance(reasons, list) and bool(reasons),
                f"{context}.gate_reasons must be a nonempty list")
        for reason in reasons:
            nonempty_string(reason, f"{context}.gate_reasons entry")
        require(isinstance(job.get("run_after_job_ids"), list),
                f"{context}.run_after_job_ids must be a list")

    expected_pairs = {(hydrophone, receiver)
                      for hydrophone in OWNERS for receiver in RECEIVERS}
    require(set(by_pair) == expected_pairs,
            "all three hydrophones must have both receiver jobs")
    for hydrophone in OWNERS:
        daria = by_pair[(hydrophone, "DARIA s2-log")]
        iris = by_pair[(hydrophone, "IRIS-BP")]
        exact(daria, "run_after_job_ids", [], daria["job_id"])
        exact(iris, "run_after_job_ids", [daria["job_id"]], iris["job_id"])

    return {
        "status": "valid_queue_registration_only",
        "campaign_id": queue["campaign_id"],
        "jobs": len(jobs),
        "planned_cases": sum(job["cases"] for job in jobs),
        "execution_confirmed": False,
        "automatic_launch_authorized": False,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("queue", nargs="?", type=Path,
                        default=Path(__file__).with_name("queue.json"))
    args = parser.parse_args()
    try:
        raw = args.queue.read_bytes()
        result = validate_queue(json.loads(raw))
    except (OSError, ValueError) as error:
        parser.exit(1, f"Invalid queue registration: {error}\n")
    result["queue_sha256"] = hashlib.sha256(raw).hexdigest()
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
