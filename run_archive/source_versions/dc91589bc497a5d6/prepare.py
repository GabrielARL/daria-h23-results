#!/usr/bin/env python3
"""Prepare the pinned Red 1 acquisition cases for all three joint receivers."""
import argparse
import importlib.util
import json
from pathlib import Path
import shutil
import sys

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("red1_reference", ROOT / "experiments/two_lfm/receiver5_queue.py")
reference = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reference)
CONFIGS = reference.CONFIGS
RECEIVERS = ("receiver3", "receiver4", "receiver5")
PLAN_PATH = Path("experiments/two_lfm/receiver5_n1024_jobs.json")


def load_reference(root, configuration, hydrophone):
    root = Path(root).resolve()
    reference.require(configuration in CONFIGS and hydrophone in (1, 2, 3), "wrong Red 1 panel")
    plan = reference.read_json(root / PLAN_PATH)
    jobs = [j for j in plan["jobs"] if j["configuration"] == configuration
            and j["capture"] == 1 and j["hydrophone"] == hydrophone]
    reference.require(len(jobs) == 1, "reference panel is missing or duplicated")
    job = jobs[0]
    rows, manifest = reference.reference_rows(job, root)
    return job, rows, manifest


def case_document(job, rows, manifest, root):
    values = {
        "job_id": f'{job["configuration"]}-red1-h{job["hydrophone"]}',
        "configuration": job["configuration"], "capture": 1,
        "hydrophone": job["hydrophone"], "reference_root": str(Path(root).resolve()),
        "reference_job": job["reference_job"],
        "reference_kernel": manifest["environment"]["kernel"],
        "reference_plan_sha256": reference.sha(Path(root) / PLAN_PATH),
    }
    lines = [f"{key} = {json.dumps(value)}" for key, value in values.items()]
    lines += ["", "[reference_hashes]"]
    lines += [f"{json.dumps(k)} = {json.dumps(v)}" for k, v in job["reference_hashes"].items()]
    lines += ["", "[reference_code]"]
    for key in ("k", "n", "npc", "parity_sha256", "generator_sha256",
                "systematic_permutation_sha256", "inverse_systematic_permutation_sha256"):
        lines.append(f"{key} = {json.dumps(manifest['ldpc_code'][key])}")
    inputs = [item for item in manifest["inputs"] if item["capture"] == 1]
    reference.require(len(inputs) == 1, "reference does not identify Red 1 input")
    lines += ["", "[reference_input]"]
    for key in ("capture", "sha256", "bytes"):
        lines.append(f"{key} = {json.dumps(inputs[0][key])}")
    for row in rows:
        lines += ["", "[[cases]]"]
        for field in reference.PAIR_FIELDS:
            value = row[field]
            if field in reference.INT_FIELDS:
                value = int(value)
            elif field in reference.FLOAT_FIELDS:
                value = float(value)
            elif field == "acquired":
                value = value == "true"
            lines.append(f"{field} = {json.dumps(value)}")
        for field in ("status", "bit_errors", "decoded_bits", "frame_success"):
            lines.append(f"standard_{field} = {json.dumps(row[field])}")
    return "\n".join(lines) + "\n"


def prepare(root, output, selected=None):
    root, output = Path(root).resolve(), Path(output).resolve()
    reference.require(not output.exists(), "prepared output already exists")
    reference.require(ROOT not in output.parents and root not in output.parents,
                      "prepared cases must be outside the repositories")
    jobs = []
    documents = []
    for configuration in CONFIGS:
        for hydrophone in (1, 2, 3):
            job_id = f"{configuration}-red1-h{hydrophone}"
            if selected is not None and job_id not in selected:
                continue
            job, rows, manifest = load_reference(root, configuration, hydrophone)
            documents.append((job_id, job, case_document(job, rows, manifest, root)))
            jobs.append({"id": job_id, "configuration": configuration, "capture": 1,
                         "hydrophone": hydrophone, "receivers": list(RECEIVERS),
                         "reference_job": job["reference_job"],
                         "reference_hashes": job["reference_hashes"]})
    reference.require(bool(jobs), "no matching repair panels")
    if selected is not None:
        reference.require({j["id"] for j in jobs} == set(selected), "unknown repair panel")
    output.mkdir(parents=True)
    for job_id, job, document in documents:
        folder = output / "jobs" / job_id
        folder.mkdir(parents=True)
        shutil.copyfile(root / job["reference_job"] / "config.toml", folder / "config.toml")
        (folder / "reference_cases.toml").write_text(document, encoding="utf-8")
    plan = {"study": "joint_gradient_red1_repair", "reference_root": str(root),
            "reference_plan_sha256": reference.sha(root / PLAN_PATH), "jobs": jobs}
    (output / "plan.json").write_text(json.dumps(plan, indent=2) + "\n", encoding="utf-8")
    (output / "plan.toml").write_text(
        f'reference_root = {json.dumps(str(root))}\n'
        + "job_ids = " + json.dumps([j["id"] for j in jobs]) + "\n", encoding="utf-8")
    return plan


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--jobs", help="comma-separated panel IDs; default is all 15 panels")
    args = parser.parse_args()
    plan = prepare(args.reference_root, args.output, args.jobs.split(",") if args.jobs else None)
    print(json.dumps({"prepared_panels": len(plan["jobs"]), "output": str(args.output)}))
