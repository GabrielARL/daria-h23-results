#!/usr/bin/env python3
"""Publish verified EXP-04 snapshots from a dedicated clean Git checkout."""
import argparse
from collections import defaultdict
import csv
import gzip
import io
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import time

from benchmark import digest, write_json
from grid_common import ROOT, case_name, read_case
from continuation import case_sources, publish_provenance, resolve_case
from prepare import CONFIGURATIONS

FIELDS = ("curve_id", "configuration", "capture", "hydrophone", "frame", "snr_db", "origin",
          "payload_bits", "bit_errors", "decoded_bits", "payload_ber", "frame_success", "crc_valid",
          "syndrome_valid", "known_bits_valid", "strict_accepted", "maximum_updates", "updates",
          "update_attempts", "numerical_status", "numerical_reason", "termination_reason", "cache_valid",
          "decoder_calls", "snapshot", "payload_seed", "noise_seed", "payload_sha256", "transmitted_sha256",
          "replayed_sha256", "noise_sha256", "received_sha256", "corrected_sha256", "trace_sha256",
          "configuration_sha256", "source_commit", "source_runner_sha256", "decode_seconds", "allocated_bytes",
          "worker_sha256", "memory_overlay_sha256")

OPTIONAL_PROVENANCE_FIELDS = {"worker_sha256", "memory_overlay_sha256"}


def field_value(row, field):
    return row.get(field, "") if field in OPTIONAL_PROVENANCE_FIELDS else row[field]


def complete_snapshot(rows, status):
    """A resumed partial curve stays local until all of its cases are committed."""
    if len(rows) != status["completed_cases"]:
        raise ValueError("Publication snapshot is inconsistent")
    if len({(r["curve_id"], r["frame"], r["snr_db"]) for r in rows}) != len(rows):
        raise ValueError("Duplicate publication case")
    groups = defaultdict(list)
    for row in rows:
        groups[row["curve_id"]].append(row)
    if any(len(group) > 752 for group in groups.values()):
        raise ValueError("Curve exceeds approved population")
    published = [row for group in groups.values() if len(group) == 752 for row in group]
    snapshot = dict(status, local_completed_cases=len(rows), completed_cases=len(published), active=None)
    snapshot["imported_cases"] = sum(row["origin"] == "import" for row in published)
    snapshot["new_cases"] = len(published) - snapshot["imported_cases"]
    snapshot["ber_eligible_cases"] = sum(row["numerical_status"] == "passed" for row in published)
    snapshot["numerically_ineligible_cases"] = len(published) - snapshot["ber_eligible_cases"]
    return published, snapshot


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()


def build(root, repo):
    config = json.loads((root / "execution.json").read_text())
    rows = json.loads((root / "records.json").read_text())
    status = json.loads((root / "status.json").read_text())
    rows, status = complete_snapshot(rows, status)
    sources = case_sources(root, config)
    output = repo / "paper_grid/results"
    output.mkdir(parents=True, exist_ok=True)
    archives = output / "curves"
    archives.mkdir(exist_ok=True)
    groups = defaultdict(list)
    for row in rows:
        groups[row["curve_id"]].append(row)
    known_path = output / "curve_archives.json"
    known = json.loads(known_path.read_text()) if known_path.exists() else {}
    for key, group in sorted(groups.items()):
        if len(group) != 752:
            raise ValueError("Publisher receives complete curves only")
        if key in known:
            path = archives / (key + ".tar.gz")
            if digest(path) != known[key]["sha256"]:
                raise ValueError("Published curve archive changed")
            continue
        archive_path = archives / (key + ".tar.gz")
        temporary = archive_path.with_suffix(".gz.tmp")
        if temporary.exists():
            raise ValueError("Uncommitted curve archive exists; retain it for inspection")
        with temporary.open("xb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0, filename="") as zipped, tarfile.open(fileobj=zipped, mode="w") as archive:
            for row in sorted(group, key=lambda r: (r["frame"], r["snr_db"])):
                directory, verified = resolve_case(root, config, row, sources)
                if any(field_value(verified, field) != field_value(row, field) for field in FIELDS):
                    raise ValueError("Publication row differs from its receipt")
                receipt = directory / ("completion.json" if row["origin"] == "import" else "completion.toml")
                for path in (receipt, directory / "trace.json"):
                    data = path.read_bytes()
                    member = tarfile.TarInfo(key + "/" + directory.name + "/" + path.name)
                    member.size = len(data)
                    member.mode = 0o644
                    archive.addfile(member, io.BytesIO(data))
        if temporary.stat().st_size >= 95 * 1024**2:
            raise ValueError("Curve archive exceeds the conservative Git file limit")
        temporary.rename(archive_path)
        known[key] = dict(cases=752, sha256=digest(archive_path), origin=group[0]["origin"])
    write_json(known_path, known)
    buffer = io.StringIO(newline="")
    writer = csv.DictWriter(buffer, fieldnames=FIELDS, extrasaction="ignore", lineterminator="\n")
    writer.writeheader()
    writer.writerows({field: field_value(row, field) for field in FIELDS}
                     for row in sorted(rows, key=lambda r: (r["curve_id"], r["frame"], r["snr_db"])))
    with (output / "frames.csv.gz").open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0, filename="") as f:
        f.write(buffer.getvalue().encode())
    status = dict(status, snapshot_unix=time.time(), publication_cadence="after each completed curve")
    write_json(output / "status.json", status)
    shutil.copyfile(root / "deployment.json", output / "deployment.json")
    shutil.copyfile(root / "gate.json", output / "worker_validation.json")
    publish_provenance(root, config, output)
    shutil.copyfile(Path(config["imports"]) / "imports.json", output / "imports.json")
    native = output / "original_import_receipts"
    if not native.exists():
        shutil.copytree(Path(config["imports"]) / "original_receipts", native)
    summary = defaultdict(lambda: dict(cases=0, imports=0, eligible=0, errors=0, bits=0))
    conditions = defaultdict(lambda: dict(cases=0, errors=0, bits=0))
    for row in rows:
        n, rate, pilot, _ = CONFIGURATIONS[row["configuration"]]
        cell = summary[n, rate, row["hydrophone"]]
        cell["cases"] += 1
        cell["imports"] += row["origin"] == "import"
        if row["numerical_status"] == "passed":
            cell["eligible"] += 1
            cell["errors"] += row["bit_errors"]
            cell["bits"] += row["decoded_bits"]
            condition = conditions[n, rate, row["hydrophone"], pilot, row["snr_db"]]
            condition["cases"] += 1
            condition["errors"] += row["bit_errors"]
            condition["bits"] += row["decoded_bits"]
    with (output / "ber_by_snr.csv").open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(["fft_length", "code_rate", "hydrophone", "pilot_percent", "snr_db", "cases", "bit_errors", "payload_bits", "ber"])
        for key, value in sorted(conditions.items()):
            writer.writerow([*key, value["cases"], value["errors"], value["bits"], value["errors"]/value["bits"]])
    text = "# EXP-04 published grid coverage\n\n"
    text += f'{len(rows):,}/81,216 cases; {status["imported_cases"]:,} verified imports and {status["new_cases"]:,} new evaluations.\n\n'
    text += "Each configuration/hydrophone targets 9,024 cases. Snapshots update after each completed curve.\n\n"
    text += "| Configuration | H1 | H2 | H3 |\n| --- | ---: | ---: | ---: |\n"
    for n, rate in ((1024, "1/2"), (2048, "1/4"), (2048, "1/2")):
        cells = [f'{summary[n,rate,h]["cases"]:,}/9,024' for h in (1,2,3)]
        text += f'| N={n}, rate {rate} | ' + " | ".join(cells) + " |\n"
    text += "\n![Available BER curves](ber_h123.png)\n\n"
    text += "BER uses the total payload errors divided by scored payload bits among cases that passed the numerical checks. "
    text += "Missing cases are omitted. Different panels can cover different captures and pilot ratios until the grid is complete. "
    text += "Payload recovery and CRC/parity acceptance remain separate fields.\n\n"
    text += f'Numerically eligible: {status["ber_eligible_cases"]:,}; ineligible: {status["numerically_ineligible_cases"]:,}.\n\n'
    text += "[Frame records](frames.csv.gz) · [BER data](ber_by_snr.csv) · [Trace and receipt archives](curves/) · "
    text += "[Import provenance](imports.json) · [Live-run snapshot](status.json) · [Source pins](deployment.json) · "
    text += "[Worker versions and memory overlays](worker_provenance.json).\n"
    (output / "README.md").write_text(text)
    subprocess.run([config["plot_python"], "-B", str(ROOT / "plot_grid.py"), str(output)], check=True)
    index = {str(p.relative_to(output)): digest(p) for p in sorted(output.rglob("*")) if p.is_file() and p.name != "SHA256.json"}
    write_json(output / "SHA256.json", index)
    return len(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--final", action="store_true")
    parser.add_argument("--build-only", action="store_true")
    args = parser.parse_args()
    root = args.root.resolve()
    config = json.loads((root / "execution.json").read_text())
    repo = Path(config["publish_repo"])
    if git(repo, "status", "--porcelain"):
        raise ValueError("Dedicated publication checkout is dirty; refusing to overwrite")
    subprocess.run(["git", "-C", str(repo), "fetch", "origin", "main"], check=True)
    subprocess.run(["git", "-C", str(repo), "merge", "--ff-only", "origin/main"], check=True)
    count = build(root, repo)
    subprocess.run([config["python"], "-B", str(ROOT / "verify_grid.py"),
                    "--root", str(repo / "paper_grid/results")], check=True)
    if args.build_only:
        return
    subprocess.run(["git", "-C", str(repo), "add", "--", "paper_grid/results"], check=True)
    staged = git(repo, "diff", "--cached", "--name-only").splitlines()
    if any(not path.startswith("paper_grid/results/") for path in staged):
        raise ValueError("Unexpected staged publication path")
    if not staged:
        return
    title = f"Publish paper-DARIA EXP-04 {'complete' if args.final else 'progress'} ({count}/81216 cases)"
    subprocess.run(["git", "-C", str(repo), "commit", "-m", title], check=True)
    subprocess.run(["git", "-C", str(repo), "fetch", "origin", "main"], check=True)
    subprocess.run(["git", "-C", str(repo), "rebase", "origin/main"], check=True)
    subprocess.run(["git", "-C", str(repo), "push", "origin", "HEAD:main"], check=True)
    commit = git(repo, "rev-parse", "HEAD")
    if git(repo, "ls-remote", "origin", "refs/heads/main").split()[0] != commit:
        raise RuntimeError("Remote publication verification differs; inspect concurrent updates")
    write_json(root / "publication.json", dict(status="pushed", commit=commit, cases=count, updated_unix=time.time()))


if __name__ == "__main__":
    main()
