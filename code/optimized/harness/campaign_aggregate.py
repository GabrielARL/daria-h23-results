#!/usr/bin/env python3.11
"""Authenticate and aggregate one fixed 9,024-case DARIA hydrophone campaign.

Every returned payload is scored. CRC, syndrome, and numerical status are
reported but never used to select rows out of the error totals. A campaign
cannot pass unless all rows are atomic, identity-matched, payload-bearing,
and numerically eligible.
"""

from __future__ import annotations

import argparse
import csv
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import tempfile
import tomllib
from typing import Any, Iterable, Mapping, Sequence


EXPECTED_CASES = 9_024
EXPECTED_CELLS = 192
REGISTERED_OLD_TOTALS = {
    1: {"total_errors": 857_567, "strict_successes": 4_070,
        "zero_error_cells": 56},
    2: {"total_errors": 546_477, "strict_successes": 4_546,
        "zero_error_cells": 63},
    3: {"total_errors": 417_467, "strict_successes": 5_637,
        "zero_error_cells": 89},
}
PILOTS = ("p025", "p05", "p15")
CONFIGURATIONS = ("n1024-p025", "n1024-p05", "n1024-p15")
CAPTURES = (1, 2, 3, 4)
SNRS = tuple(range(0, 31, 2))
FRAMES = tuple(range(1, 48))
PHYSICAL_HASH_FIELDS = (
    "capture_sha256",
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
CASE_ARTIFACTS = frozenset(
    {
        "input.toml",
        "lfm_trace.bin",
        "trace.bin",
        "payload.bin",
        "decoder-bits.bin",
        "posterior.bin",
        "terminal-channel.bin",
        "result.toml",
    }
)
DEFAULT_GITHUB_ROOT = Path("/home/gabiel/Documents/GitHub")


@dataclass(frozen=True)
class OldSource:
    capture: int
    path: str
    sha256: str
    hydrophone: int


class IntegrityError(RuntimeError):
    """A durable campaign or reference artifact failed authentication."""


@dataclass(frozen=True)
class CaseSpec:
    ordinal: int
    configuration: str
    pilot: str
    capture: int
    snr_db: int
    frame: int
    hydrophone: int

    @property
    def case_id(self) -> str:
        return (
            f"{self.pilot}-snr{self.snr_db:02d}-red{self.capture}-"
            f"h{self.hydrophone}-f{self.frame:02d}"
        )

    @property
    def cell(self) -> tuple[str, int, int]:
        return (self.pilot, self.capture, self.snr_db)

    @property
    def relative_directory(self) -> Path:
        return Path(
            "cases",
            self.pilot,
            f"red{self.capture}",
            f"h{self.hydrophone}",
            f"s{self.snr_db:02d}",
            f"f{self.frame:02d}",
        )


@dataclass(frozen=True)
class OldCase:
    case_id: str
    pilot: str
    capture: int
    snr_db: int
    frame: int
    payload_bits: int
    payload_errors: int
    strict_packet_success: bool
    snapshot: int
    payload_seed: int
    noise_seed: int
    physical_hashes: Mapping[str, str]
    source_path: str
    source_sha256: str


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def verify_campaign_provenance(
    campaign: Path, manifest: Mapping[str, Any]
) -> dict[str, dict[str, str]]:
    """Re-hash every manifest-pinned source and authorization receipt."""

    campaign = campaign.resolve(strict=True)
    snapshot = (campaign / "source-snapshot").resolve(strict=True)
    verified: dict[str, dict[str, str]] = {}

    def verify_file(
        label: str, path_value: Any, hash_value: Any, *, frozen: bool
    ) -> None:
        if not isinstance(path_value, str) or not isinstance(hash_value, str):
            raise IntegrityError(f"manifest {label} path/hash is absent")
        path = Path(path_value).resolve(strict=True)
        if not path.is_file():
            raise IntegrityError(f"manifest {label} is not a file: {path}")
        if frozen and not path.is_relative_to(snapshot):
            raise IntegrityError(f"manifest {label} is outside source snapshot")
        actual = sha256_file(path)
        if actual != hash_value:
            raise IntegrityError(f"manifest {label} hash differs: {actual}")
        verified[label] = {"path": str(path), "sha256": actual}

    candidate = manifest.get("candidate", {})
    verify_file(
        "candidate", candidate.get("path"), candidate.get("sha256"), frozen=True
    )
    for gate_name in ("anchor", "screen"):
        gate = manifest.get(gate_name, {})
        verify_file(gate_name, gate.get("path"), gate.get("sha256"), frozen=True)

    harness = manifest.get("harness", {})
    required_harness = (
        "campaign_worker",
        "adapter",
        "cases",
        "prepare_campaign",
        "profile_runner",
        "campaign_aggregate",
    )
    for name in required_harness:
        verify_file(
            f"harness.{name}",
            harness.get(name),
            harness.get(name + "_sha256"),
            frozen=True,
        )

    scaffold = manifest.get("scaffold", {})
    scaffold_root_value = scaffold.get("path")
    if not isinstance(scaffold_root_value, str):
        raise IntegrityError("manifest scaffold path is absent")
    scaffold_manifest = Path(scaffold_root_value).resolve(strict=True) / "campaign.toml"
    verify_file(
        "scaffold.campaign",
        str(scaffold_manifest),
        scaffold.get("campaign_toml_sha256"),
        frozen=False,
    )
    return verified


def old_sources_from_manifest(
    manifest: Mapping[str, Any], hydrophone: int
) -> tuple[OldSource, ...]:
    """Authenticate and return the scaffold-pinned retained DARIA sources."""

    scaffold_value = manifest.get("scaffold", {}).get("path")
    if not isinstance(scaffold_value, str):
        raise IntegrityError("manifest scaffold path is absent")
    scaffold = Path(scaffold_value).resolve(strict=True)
    scaffold_manifest = load_toml(scaffold / "campaign.toml")
    if int(scaffold_manifest.get("population", {}).get("hydrophone", 0)) != hydrophone:
        raise IntegrityError("scaffold hydrophone differs from campaign")
    paths = scaffold_manifest.get("paths", {})
    provenance = scaffold_manifest.get("provenance", {})
    reference_index = scaffold / paths.get("reference_index", "")
    reference_receipt = scaffold / paths.get("reference_receipt", "")
    if not reference_index.is_file() or sha256_file(reference_index) != provenance.get(
        "reference_index_sha256"
    ):
        raise IntegrityError("scaffold reference index hash differs")
    if not reference_receipt.is_file() or sha256_file(
        reference_receipt
    ) != provenance.get("reference_receipt_sha256"):
        raise IntegrityError("scaffold reference receipt hash differs")
    receipt = load_toml(reference_receipt)
    required = {
        "status": "passed",
        "expected_cases": EXPECTED_CASES,
        "indexed_cases": EXPECTED_CASES,
        "hydrophone": hydrophone,
        "coral_daria_identity_equal": True,
        "reference_index_sha256": provenance.get("reference_index_sha256"),
    }
    for key, expected in required.items():
        if receipt.get(key) != expected:
            raise IntegrityError(f"reference receipt {key} differs")
    reference_root = os.environ.get("DARIA_REFERENCE_ROOT", "")
    if not reference_root:
        raise IntegrityError("DARIA_REFERENCE_ROOT is unset")
    resolved_sources: list[OldSource] = []
    for item in receipt.get("daria_sources", []):
        capture = int(item["capture"])
        item_hydrophone = int(item["hydrophone"])
        path = (
            Path(reference_root)
            / f"h{item_hydrophone}"
            / f"red{capture}.csv"
        ).resolve(strict=True)
        resolved_sources.append(
            OldSource(
                capture=capture,
                path=str(path),
                sha256=str(item["sha256"]),
                hydrophone=item_hydrophone,
            )
        )
    sources = tuple(resolved_sources)
    if {source.capture for source in sources} != set(CAPTURES) or len(sources) != 4:
        raise IntegrityError("reference receipt does not pin four DARIA sources")
    if any(source.hydrophone != hydrophone for source in sources):
        raise IntegrityError("retained DARIA source hydrophone differs")
    return sources


def parse_bool(value: Any, label: str) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, str) and value.lower() in {"true", "false"}:
        return value.lower() == "true"
    raise IntegrityError(f"{label} is not Boolean: {value!r}")


def spec_from_ordinal(ordinal: int, hydrophone: int = 1) -> CaseSpec:
    if not 1 <= ordinal <= EXPECTED_CASES:
        raise ValueError(f"ordinal must be in 1:{EXPECTED_CASES}")
    if hydrophone not in (1, 2, 3):
        raise ValueError("hydrophone must be 1, 2, or 3")
    remainder = ordinal - 1
    frame = remainder % len(FRAMES) + 1
    remainder //= len(FRAMES)
    snr_index = remainder % len(SNRS)
    remainder //= len(SNRS)
    capture = remainder % len(CAPTURES) + 1
    configuration_index = remainder // len(CAPTURES)
    return CaseSpec(
        ordinal=ordinal,
        configuration=CONFIGURATIONS[configuration_index],
        pilot=PILOTS[configuration_index],
        capture=capture,
        snr_db=SNRS[snr_index],
        frame=frame,
        hydrophone=hydrophone,
    )


def expected_specs(hydrophone: int = 1) -> tuple[CaseSpec, ...]:
    return tuple(
        spec_from_ordinal(value, hydrophone)
        for value in range(1, EXPECTED_CASES + 1)
    )


def case_completion_digest(
    campaign: Path, specs: Sequence[CaseSpec]
) -> str:
    """Bind an aggregate to the exact ordered set of atomic case receipts."""

    digest = hashlib.sha256()
    for spec in specs:
        relative = spec.relative_directory / "completion.toml"
        completion = campaign / relative
        receipt_sha256 = sha256_file(completion) if completion.is_file() else "MISSING"
        digest.update(relative.as_posix().encode("utf-8"))
        digest.update(b"\0")
        digest.update(receipt_sha256.encode("ascii"))
        digest.update(b"\n")
    return digest.hexdigest()


def _required_csv_columns(reader: csv.DictReader, path: Path) -> None:
    required = {
        "case_id",
        "pilot_id",
        "capture",
        "hydrophone",
        "snr_db",
        "frame",
        "snapshot",
        "payload_seed",
        "noise_seed",
        "payload_bits",
        "payload_errors",
        "strict_packet_success",
        "scored",
        *PHYSICAL_HASH_FIELDS,
    }
    missing = required.difference(reader.fieldnames or ())
    if missing:
        raise IntegrityError(f"old reference {path} lacks columns {sorted(missing)}")


def load_old_reference(
    github_root: Path = DEFAULT_GITHUB_ROOT,
    sources: Sequence[OldSource] = (),
    specs: Sequence[CaseSpec] | None = None,
    enforce_registered_totals: bool = True,
) -> dict[str, OldCase]:
    """Load and authenticate four scaffold-pinned retained DARIA frame files."""

    if not sources:
        raise IntegrityError("no retained DARIA sources were provided")
    hydrophones = {source.hydrophone for source in sources}
    if len(hydrophones) != 1:
        raise IntegrityError("retained DARIA sources mix hydrophones")
    hydrophone = next(iter(hydrophones))
    selected_specs = expected_specs(hydrophone) if specs is None else tuple(specs)
    expected_ids = {spec.case_id for spec in selected_specs}
    records: dict[str, OldCase] = {}
    for source in sources:
        source_path = Path(source.path)
        path = source_path if source_path.is_absolute() else github_root / source_path
        if not path.is_file():
            raise IntegrityError(f"old DARIA source is absent: {path}")
        actual_sha = sha256_file(path)
        if actual_sha != source.sha256:
            raise IntegrityError(
                f"old DARIA source hash differs: {path}: {actual_sha}"
            )
        with path.open(newline="", encoding="utf-8") as handle:
            reader = csv.DictReader(handle)
            _required_csv_columns(reader, path)
            for row in reader:
                if (
                    row["pilot_id"] not in PILOTS
                    or int(row["hydrophone"]) != hydrophone
                ):
                    continue
                case_id = row["case_id"]
                if case_id not in expected_ids:
                    continue
                capture = int(row["capture"])
                if capture != source.capture:
                    raise IntegrityError(
                        f"old source capture mismatch for {case_id}: {capture}"
                    )
                if not parse_bool(row["scored"], f"{case_id} scored"):
                    raise IntegrityError(f"old DARIA row was not scored: {case_id}")
                if case_id in records:
                    raise IntegrityError(f"duplicate old DARIA case: {case_id}")
                records[case_id] = OldCase(
                    case_id=case_id,
                    pilot=row["pilot_id"],
                    capture=capture,
                    snr_db=int(float(row["snr_db"])),
                    frame=int(row["frame"]),
                    payload_bits=int(row["payload_bits"]),
                    payload_errors=int(row["payload_errors"]),
                    strict_packet_success=parse_bool(
                        row["strict_packet_success"],
                        f"{case_id} strict_packet_success",
                    ),
                    snapshot=int(row["snapshot"]),
                    payload_seed=int(row["payload_seed"]),
                    noise_seed=int(row["noise_seed"]),
                    physical_hashes={field: row[field] for field in PHYSICAL_HASH_FIELDS},
                    source_path=str(path),
                    source_sha256=source.sha256,
                )
    missing = expected_ids.difference(records)
    extras = set(records).difference(expected_ids)
    if missing or extras:
        raise IntegrityError(
            f"old reference population differs: missing={len(missing)} extras={len(extras)}"
        )
    if enforce_registered_totals and len(selected_specs) == EXPECTED_CASES:
        cells: dict[tuple[str, int, int], int] = {}
        for old in records.values():
            key = (old.pilot, old.capture, old.snr_db)
            cells[key] = cells.get(key, 0) + old.payload_errors
        registered = REGISTERED_OLD_TOTALS.get(hydrophone)
        if registered is None:
            raise IntegrityError(
                f"no registered DARIA totals for hydrophone {hydrophone}"
            )
        checks = {
            "case count": (len(records), EXPECTED_CASES),
            "cell count": (len(cells), EXPECTED_CELLS),
            "total errors": (
                sum(old.payload_errors for old in records.values()),
                registered["total_errors"],
            ),
            "strict successes": (
                sum(old.strict_packet_success for old in records.values()),
                registered["strict_successes"],
            ),
            "zero-error cells": (
                sum(value == 0 for value in cells.values()),
                registered["zero_error_cells"],
            ),
        }
        for label, (actual, expected) in checks.items():
            if actual != expected:
                raise IntegrityError(
                    f"old DARIA {label} differs: {actual} != {expected}"
                )
    return records


def validate_atomic_case(
    campaign: Path,
    spec: CaseSpec,
    attempt_id: str,
    *,
    verify_hashes: bool = True,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Authenticate one terminal case directory and return input/result."""

    root = campaign / spec.relative_directory
    completion_path = root / "completion.toml"
    if not completion_path.is_file():
        raise FileNotFoundError(completion_path)
    try:
        completion = load_toml(completion_path)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise IntegrityError(f"invalid completion for {spec.case_id}: {error}") from error
    if completion.get("atomic_complete") is not True:
        raise IntegrityError(f"case is not atomic: {spec.case_id}")
    if completion.get("case_id") != spec.case_id:
        raise IntegrityError(f"completion case ID differs: {spec.case_id}")
    if int(completion.get("ordinal", -1)) != spec.ordinal:
        raise IntegrityError(f"completion ordinal differs: {spec.case_id}")
    hashes = completion.get("artifact_sha256", {})
    if set(hashes) != CASE_ARTIFACTS:
        raise IntegrityError(f"completion artifact set differs: {spec.case_id}")
    if verify_hashes:
        for relative, expected in hashes.items():
            path = root / relative
            if not path.is_file() or sha256_file(path) != expected:
                raise IntegrityError(
                    f"case artifact verification failed: {spec.case_id}/{relative}"
                )
    try:
        input_record = load_toml(root / "input.toml")
        result = load_toml(root / "result.toml")
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise IntegrityError(f"invalid case TOML for {spec.case_id}: {error}") from error
    for record, label in ((input_record, "input"), (result, "result")):
        if record.get("case_id") != spec.case_id:
            raise IntegrityError(f"{label} case ID differs: {spec.case_id}")
    if input_record.get("reference_match") is not True:
        raise IntegrityError(f"physical reference mismatch: {spec.case_id}")
    if result.get("campaign_attempt_id") != attempt_id:
        raise IntegrityError(f"result attempt ID differs: {spec.case_id}")
    if int(result.get("ordinal", -1)) != spec.ordinal:
        raise IntegrityError(f"result ordinal differs: {spec.case_id}")
    if result.get("raw_output_durable_before_truth_scoring") is not True:
        raise IntegrityError(f"truth-scoring order differs: {spec.case_id}")
    if result.get("crc_not_used_as_ber_filter") is not True:
        raise IntegrityError(f"CRC filtering contract differs: {spec.case_id}")
    completion_eligible = completion.get("ber_eligible")
    result_eligible = result.get("ber_eligible")
    if not isinstance(completion_eligible, bool) or not isinstance(
        result_eligible, bool
    ):
        raise IntegrityError(f"case eligibility is not Boolean: {spec.case_id}")
    if completion_eligible != result_eligible:
        raise IntegrityError(f"completion eligibility differs: {spec.case_id}")
    eligibility_inputs = (
        "execution_succeeded",
        "audit_passed",
        "numerical_valid",
        "usable_output",
        "payload_returned",
        "known_bits_valid",
    )
    for name in eligibility_inputs:
        if not isinstance(result.get(name), bool):
            raise IntegrityError(
                f"eligibility input {name} is not Boolean: {spec.case_id}"
            )
    expected_eligible = all(result[name] for name in eligibility_inputs)
    if result_eligible is not expected_eligible:
        raise IntegrityError(
            f"case eligibility does not match its inputs: {spec.case_id}"
        )
    return input_record, result


def compare_identity(
    spec: CaseSpec, input_record: Mapping[str, Any], old: OldCase
) -> list[str]:
    failures: list[str] = []
    scalar_checks = {
        "pilot_id": (input_record.get("pilot_id"), spec.pilot),
        "capture": (input_record.get("capture"), spec.capture),
        "hydrophone": (input_record.get("hydrophone"), spec.hydrophone),
        "frame": (input_record.get("frame"), spec.frame),
        "snr_db": (float(input_record.get("snr_db", -1)), float(spec.snr_db)),
        "snapshot": (input_record.get("snapshot"), old.snapshot),
        "payload_seed": (input_record.get("payload_seed"), old.payload_seed),
        "noise_seed": (input_record.get("noise_seed"), old.noise_seed),
        "payload_bits": (input_record.get("payload_bits"), old.payload_bits),
    }
    for label, (actual, expected) in scalar_checks.items():
        if actual != expected:
            failures.append(f"{label}:{actual!r}!={expected!r}")
    for field in PHYSICAL_HASH_FIELDS:
        if input_record.get(field) != old.physical_hashes[field]:
            failures.append(field)
    return failures


def _new_cell(spec: CaseSpec) -> dict[str, Any]:
    return {
        "pilot": spec.pilot,
        "capture": spec.capture,
        "snr_db": spec.snr_db,
        "expected_frames": len(FRAMES),
        "candidate_frames_scored": 0,
        "candidate_errors": 0,
        "candidate_strict_successes": 0,
        "candidate_ineligible": 0,
        "old_errors": 0,
        "old_strict_successes": 0,
    }


def aggregate_campaign(
    campaign: Path,
    old_cases: Mapping[str, OldCase],
    *,
    specs: Sequence[CaseSpec] | None = None,
    verify_hashes: bool = True,
) -> dict[str, Any]:
    """Return a complete or partial authenticated aggregate report."""

    campaign = campaign.resolve(strict=True)
    manifest_path = campaign / "campaign.toml"
    manifest = load_toml(manifest_path)
    attempt_id = str(manifest.get("attempt_id", ""))
    if manifest.get("schema_version") != 1 or not attempt_id:
        raise IntegrityError("campaign manifest identity is invalid")
    verified_provenance = verify_campaign_provenance(campaign, manifest)
    hydrophone = int(manifest.get("population", {}).get("hydrophone", 0))
    if hydrophone not in (1, 2, 3):
        raise IntegrityError("campaign hydrophone is invalid")
    selected_specs = expected_specs(hydrophone) if specs is None else tuple(specs)
    if any(spec.hydrophone != hydrophone for spec in selected_specs):
        raise IntegrityError("selected specification hydrophone differs")
    expected_ids = {spec.case_id for spec in selected_specs}
    if set(old_cases) != expected_ids:
        raise IntegrityError("old-case keys differ from the selected population")

    frames: list[dict[str, Any]] = []
    cells: dict[tuple[str, int, int], dict[str, Any]] = {}
    missing: list[str] = []
    invalid: list[dict[str, str]] = []
    identity_failures: list[dict[str, Any]] = []
    unscored: list[str] = []
    ineligible: list[str] = []
    status_counts: dict[str, int] = {}

    for spec in selected_specs:
        old = old_cases[spec.case_id]
        cell = cells.setdefault(spec.cell, _new_cell(spec))
        cell["old_errors"] += old.payload_errors
        cell["old_strict_successes"] += int(old.strict_packet_success)
        try:
            input_record, result = validate_atomic_case(
                campaign, spec, attempt_id, verify_hashes=verify_hashes
            )
        except FileNotFoundError:
            missing.append(spec.case_id)
            continue
        except IntegrityError as error:
            invalid.append({"case_id": spec.case_id, "error": str(error)})
            continue

        differences = compare_identity(spec, input_record, old)
        if differences:
            identity_failures.append(
                {"case_id": spec.case_id, "differences": differences}
            )
        payload_returned = result.get("payload_returned") is True
        payload_errors = result.get("payload_errors")
        decoded_bits = result.get("decoded_bits")
        scored = (
            payload_returned
            and isinstance(payload_errors, int)
            and 0 <= payload_errors <= old.payload_bits
            and decoded_bits == old.payload_bits
        )
        if scored:
            cell["candidate_frames_scored"] += 1
            cell["candidate_errors"] += payload_errors
        else:
            unscored.append(spec.case_id)
        eligible = result.get("ber_eligible") is True
        if not eligible:
            ineligible.append(spec.case_id)
            cell["candidate_ineligible"] += 1
        strict = result.get("strict_packet_success") is True
        cell["candidate_strict_successes"] += int(strict)
        status = str(result.get("status", "missing"))
        status_counts[status] = status_counts.get(status, 0) + 1
        frames.append(
            {
                "ordinal": spec.ordinal,
                "case_id": spec.case_id,
                "pilot": spec.pilot,
                "capture": spec.capture,
                "snr_db": spec.snr_db,
                "frame": spec.frame,
                "identity_match": not differences,
                "payload_scored": scored,
                "ber_eligible": eligible,
                "status": status,
                "endpoint_kind": result.get("endpoint_kind", ""),
                "payload_errors": payload_errors if scored else "",
                "old_payload_errors": old.payload_errors,
                "strict_packet_success": strict,
                "old_strict_packet_success": old.strict_packet_success,
                "syndrome": result.get("syndrome", ""),
                "crc_valid": result.get("crc_valid", False),
                "numerical_status": result.get("numerical_status", ""),
                "iterations_run": result.get("iterations_run", ""),
                "update_attempts": result.get("update_attempts", ""),
            }
        )

    cell_rows: list[dict[str, Any]] = []
    for key in sorted(cells):
        cell = cells[key]
        complete = cell["candidate_frames_scored"] == cell["expected_frames"]
        old_errors = cell["old_errors"]
        candidate_errors = cell["candidate_errors"]
        zero_gate = old_errors != 0 or candidate_errors == 0
        ratio_gate = 100 * candidate_errors <= 105 * old_errors
        eligible_gate = cell["candidate_ineligible"] == 0
        cell["zero_error_gate_passed"] = zero_gate
        cell["five_percent_gate_passed"] = complete and zero_gate and ratio_gate
        cell["all_outputs_eligible"] = eligible_gate
        cell["cell_gate_passed"] = (
            cell["five_percent_gate_passed"] and eligible_gate
        )
        cell_rows.append(cell)

    atomic_rows = len(frames)
    candidate_total_errors = sum(
        int(row["payload_errors"])
        for row in frames
        if row["payload_scored"]
    )
    candidate_strict = sum(bool(row["strict_packet_success"]) for row in frames)
    old_total_errors = sum(old.payload_errors for old in old_cases.values())
    old_strict = sum(old.strict_packet_success for old in old_cases.values())
    old_reference_sources = sorted(
        {
            (old.capture, old.source_path, old.source_sha256)
            for old in old_cases.values()
        }
    )
    population_complete = (
        atomic_rows == len(selected_specs)
        and not missing
        and not invalid
        and not unscored
    )
    identity_gate = not identity_failures
    eligibility_gate = not ineligible
    no_worse_error_diagnostic = population_complete and (
        candidate_total_errors <= old_total_errors
    )
    provisional_error_gate = population_complete and (
        100 * candidate_total_errors <= 105 * old_total_errors
    )
    strict_diagnostic = population_complete and candidate_strict >= old_strict
    cells_gate = (
        len(cell_rows) == len({spec.cell for spec in selected_specs})
        and all(row["cell_gate_passed"] for row in cell_rows)
    )
    integrity_complete = (
        population_complete
        and identity_gate
        and eligibility_gate
    )
    provisional_old_daria_gate = (
        integrity_complete
        and provisional_error_gate
    )
    full_gate = provisional_old_daria_gate
    summary = {
        "schema_version": 1,
        "generated_utc": utc_now(),
        "campaign": str(campaign),
        "campaign_manifest_sha256": sha256_file(manifest_path),
        "case_completion_digest_sha256": case_completion_digest(
            campaign, selected_specs
        ),
        "verified_provenance": verified_provenance,
        "attempt_id": attempt_id,
        "hydrophone": hydrophone,
        "expected_cases": len(selected_specs),
        "atomic_cases": atomic_rows,
        "scored_payloads": sum(row["payload_scored"] for row in frames),
        "missing_cases": len(missing),
        "invalid_cases": len(invalid),
        "identity_failures": len(identity_failures),
        "ineligible_cases": len(ineligible),
        "candidate_total_errors": candidate_total_errors,
        "old_total_errors": old_total_errors,
        "candidate_strict_successes": candidate_strict,
        "old_strict_successes": old_strict,
        "old_reference_sources": [
            {"capture": capture, "path": path, "sha256": source_sha256}
            for capture, path, source_sha256 in old_reference_sources
        ],
        "cells": len(cell_rows),
        "old_zero_error_cells": sum(row["old_errors"] == 0 for row in cell_rows),
        "status_counts": status_counts,
        "comparison_scope": "old_daria_only_no_h2_h3_full_objective_baseline",
        "matched_full_objective_baseline_available": False,
        "provisional_gate": (
            "aggregate candidate payload errors no greater than 1.05 times "
            "authenticated old-DARIA payload errors"
        ),
        "gates": {
            "population_complete": population_complete,
            "case_identity_match": identity_gate,
            "all_outputs_eligible": eligibility_gate,
            "integrity_complete": integrity_complete,
            "candidate_total_errors_not_above_old_diagnostic":
                no_worse_error_diagnostic,
            "candidate_total_errors_within_five_percent_of_old_daria":
                provisional_error_gate,
            "candidate_strict_successes_not_below_old_diagnostic":
                strict_diagnostic,
            "all_cells_within_five_percent_and_zero_cells_stay_zero_diagnostic": all(
                row["five_percent_gate_passed"] for row in cell_rows
            ),
            "all_cell_gates_passed_diagnostic": cells_gate,
            "provisional_old_daria_only_gate_passed":
                provisional_old_daria_gate,
            "full_performance_gate_passed": full_gate,
        },
        "claim_boundary": (
            "All returned payloads are counted. CRC, parity, and numerical "
            "status never filter errors; ineligible or missing rows prevent pass. "
            "No matched H2/H3 full-objective baseline is available, so the "
            "only performance gate is provisional and compares aggregate "
            "payload errors with old DARIA. Per-cell errors, strict successes, "
            "CRC, and syndrome remain diagnostics."
        ),
    }
    return {
        "summary": summary,
        "frames": sorted(frames, key=lambda row: int(row["ordinal"])),
        "cells": cell_rows,
        "missing": missing,
        "invalid": invalid,
        "identity_failures": identity_failures,
        "unscored": unscored,
        "ineligible": ineligible,
    }


def _fsync_directory(path: Path) -> None:
    if os.name == "nt":
        return
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def _write_json(path: Path, value: Any) -> None:
    with path.open("x", encoding="utf-8") as handle:
        json.dump(value, handle, sort_keys=True, indent=2)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())


def _write_csv(path: Path, rows: Sequence[Mapping[str, Any]]) -> None:
    if not rows:
        fieldnames = ["empty"]
    else:
        fieldnames = list(rows[0])
    with path.open("x", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)
        handle.flush()
        os.fsync(handle.fileno())


def write_report_atomic(report: Mapping[str, Any], destination: Path) -> Path:
    """Write a self-hashed report directory without replacing prior evidence."""

    destination = destination.absolute()
    if destination.exists():
        raise FileExistsError(f"refusing to replace aggregate: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(
        tempfile.mkdtemp(
            prefix=destination.name + ".staging-", dir=destination.parent
        )
    )
    try:
        _write_json(staging / "summary.json", report["summary"])
        _write_csv(staging / "frames.csv", report["frames"])
        _write_csv(staging / "cells.csv", report["cells"])
        _write_json(
            staging / "diagnostics.json",
            {
                name: report[name]
                for name in (
                    "missing",
                    "invalid",
                    "identity_failures",
                    "unscored",
                    "ineligible",
                )
            },
        )
        artifacts = {
            name: sha256_file(staging / name)
            for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json")
        }
        _write_json(
            staging / "completion.json",
            {
                "schema_version": 1,
                "status": (
                    "complete_passed"
                    if report["summary"]["gates"]["full_performance_gate_passed"]
                    else "complete_failed"
                    if report["summary"]["gates"]["integrity_complete"]
                    else "integrity_failed"
                    if report["summary"]["gates"]["population_complete"]
                    else "incomplete"
                ),
                "artifact_sha256": artifacts,
                "finished_utc": utc_now(),
            },
        )
        _fsync_directory(staging)
        os.replace(staging, destination)
        _fsync_directory(destination.parent)
        return destination
    except BaseException:
        # Preserve the staging directory for diagnosis; the controller moves
        # stale staging evidence into quarantine on resume.
        raise


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--campaign", required=True, type=Path)
    parser.add_argument("--github-root", type=Path, default=DEFAULT_GITHUB_ROOT)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--skip-artifact-hashes", action="store_true")
    args = parser.parse_args(argv)

    campaign = args.campaign.resolve(strict=True)
    manifest = load_toml(campaign / "campaign.toml")
    hydrophone = int(manifest.get("population", {}).get("hydrophone", 0))
    sources = old_sources_from_manifest(manifest, hydrophone)
    old = load_old_reference(
        args.github_root.resolve(),
        sources=sources,
        specs=expected_specs(hydrophone),
    )
    report = aggregate_campaign(
        campaign, old, verify_hashes=not args.skip_artifact_hashes
    )
    destination = args.out or campaign / "aggregation" / "final"
    write_report_atomic(report, destination)
    print(json.dumps(report["summary"], sort_keys=True), flush=True)
    if report["summary"]["gates"]["full_performance_gate_passed"]:
        return 0
    return 2 if report["summary"]["gates"]["integrity_complete"] else 3


if __name__ == "__main__":
    raise SystemExit(main())
