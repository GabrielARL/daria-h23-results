#!/usr/bin/env python3
"""Verify published EXP-04 frame records against every native receipt and trace."""
import argparse
import csv
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import tarfile
import tomllib

from benchmark import digest
from grid_common import validate_row, case_name
from publish_grid import FIELDS, OPTIONAL_PROVENANCE_FIELDS, field_value
from continuation import published_workers, published_prior_pins


def verify(root):
    hashes = json.loads((root / "SHA256.json").read_text())
    actual = {str(p.relative_to(root)) for p in root.rglob("*") if p.is_file() and p.name != "SHA256.json"}
    if actual != set(hashes):
        raise ValueError("Published file population differs")
    for name, sha in hashes.items():
        path = (root / name).resolve()
        if not path.is_relative_to(root.resolve()) or digest(path) != sha:
            raise ValueError("Published artifact checksum differs")
    with gzip.open(root / "frames.csv.gz", "rt", newline="") as f:
        rows = list(csv.DictReader(f))
    index = {(r["curve_id"], int(r["frame"]), int(float(r["snr_db"]))): r for r in rows}
    if len(index) != len(rows):
        raise ValueError("Duplicate frame rows")
    archives = json.loads((root / "curve_archives.json").read_text())
    worker_overlays = published_workers(root)
    prior_pins = published_prior_pins(root)
    seen = set()
    for curve, archive_record in archives.items():
        path = root / "curves" / (curve + ".tar.gz")
        if digest(path) != archive_record["sha256"]:
            raise ValueError("Curve archive checksum differs")
        count = 0
        with tarfile.open(path, mode="r|gz") as archive:
            pending = None
            for member in archive:
                parts = PurePosixPath(member.name).parts
                if len(parts) != 3 or parts[0] != curve or any(p in ("..", "/") for p in parts) or not member.isfile():
                    raise ValueError("Unexpected archive member")
                data = archive.extractfile(member).read()
                if parts[2] in ("completion.toml", "completion.json"):
                    if pending is not None:
                        raise ValueError("Receipt missing trace")
                    row = tomllib.loads(data.decode()) if parts[2].endswith("toml") else json.loads(data)
                    validate_row(row, worker_overlays=worker_overlays)
                    prior = prior_pins.get(parts[0] + "/" + parts[1])
                    if prior is not None and (parts[2] != prior["receipt_name"] or
                            hashlib.sha256(data).hexdigest() != prior["receipt_sha256"] or
                            row["trace_sha256"] != prior["trace_sha256"]):
                        raise ValueError("Native receipt differs from prior frozen inventory")
                    key = (row["curve_id"], row["frame"], int(row["snr_db"]))
                    if key in seen or key not in index or parts[0] != key[0] or parts[1] != case_name(key[1], key[2]):
                        raise ValueError("Native case coverage differs")
                    for field in FIELDS:
                        if field not in index[key] and field in OPTIONAL_PROVENANCE_FIELDS and not (root / "worker_provenance.json").exists():
                            continue  # Original public CSV predates worker/overlay columns.
                        if str(field_value(row, field)) != index[key][field]:
                            raise ValueError("Frame CSV differs from native receipt: " + field)
                    pending = (key, row, parts[1])
                elif parts[2] == "trace.json" and pending is not None:
                    key, row, directory = pending
                    if parts[1] != directory or hashlib.sha256(data).hexdigest() != row["trace_sha256"]:
                        raise ValueError("Native trace differs")
                    seen.add(key)
                    count += 1
                    pending = None
                else:
                    raise ValueError("Unexpected native trace order")
            if pending is not None or count != 752 or count != archive_record["cases"]:
                raise ValueError("Incomplete curve archive")
    status = json.loads((root / "status.json").read_text())
    if seen != index.keys() or status["completed_cases"] != len(rows):
        raise ValueError("Published coverage differs")
    imports = sum(r["origin"] == "import" for r in rows)
    eligible = sum(r["numerical_status"] == "passed" for r in rows)
    if (status["imported_cases"], status["new_cases"], status["ber_eligible_cases"]) != (imports, len(rows)-imports, eligible):
        raise ValueError("Progress accounting differs")
    print(f"Verified {len(rows)} cases, {len(archives)} complete curves, {imports} imports, {len(rows)-imports} new cases.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent / "results")
    verify(parser.parse_args().root)
