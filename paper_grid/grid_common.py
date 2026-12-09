"""Shared identity, checkpoint and job-format checks for EXP-04."""
import json
import math
from pathlib import Path
import tomllib

from benchmark import SOURCE_COMMIT, RUNNER_SHA, digest
from prepare import CONFIGURATIONS

ROOT = Path(__file__).resolve().parent
HASH_FIELDS = ("payload_sha256", "transmitted_sha256", "replayed_sha256", "noise_sha256",
               "received_sha256", "corrected_sha256", "trace_sha256")
INTEGER_FIELDS = ("capture", "hydrophone", "frame", "snapshot", "payload_seed", "noise_seed",
                  "payload_bits", "bit_errors", "decoded_bits", "maximum_updates", "updates",
                  "update_attempts", "allocated_bytes", "decoder_calls")
FLOAT_FIELDS = ("snr_db", "payload_ber", "decode_seconds")
BOOL_FIELDS = ("frame_success", "crc_valid", "syndrome_valid", "known_bits_valid", "strict_accepted", "cache_valid")


def case_name(frame, snr):
    return f"f{int(frame)}_s{int(snr)}"


def validate_row(row, trace=None, worker_sha=None, worker_overlays=None):
    key = row["configuration"]
    if key not in CONFIGURATIONS or row["configuration_sha256"] != CONFIGURATIONS[key][3]:
        raise ValueError("Unknown or changed configuration")
    if (row["source_commit"], row["source_runner_sha256"]) != (SOURCE_COMMIT, RUNNER_SHA):
        raise ValueError("Receiver source changed")
    if row["status"] != "complete" or row["origin"] not in ("new", "import"):
        raise ValueError("Case is not complete")
    if worker_sha and (row["origin"] != "new" or row["worker_sha256"] != worker_sha):
        raise ValueError("Case worker differs")
    if worker_overlays is not None and row["origin"] == "new":
        worker = row.get("worker_sha256")
        if worker not in worker_overlays:
            raise ValueError("Case worker has no authenticated provenance")
        if row.get("memory_overlay_sha256", "") != worker_overlays[worker]:
            raise ValueError("Case memory overlay differs")
    if row["curve_id"] != f'{key}-red{row["capture"]}-h{row["hydrophone"]}':
        raise ValueError("Case curve identity changed")
    if row["capture"] not in range(1, 5) or row["hydrophone"] not in range(1, 4):
        raise ValueError("Case outside approved captures")
    if row["frame"] not in range(1, 48) or row["snr_db"] not in range(0, 31, 2):
        raise ValueError("Case outside approved grid")
    config = tomllib.loads((ROOT / "plan/configs" / (key + ".toml")).read_text())
    if row["decoded_bits"] != config["campaign"]["payload_bits"] or row["payload_bits"] != row["decoded_bits"]:
        raise ValueError("Payload length differs")
    if not 0 <= row["bit_errors"] <= row["decoded_bits"] or not math.isclose(
            row["payload_ber"], row["bit_errors"] / row["decoded_bits"], rel_tol=1e-14, abs_tol=1e-15):
        raise ValueError("Invalid BER accounting")
    if row["frame_success"] != (row["bit_errors"] == 0):
        raise ValueError("Payload-success accounting differs")
    if row["maximum_updates"] != 50 or not 0 <= row["updates"] <= row["update_attempts"] <= 50:
        raise ValueError("Update budget differs")
    if row["decoder_calls"] != 0 or not row["cache_valid"] or not row["known_bits_valid"]:
        raise ValueError("Receiver integrity guard failed")
    if row["payload_seed"] != 4 + 100000*row["capture"] + row["frame"]:
        raise ValueError("Payload seed differs")
    if row["noise_seed"] != 4 + 10000000 + 100000*row["capture"] + 1000*row["hydrophone"] + row["frame"]:
        raise ValueError("Noise seed differs")
    for key in HASH_FIELDS:
        if len(row[key]) != 64 or any(c not in "0123456789abcdef" for c in row[key]):
            raise ValueError("Invalid digest: " + key)
    if trace is not None and digest(trace) != row["trace_sha256"]:
        raise ValueError("Case trace changed")
    return row


def read_case(path, worker_sha=None, worker_overlays=None):
    toml = path / "completion.toml"
    js = path / "completion.json"
    if toml.exists() and js.exists():
        raise ValueError("Duplicate case receipts")
    if toml.exists():
        row = tomllib.loads(toml.read_text())
    elif js.exists():
        row = json.loads(js.read_text())
    else:
        return None
    return validate_row(row, path / "trace.json", worker_sha, worker_overlays)


def write_job(path, jobs, worker_sha):
    text = f'source_commit = {json.dumps(SOURCE_COMMIT)}\nworker_sha256 = {json.dumps(worker_sha)}\n'
    for job in jobs:
        text += "\n[[jobs]]\n"
        for key in ("curve_id", "configuration", "configuration_sha256", "capture", "hydrophone", "cases"):
            text += key + " = " + json.dumps(job[key]) + "\n"
        if job.get("baseline_packet"):
            text += 'baseline_packet = ' + json.dumps(job["baseline_packet"]) + "\n[jobs.baseline_hashes]\n"
            for key, value in job["baseline_hashes"].items():
                text += json.dumps(key) + " = " + json.dumps(value) + "\n"
    with path.open("x") as f:
        f.write(text)
    if len(tomllib.loads(text)["jobs"]) != len(jobs):
        raise ValueError("Job serialization failed")
