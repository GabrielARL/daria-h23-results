#!/usr/bin/env python3
"""Copy validated joint-gradient Red12 jobs into the result package."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))
from validate import validate  # noqa: E402

ROOT = SCRIPT_DIR.parents[1]
PLAN = SCRIPT_DIR / "plan.json"
FILES = ("config.toml", "frames.csv", "aggregate.csv", "manifest.json", "completion.json")


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def sha(path):
    import hashlib
    h = hashlib.sha256()
    with Path(path).open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def expected_jobs(state=None):
    if state is not None and state.get("plan_total_jobs") is not None:
        return int(state["plan_total_jobs"])
    if PLAN.is_file():
        return read_json(PLAN).get("total_jobs", 72)
    return 72


def write_sha256sums(folder):
    rows = []
    for path in sorted(Path(folder).rglob("*")):
        if path.is_file() and path.name != "SHA256SUMS":
            rows.append(f"{sha(path)}  {path.relative_to(folder).as_posix()}")
    (Path(folder) / "SHA256SUMS").write_text("\n".join(rows) + "\n", encoding="utf-8")


def safe_stem(value):
    text = re.sub(r"[^A-Za-z0-9_.-]+", "-", str(value)).strip("-")
    text = text or "run"
    if len(text.encode("utf-8")) <= 200:
        return text
    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()[:12]
    prefix_bytes = 200 - len(digest) - 1
    prefix = text.encode("utf-8")[:prefix_bytes].decode("utf-8", errors="ignore").rstrip("-")
    return f"{prefix}-{digest}"


def receipt_stem(state):
    machine = state.get("machine", "machine")
    hydrophone = state.get("hydrophone", "h")
    configs = "-".join(state.get("configurations") or ["configs"])
    captures = "r" + "-".join(str(value) for value in state.get("captures") or ["captures"])
    receivers = "-".join(state.get("receivers") or ["receivers"])
    return safe_stem(f"{machine}-h{hydrophone}-{configs}-{captures}-{receivers}")


def publish(run, package):
    run = Path(run)
    package = Path(package)
    state = read_json(run / "queue.json")
    if state.get("study") != "joint_gradient_red12" or state.get("scope") != "full":
        raise ValueError("only full joint_gradient_red12 runs can be published")
    published = []
    receipts = []
    expected_total = expected_jobs(state)
    for job in state["jobs"]:
        if job.get("status") != "validated":
            continue
        source = run / "results" / job["id"]
        receipt = validate(source)
        if receipt["scope"] != "full":
            raise ValueError("smoke result cannot enter the package")
        target = package / "jobs" / job["id"]
        target.mkdir(parents=True, exist_ok=True)
        for name in FILES:
            shutil.copy2(source / name, target / name)
        write_json(target / "validation.json", receipt)
        validate(target, compact=True)
        published.append(job["id"])
        receipts.append(receipt)
    if not published:
        raise ValueError("no validated full jobs to publish")
    (package / "queues").mkdir(parents=True, exist_ok=True)
    stem = receipt_stem(state)
    shutil.copy2(run / "queue.json", package / "queues" / f"{stem}.json")
    write_json(package / f"validation_{stem}.json", receipts)
    all_jobs = sorted(p.name for p in (package / "jobs").iterdir() if (p / "completion.json").is_file())
    by_receiver = {}
    by_hydrophone = {}
    by_nfft = {}
    executed_receiver_evaluations = 0
    receiver_evaluations = 0
    assumed_zero_ber_rows = 0
    for jid in all_jobs:
        manifest = read_json(package / "jobs" / jid / "manifest.json")
        validation = read_json(package / "jobs" / jid / "validation.json")
        by_receiver[manifest["matrix"]["receiver"]] = by_receiver.get(manifest["matrix"]["receiver"], 0) + 1
        by_hydrophone[str(manifest["matrix"]["hydrophone"])] = by_hydrophone.get(str(manifest["matrix"]["hydrophone"]), 0) + 1
        nfft = str(manifest["configuration"]["modem"]["nc"])
        by_nfft[nfft] = by_nfft.get(nfft, 0) + 1
        executed_receiver_evaluations += validation.get(
            "executed_receiver_evaluations", validation["receiver_evaluations"])
        receiver_evaluations += validation["receiver_evaluations"]
        assumed_zero_ber_rows += validation.get("assumed_zero_ber_rows", 0)
    write_json(package / "verification.json", {
        "study": "joint_gradient_red12",
        "status": state.get("status"),
        "published_jobs_total": len(all_jobs),
        "published_this_run": published,
        "expected_jobs": expected_total,
        "receiver_evaluations": receiver_evaluations,
        "executed_receiver_evaluations": executed_receiver_evaluations,
        "assumed_zero_ber_rows": assumed_zero_ber_rows,
        "by_receiver": by_receiver,
        "by_hydrophone": by_hydrophone,
        "by_nfft": by_nfft,
        "external_run_root": str(run.resolve()),
        "trace_policy": "Full receiver traces, frozen source and environment remain at the external run root.",
    })
    receivers = ", ".join(sorted(by_receiver))
    (package / "README.md").write_text(
        "# Joint gradient Red12 results\n\n"
        f"This package contains {len(all_jobs)} of {expected_total} validated jobs for {receivers}.\n"
        "Each job replays one Red capture, one hydrophone, one pilot setting and one receiver.\n"
        "Runs may stop after an all-frame zero-BER SNR; higher-SNR rows are marked assumptions and verification.json reports executed versus assumed evaluations.\n"
        "The package keeps aggregate evidence and validation receipts. Full traces and frozen source remain in the external run roots.\n",
        encoding="utf-8",
    )
    (package / ".gitattributes").write_text("* -text\n", encoding="utf-8")
    write_sha256sums(package)
    print(json.dumps({"published_jobs": len(published), "package": str(package)}, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("package", type=Path)
    args = parser.parse_args()
    publish(args.run, args.package)
