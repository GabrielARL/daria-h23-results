#!/usr/bin/env python3.11
"""Generate the fresh anchor/screen registry for one authenticated hydrophone.

The generator trusts no path merely because it appears in a scaffold.  It
authenticates the scaffold campaign, reference receipt, reference index, and
all four retained DARIA frame tables before emitting a registry.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import os
from pathlib import Path
import tempfile
import tomllib


EXPECTED_SCAFFOLD_ATTEMPTS = {
    1: "REBECCA-FAST-FULL-RED-CURVE-001",
    2: "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3: "REBECCA-FAST-FULL-RED-H3-CURVE-001",
}
REFERENCE_TOTALS = {
    1: {"total_errors": 857_567, "strict_successes": 4_070,
        "zero_error_cells": 56},
    2: {"total_errors": 546_477, "strict_successes": 4_546,
        "zero_error_cells": 63},
    3: {"total_errors": 417_467, "strict_successes": 5_637,
        "zero_error_cells": 89},
}
IDENTITY_FIELDS = (
    "snapshot", "payload_seed", "noise_seed", "payload_bits",
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256",
)
SELECTED_CASES = (
    ("p05", 30, 1, 23, "anchor"),
    ("p025", 12, 1, 42, "screen5"),
    ("p025", 16, 2, 10, "screen5"),
    ("p05", 8, 3, 4, "screen5"),
    ("p05", 6, 4, 23, "screen5"),
    ("p15", 2, 4, 25, "screen5"),
)
CONFIGURATIONS = {
    "p025": "n1024-p025",
    "p05": "n1024-p05",
    "p15": "n1024-p15",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def boolean(value: str) -> bool:
    normalized = value.strip().lower()
    if normalized == "true":
        return True
    if normalized == "false":
        return False
    raise SystemExit(f"invalid Boolean in retained frames table: {value!r}")


def case_id(pilot: str, snr: int, capture: int, hydrophone: int, frame: int) -> str:
    return (
        f"{pilot}-snr{snr:02d}-red{capture}-"
        f"h{hydrophone}-f{frame:02d}"
    )


def normalized_payload_errors(row: dict[str, str]) -> int:
    return int(row["payload_errors"])


def normalized_strict_success(row: dict[str, str]) -> bool:
    return boolean(row["strict_packet_success"])


def verify_usable_old_row(row: dict[str, str], identifier: str) -> None:
    """Require the scaffold receipt's authenticated CAJODE/DARIA schema."""

    required = (
        row.get("receiver") == "cajode"
        and boolean(row.get("acquisition_succeeded", "false"))
        and boolean(row.get("returned_word", "false"))
        and boolean(row.get("scored", "false"))
        and row.get("numerical_status") == "passed"
    )
    if not required:
        raise SystemExit(f"retained DARIA case is not usable: {identifier}")
    if not boolean(row.get("known_bits_valid", "false")):
        raise SystemExit(f"retained DARIA fixed bits failed: {identifier}")


def verify_identity(
    old_row: dict[str, str], reference_row: dict[str, str], identifier: str
) -> None:
    exact_fields = (
        "case_id", "pilot_id", "capture", "hydrophone", "frame",
        *IDENTITY_FIELDS,
    )
    for field in exact_fields:
        if old_row.get(field) != reference_row.get(field):
            raise SystemExit(
                f"retained DARIA {field} differs from scaffold index: {identifier}"
            )
    if float(old_row["snr_db"]) != float(reference_row["snr_db"]):
        raise SystemExit(
            f"retained DARIA snr_db differs from scaffold index: {identifier}"
        )


def render_registry(scaffold: Path) -> str:
    scaffold_manifest = scaffold / "campaign.toml"
    campaign = load(scaffold_manifest)
    hydrophone = int(campaign.get("population", {}).get("hydrophone", 0))
    if hydrophone not in EXPECTED_SCAFFOLD_ATTEMPTS:
        raise SystemExit(f"unsupported scaffold hydrophone: {hydrophone}")
    expected_attempt = EXPECTED_SCAFFOLD_ATTEMPTS[hydrophone]
    if campaign.get("attempt_id") != expected_attempt:
        raise SystemExit(
            f"scaffold attempt differs: {campaign.get('attempt_id')!r} "
            f"!= {expected_attempt!r}"
        )

    paths = campaign.get("paths", {})
    provenance = campaign.get("provenance", {})
    reference_index = scaffold / paths["reference_index"]
    reference_receipt = scaffold / paths["reference_receipt"]
    if sha256(reference_index) != provenance.get("reference_index_sha256"):
        raise SystemExit("scaffold reference index hash differs")
    if sha256(reference_receipt) != provenance.get("reference_receipt_sha256"):
        raise SystemExit("scaffold reference receipt hash differs")

    receipt = load(reference_receipt)
    required_receipt = {
        "status": "passed",
        "expected_cases": 9024,
        "indexed_cases": 9024,
        "hydrophone": hydrophone,
        "coral_daria_identity_equal": True,
        "reference_index_sha256": provenance["reference_index_sha256"],
    }
    for key, expected in required_receipt.items():
        if receipt.get(key) != expected:
            raise SystemExit(
                f"reference receipt {key} differs: {receipt.get(key)!r}"
            )

    reference_rows: dict[str, dict[str, str]] = {}
    with reference_index.open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            identifier = row["case_id"]
            if identifier in reference_rows:
                raise SystemExit(f"duplicate scaffold reference case: {identifier}")
            if int(row["hydrophone"]) != hydrophone:
                raise SystemExit("scaffold reference index mixes hydrophones")
            reference_rows[identifier] = row
    if len(reference_rows) != 9024:
        raise SystemExit(
            f"scaffold reference index has {len(reference_rows)} cases, not 9024"
        )

    sources: dict[int, dict] = {}
    rows: dict[str, dict[str, str]] = {}
    for source in receipt.get("daria_sources", []):
        capture = int(source["capture"])
        if int(source["hydrophone"]) != hydrophone:
            raise SystemExit("retained DARIA source hydrophone differs")
        if capture in sources:
            raise SystemExit(f"duplicate retained source for capture {capture}")
        path = Path(source["path"]).resolve(strict=True)
        expected_sha = source["sha256"]
        if sha256(path) != expected_sha:
            raise SystemExit(f"retained DARIA source hash differs: {path}")
        attempts: set[str] = set()
        capture_rows = 0
        with path.open(newline="", encoding="utf-8") as handle:
            reader = csv.DictReader(handle)
            for row in reader:
                if (
                    row.get("pilot_id") not in CONFIGURATIONS
                    or int(row["hydrophone"]) != hydrophone
                    or int(row["capture"]) != capture
                ):
                    continue
                identifier = row["case_id"]
                if identifier in rows:
                    raise SystemExit(f"duplicate retained case: {identifier}")
                reference_row = reference_rows.get(identifier)
                if reference_row is None:
                    raise SystemExit(
                        f"retained DARIA case absent from scaffold index: {identifier}"
                    )
                verify_usable_old_row(row, identifier)
                verify_identity(row, reference_row, identifier)
                rows[identifier] = row
                attempts.add(row["attempt_id"])
                capture_rows += 1
        if capture_rows != 2256:
            raise SystemExit(
                f"retained DARIA Red {capture} has {capture_rows} selected cases, not 2256"
            )
        if len(attempts) != 1:
            raise SystemExit(
                f"retained DARIA Red {capture} mixes attempt identities"
            )
        sources[capture] = {
            "path": str(path),
            "sha256": expected_sha,
            "attempt_id": next(iter(attempts)),
        }
    if set(sources) != {1, 2, 3, 4}:
        raise SystemExit("reference receipt does not pin four capture sources")
    if any(not source["attempt_id"] for source in sources.values()):
        raise SystemExit("retained DARIA source attempt identity is absent")
    if set(rows) != set(reference_rows):
        raise SystemExit(
            "retained DARIA population differs from the scaffold identity index"
        )

    total_errors = sum(normalized_payload_errors(row) for row in rows.values())
    strict_successes = sum(
        normalized_strict_success(row) for row in rows.values()
    )
    cell_errors: dict[tuple[str, int, int], int] = {}
    for row in rows.values():
        key = (row["pilot_id"], int(row["capture"]), int(float(row["snr_db"])))
        cell_errors[key] = cell_errors.get(key, 0) + normalized_payload_errors(row)
    totals = {
        "total_errors": total_errors,
        "strict_successes": strict_successes,
        "zero_error_cells": sum(value == 0 for value in cell_errors.values()),
    }
    if len(cell_errors) != 192:
        raise SystemExit(f"retained DARIA has {len(cell_errors)} cells, not 192")
    if totals != REFERENCE_TOTALS[hydrophone]:
        raise SystemExit(
            f"retained DARIA registered totals differ: {totals!r}"
        )

    selected: list[tuple[tuple[str, int, int, int, str], dict[str, str]]] = []
    for spec in SELECTED_CASES:
        pilot, snr, capture, frame, _profile = spec
        identifier = case_id(pilot, snr, capture, hydrophone, frame)
        row = rows.get(identifier)
        if row is None:
            raise SystemExit(f"retained DARIA case is absent: {identifier}")
        verify_usable_old_row(row, identifier)
        selected.append((spec, row))

    anchor_ids = [
        case_id(p, s, c, hydrophone, f)
        for p, s, c, f, profile in SELECTED_CASES
        if profile == "anchor"
    ]
    screen_ids = [
        case_id(p, s, c, hydrophone, f)
        for p, s, c, f, profile in SELECTED_CASES
        if profile == "screen5"
    ]
    lines = [
        "schema_version = 1",
        f"hydrophone = {hydrophone}",
        f"scaffold_attempt_id = {quote(expected_attempt)}",
        f"scaffold_campaign_sha256 = {quote(sha256(scaffold_manifest))}",
        f"reference_index_sha256 = {quote(sha256(reference_index))}",
        f"reference_receipt_sha256 = {quote(sha256(reference_receipt))}",
        "",
        "[profiles.anchor]",
        'description = "Fresh two-repeat gate on this hydrophone"',
        "case_ids = [" + ", ".join(quote(value) for value in anchor_ids) + "]",
        "repeats = 2",
        "require_deterministic_repeats = true",
        "max_warmed_seconds = 60.0",
        "max_warmed_allocated_bytes = 6442450944",
        "",
        "[old_reference_totals]",
        "cases = 9024",
        "cells = 192",
        f"total_errors = {totals['total_errors']}",
        f"strict_successes = {totals['strict_successes']}",
        f"zero_error_cells = {totals['zero_error_cells']}",
        'reference_role = "retained DARIA comparison"',
        "",
        "[profiles.screen5]",
        'description = "Fresh five-case all-capture and all-pilot-ratio screen on this hydrophone"',
        "case_ids = [",
        *(f"  {quote(value)}," for value in screen_ids),
        "]",
        "repeats = 1",
        "require_deterministic_repeats = false",
        "max_warmed_seconds = 60.0",
        "max_warmed_allocated_bytes = 6442450944",
        "",
    ]
    for capture in sorted(sources):
        source = sources[capture]
        lines.extend(
            [
                f"[old_daria.capture{capture}]",
                f"path = {quote(source['path'])}",
                f"sha256 = {quote(source['sha256'])}",
                f"attempt_id = {quote(source['attempt_id'])}",
                "",
            ]
        )
    for (pilot, snr, capture, frame, _profile), row in selected:
        identifier = case_id(pilot, snr, capture, hydrophone, frame)
        lines.extend(
            [
                "[[cases]]",
                f"case_id = {quote(identifier)}",
                f"configuration = {quote(CONFIGURATIONS[pilot])}",
                f"pilot_id = {quote(pilot)}",
                f"capture = {capture}",
                f"hydrophone = {hydrophone}",
                f"snr_db = {float(snr)!r}",
                f"frame = {frame}",
                f"old_daria_payload_errors = {normalized_payload_errors(row)}",
                f"old_daria_syndrome = {int(row['syndrome'])}",
                "old_daria_crc_valid = "
                + ("true" if boolean(row["crc_valid"]) else "false"),
                "old_daria_strict_packet_success = "
                + (
                    "true"
                    if normalized_strict_success(row)
                    else "false"
                ),
                "",
            ]
        )
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    scaffold = args.scaffold.resolve(strict=True)
    rendered = render_registry(scaffold)
    if args.check:
        print(rendered, end="")
        return 0
    if args.out is None:
        raise SystemExit("--out is required unless --check is used")
    destination = args.out.absolute()
    if destination.exists():
        raise SystemExit(f"refusing to replace registry: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=destination.name + ".staging-", dir=destination.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(rendered)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, destination)
        directory = os.open(destination.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    except BaseException:
        temporary.unlink(missing_ok=True)
        raise
    print(f"generated authenticated registry: {destination}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
