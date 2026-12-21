#!/usr/bin/env python3
"""Generate the requested integer-valid pilot geometries.

The modem inserts an integer number of QPSK pilot tones per OFDM symbol.
This tool chooses one common coded-bit fraction for N=1024 and N=2048 so
comparisons remain apples-to-apples across block lengths.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path


PILOTS = (7, 10, 12, 18, 20, 22)
PILOT_TONES_PER_SYMBOL = {
    1024: {7: 71, 10: 102, 12: 122, 18: 184, 20: 204, 22: 224},
    2048: {7: 142, 10: 204, 12: 244, 18: 368, 20: 408, 22: 448},
}
GEOMETRY = {
    1024: {"n": 10200, "k": {"1/4": 2550, "1/2": 5100}, "symbols": 5},
    2048: {"n": 12240, "k": {"1/4": 3060, "1/2": 6120}, "symbols": 3},
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def replace_number(text: str, key: str, value: int | float) -> str:
    rendered = repr(value)
    pattern = rf"(?m)^(\s*{re.escape(key)}\s*=\s*)[^\r\n]+$"
    updated, count = re.subn(pattern, rf"\g<1>{rendered}", text)
    if count != 1:
        raise ValueError(f"expected one {key} assignment, found {count}")
    return updated


def replace_list(text: str, key: str, values: list[int]) -> str:
    rendered = "[" + ", ".join(str(value) for value in values) + "]"
    pattern = rf"(?m)^(\s*{re.escape(key)}\s*=\s*)[^\r\n]+$"
    updated, count = re.subn(pattern, rf"\g<1>{rendered}", text)
    if count != 1:
        raise ValueError(f"expected one {key} assignment, found {count}")
    return updated


def make_config(template: Path, output: Path, N: int, rate: str, pilot: int) -> dict:
    geometry = GEOMETRY[N]
    tones = PILOT_TONES_PER_SYMBOL[N][pilot]
    known = tones * geometry["symbols"] * 2
    k = geometry["k"][rate]
    fraction = known / geometry["n"]
    payload = k - known - 16
    if payload <= 0:
        raise ValueError(f"pilot geometry leaves no payload: N={N}, rate={rate}, p={pilot}")
    text = template.read_text(encoding="utf-8")
    text = replace_number(text, "payload_bits", payload)
    text = replace_number(text, "pilot_fraction", fraction)
    text = replace_number(text, "inner_pilot_ratio", known / k)
    text = replace_list(text, "snr_db", [10, 20, 30])
    output.write_text(text, encoding="utf-8", newline="\n")
    return {
        "nominal_percent": pilot,
        "pilot_tones_per_symbol": tones,
        "known_bits": known,
        "coded_bits": geometry["n"],
        "realized_fraction": fraction,
        "realized_percent": fraction * 100,
        "payload_bits": payload,
        "sha256": sha256(output),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--template-root", type=Path, required=True)
    parser.add_argument("--output-root", type=Path, required=True)
    args = parser.parse_args()
    root = args.template_root.resolve(strict=True)
    out = args.output_root.resolve()
    out.mkdir(parents=True, exist_ok=True)

    records = []
    for N in (1024, 2048):
        for rate in ("1/4", "1/2"):
            rate_tag = "" if rate == "1/4" else "-r05"
            template_name = f"n{N}{rate_tag}-p15.toml"
            template = root / template_name
            if not template.is_file():
                # The archived N=2048 rate-1/2 closure retained p12 as its
                # representative template instead of p15.
                if N == 2048 and rate == "1/2":
                    template = root / "n2048-r05-p12.toml"
                if not template.is_file():
                    raise SystemExit(f"missing template: {template}")
            for pilot in PILOTS:
                label = f"p{pilot:02d}"
                name = f"n{N}{rate_tag}-{label}.toml"
                record = make_config(template, out / name, N, rate, pilot)
                records.append({"N": N, "rate": rate, "configuration": name[:-5], **record})

    manifest = {
        "schema_version": 1,
        "nominal_pilot_percent": list(PILOTS),
        "snr_db": [10, 20, 30],
        "captures": [1, 2, 3, 4],
        "frames": list(range(1, 48)),
        "template_root": str(root),
        "template_sha256": {
            path.name: sha256(path)
            for path in sorted(root.glob("n*.toml"))
            if path.name in {"n1024-p15.toml", "n1024-r05-p15.toml", "n2048-p15.toml", "n2048-r05-p12.toml"}
        },
        "configurations": records,
        "planned_case_solves": 54144,
    }
    (out / "manifest.json").write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n"
    )
    print(json.dumps({"configs": len(records), "planned_case_solves": 54144}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
