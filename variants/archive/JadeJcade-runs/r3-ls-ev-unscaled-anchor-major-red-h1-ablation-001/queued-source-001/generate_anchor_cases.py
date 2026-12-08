#!/usr/bin/env python3.11
"""Generate the immutable two-repeat integrity-anchor registry."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import tempfile
import tomllib
from typing import Any


ANCHOR_ID = "p05-snr30-red1-h1-f23"


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def scalar(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return quote(value)
    raise TypeError(f"unsupported TOML scalar: {type(value)}")


def emit_table(lines: list[str], name: str, values: dict[str, Any]) -> None:
    lines.append(f"[{name}]")
    for key, value in values.items():
        encoded = (
            "[" + ", ".join(scalar(item) for item in value) + "]"
            if isinstance(value, list) else scalar(value)
        )
        lines.append(f"{key} = {encoded}")
    lines.append("")


def emit_case(lines: list[str], record: dict[str, Any]) -> None:
    lines.append("[[cases]]")
    for key, value in record.items():
        lines.append(f"{key} = {scalar(value)}")
    lines.append("")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    if args.out.exists():
        raise SystemExit(f"refusing to replace {args.out}")
    with args.base.open("rb") as handle:
        base = tomllib.load(handle)
    if base.get("schema_version") != 1:
        raise SystemExit("unsupported base registry")
    by_id = {str(item["case_id"]): item for item in base["cases"]}
    if ANCHOR_ID not in by_id:
        raise SystemExit(f"anchor case is absent from base registry: {ANCHOR_ID}")
    base_anchor = list(base.get("profiles", {}).get("anchor", {}).get("case_ids", []))
    if base_anchor != [ANCHOR_ID]:
        raise SystemExit(f"base anchor identity differs: {base_anchor}")

    lines = ["schema_version = 1", ""]
    emit_table(lines, "profiles.dedicated_anchor", {
        "description": "Two-repeat exact EV plus unscaled-anchor integrity gate",
        "case_ids": [ANCHOR_ID],
        "repeats": 2,
        "require_deterministic_repeats": True,
        "max_warmed_seconds": 60.0,
        "max_warmed_allocated_bytes": 6442450944,
    })
    for capture in range(1, 5):
        emit_table(
            lines,
            f"old_daria.capture{capture}",
            dict(base["old_daria"][f"capture{capture}"]),
        )
    emit_case(lines, dict(by_id[ANCHOR_ID]))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=args.out.name + ".staging-", dir=args.out.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write("\n".join(lines))
            handle.flush()
            os.fsync(handle.fileno())
        if args.out.exists():
            raise SystemExit(f"refusing to replace {args.out}")
        os.replace(temporary, args.out)
        directory = os.open(args.out.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if temporary.exists():
            temporary.unlink()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
