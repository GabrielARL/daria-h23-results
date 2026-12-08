#!/usr/bin/env python3.11
"""Generate the frozen anchor, screen, and 376-case ablation registry."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import tempfile
import tomllib


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def scalar(value: object) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return quote(value)
    raise TypeError(type(value))


def emit_table(lines: list[str], name: str, values: dict[str, object]) -> None:
    lines.append(f"[{name}]")
    for key, value in values.items():
        if isinstance(value, list):
            encoded = "[" + ", ".join(scalar(item) for item in value) + "]"
        else:
            encoded = scalar(value)
        lines.append(f"{key} = {encoded}")
    lines.append("")


def emit_case(lines: list[str], record: dict[str, object]) -> None:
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
    anchor_ids = list(base["profiles"]["anchor"]["case_ids"])
    screen_ids = list(base["profiles"]["screen5"]["case_ids"])
    slab_ids = [
        f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
        for snr in range(0, 15, 2)
        for frame in range(1, 48)
    ]
    if len(slab_ids) != 376 or len(set(slab_ids)) != 376:
        raise SystemExit("slab population is not exactly 376 unique cases")

    lines = ["schema_version = 1", ""]
    emit_table(lines, "profiles.ablation_anchor", {
        "description": "Two-repeat DARIA simplification anchor",
        "case_ids": anchor_ids,
        "repeats": 2,
        "require_deterministic_repeats": True,
        "max_warmed_seconds": 60.0,
        "max_warmed_allocated_bytes": 6442450944,
    })
    emit_table(lines, "profiles.ablation_screen", {
        "description": "Five-case DARIA simplification screen",
        "case_ids": screen_ids,
        "repeats": 1,
        "require_deterministic_repeats": False,
        "max_warmed_seconds": 60.0,
        "max_warmed_allocated_bytes": 6442450944,
    })
    emit_table(lines, "profiles.ablation_slab376", {
        "description": "Frozen ordinals 1 through 376 population slab",
        "case_ids": slab_ids,
        "repeats": 1,
        "require_deterministic_repeats": False,
        "max_warmed_seconds": 60.0,
        "max_warmed_allocated_bytes": 6442450944,
    })

    for capture in range(1, 5):
        emit_table(lines, f"old_daria.capture{capture}",
                   dict(base["old_daria"][f"capture{capture}"]))

    emitted: set[str] = set()
    for case_id in anchor_ids + screen_ids:
        record = dict(by_id[case_id])
        emit_case(lines, record)
        emitted.add(case_id)
    for snr in range(0, 15, 2):
        for frame in range(1, 48):
            case_id = f"p025-snr{snr:02d}-red1-h1-f{frame:02d}"
            if case_id in emitted:
                continue
            emit_case(lines, {
                "case_id": case_id,
                "configuration": "n1024-p025",
                "pilot_id": "p025",
                "capture": 1,
                "snr_db": float(snr),
                "frame": frame,
            })
            emitted.add(case_id)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=args.out.name + ".staging-", dir=args.out.parent)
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

