#!/usr/bin/env python3
"""Export pinned half-rate physical-input references; never solve a receiver."""
from __future__ import annotations

import argparse
import csv
import gzip
import hashlib
import json
from pathlib import Path
import re

INDEX_SHA256 = "e9232464e35e70fbd721a376d8d434a0c26809300dba1c07c33d73d612d1de6b"
FIVE = ("payload", "transmitted", "replayed", "noise", "received")
SOURCE = "e3a994d5dcfdb78ba5eba14876b0e65b17f80735"
RUNNER = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
EXPORT_SHA256 = {
    1: "e72091bde10e7db415c95a3ae3073a7e21a803d250bc9fb018ea7fb7bc85a71b",
    2: "2c6f49b1604cfc715a4226e73074b1bded350e60d2d49a3329a3db5d86b60b91",
    3: "70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d",
}


def population(hydrophone):
    if type(hydrophone) is not int or hydrophone not in (1, 2, 3):
        raise ValueError("hydrophone must be 1, 2, or 3")
    return [f"{p}-snr{s:02}-red{c}-h{hydrophone}-f{f:02}"
            for p in ("p025", "p05", "p15") for c in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def references(index, hydrophone):
    require(digest(index) == INDEX_SHA256, "Canonical CSV index hash differs")
    cases = {}
    with gzip.open(index, "rt", newline="") as stream:
        for row in csv.DictReader(stream):
            if not row["configuration"].startswith("n1024-r05-") or int(row["hydrophone"]) != hydrophone:
                continue
            pilot = row["configuration"].removeprefix("n1024-r05-")
            snr = float(row["snr_db"])
            require(snr.is_integer(), "Fractional SNR in canonical index")
            identifier = f"{pilot}-snr{int(snr):02}-red{int(row['capture'])}-h{hydrophone}-f{int(row['frame']):02}"
            require(identifier not in cases, f"Duplicate reference: {identifier}")
            require(row["source_commit"] == SOURCE and row["source_runner_sha256"] == RUNNER,
                    f"Unregistered canonical generator: {identifier}")
            values = {name + "_sha256": row[name + "_sha256"] for name in FIVE}
            values.update({name: row[name] for name in ("configuration", "configuration_sha256",
                                                       "source_commit", "source_runner_sha256")})
            for name in (*[name + "_sha256" for name in FIVE], "configuration_sha256"):
                require(re.fullmatch(r"[0-9a-f]{64}", values[name]), f"Invalid hash: {identifier}/{name}")
            values.update({name: int(row[name]) for name in ("snapshot", "payload_seed", "noise_seed", "payload_bits")})
            require(values["payload_bits"] == {"p025": 4834, "p05": 4574, "p15": 3554}.get(pilot)
                    and values["snapshot"] > 0 and values["payload_seed"] > 0 and values["noise_seed"] > 0,
                    f"Invalid payload/snapshot/seed geometry: {identifier}")
            cases[identifier] = values
    ordered = population(hydrophone)
    expected = ordered if hydrophone == 1 else ordered[:8272]
    require(set(cases) == set(expected), "Canonical reference coverage differs from registered prefix")
    return [(identifier, cases[identifier]) for identifier in expected]


def render(index, hydrophone):
    cases = references(index, hydrophone)
    metadata = dict(N=1024, rate="1/2", hydrophone=hydrophone,
                    index_sha256=INDEX_SHA256, reference_case_count=len(cases),
                    population_total_cases=9024, case_start=1, case_end=len(cases),
                    corrected_hash_is_receiver_specific=True)
    def value(item):
        if isinstance(item, bool):
            return str(item).lower()
        return str(item) if isinstance(item, int) else json.dumps(item, ensure_ascii=True)
    lines = ["# Generated from the pinned canonical CSV; no receiver solve.", "[metadata]"]
    lines += [f"{key} = {value(item)}" for key, item in sorted(metadata.items())]
    for identifier, record in cases:
        lines += ["", f"[cases.{json.dumps(identifier)}]"]
        lines += [f"{key} = {value(item)}" for key, item in sorted(record.items())]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", required=True, type=Path)
    parser.add_argument("--hydrophone", required=True, type=int, choices=(1, 2, 3))
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = render(args.index, args.hydrophone)
    require(hashlib.sha256(data.encode("utf-8")).hexdigest() == EXPORT_SHA256[args.hydrophone],
            "Reference export bytes differ from the registered export")
    if args.check:
        require(args.output.read_text() == data, "Generated reference file differs")
    else:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        with args.output.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(data)
    print(json.dumps(dict(status="pass", receiver_solves=0, hydrophone=args.hydrophone,
                          reference_cases=9024 if args.hydrophone == 1 else 8272,
                          output=str(args.output.resolve()), sha256=digest(args.output))))


if __name__ == "__main__":
    main()
