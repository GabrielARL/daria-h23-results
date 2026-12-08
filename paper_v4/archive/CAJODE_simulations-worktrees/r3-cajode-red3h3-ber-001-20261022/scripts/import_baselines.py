#!/usr/bin/env python3
"""Copy the frozen four-receiver baseline export without rerunning it.

The source files are the current JadeJcade slide assets. Both are accepted
only at their registered SHA-256 digests and are copied byte-for-byte to
``data/baseline``. The renderer selects the N=1024 rows in memory.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import shutil
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE_RELATIVE = Path("paper/p1/p1_assets/data/results_story")
CSV_NAME = "receiver_frame_errors.csv"
JSON_NAME = "receiver_frame_errors.json"
CSV_SHA256 = "3bda41089313e37f30d3df8bac56350663f28632bc58bfb684248c7c4ef38403"
JSON_SHA256 = "0b6594b83ead61f747c4da80f9b7e842f693fed5e3106df866d559dbe06efb96"
SOURCE_COMMIT = "860e09bef381aef6cd7a76b804c363f818874ad4"
SOURCE_REPOSITORY = "https://github.com/org-arl/sonique.git"
SCHEMA = (
    "receiver",
    "fft_length",
    "pilot_percent",
    "snr_db",
    "payload_bits",
    "bit_errors",
    "frames",
)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def default_jadejcade_root() -> Path:
    configured = os.environ.get("JADEJCADE_ROOT")
    return Path(configured).expanduser().resolve() if configured else REPO.parent / "JadeJcade"


def validate_source(source_csv: Path, source_json: Path) -> None:
    if sha256(source_csv) != CSV_SHA256:
        raise ValueError(f"unexpected frozen baseline CSV digest: {source_csv}")
    if sha256(source_json) != JSON_SHA256:
        raise ValueError(f"unexpected frozen baseline JSON digest: {source_json}")
    metadata = json.loads(source_json.read_text(encoding="utf-8"))
    if metadata.get("csv_sha256") != CSV_SHA256:
        raise ValueError("baseline JSON does not authenticate the baseline CSV")
    if metadata.get("repository") != SOURCE_REPOSITORY or metadata.get("commit") != SOURCE_COMMIT:
        raise ValueError("baseline source provenance changed")
    if metadata.get("code_rate") != "1/4":
        raise ValueError("baseline code rate changed")
    with source_csv.open(newline="", encoding="utf-8") as handle:
        reader = csv.reader(handle)
        if tuple(next(reader, ())) != SCHEMA:
            raise ValueError("baseline CSV schema changed")


def copy_verified(source_csv: Path, source_json: Path, output_dir: Path) -> tuple[Path, Path]:
    validate_source(source_csv, source_json)
    output_dir.mkdir(parents=True, exist_ok=True)
    output_csv = output_dir / CSV_NAME
    output_json = output_dir / JSON_NAME
    shutil.copyfile(source_csv, output_csv)
    shutil.copyfile(source_json, output_json)
    if sha256(output_csv) != CSV_SHA256 or sha256(output_json) != JSON_SHA256:
        raise RuntimeError("byte-for-byte baseline copy verification failed")
    return output_csv, output_json


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-dir",
        type=Path,
        default=default_jadejcade_root() / SOURCE_RELATIVE,
        help="directory containing the frozen JadeJcade CSV and JSON",
    )
    parser.add_argument("--output-dir", type=Path, default=REPO / "data/baseline")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    output_csv, output_json = copy_verified(
        args.source_dir / CSV_NAME,
        args.source_dir / JSON_NAME,
        args.output_dir,
    )
    print(f"copied {output_csv} sha256={sha256(output_csv)}")
    print(f"copied {output_json} sha256={sha256(output_json)}")
    print("baseline receivers were imported byte-for-byte, not executed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
