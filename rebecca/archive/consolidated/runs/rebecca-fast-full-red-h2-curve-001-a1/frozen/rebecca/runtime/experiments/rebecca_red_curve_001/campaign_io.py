#!/usr/bin/env python3
"""Shared integrity and atomic-I/O helpers for the Red campaign."""

from __future__ import annotations

import csv
import hashlib
import os
from pathlib import Path
import tempfile
try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 on the ThinkPad
    import tomli as tomllib
from typing import Iterator


PILOTS = ("p025", "p05", "p15")
CAPTURES = (1, 2, 3, 4)
SNRS = tuple(float(value) for value in range(0, 31, 2))
FRAMES = tuple(range(1, 48))
EXPECTED_CASES = len(PILOTS) * len(CAPTURES) * len(SNRS) * len(FRAMES)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_toml(path: Path) -> dict:
    with path.open("rb") as stream:
        return tomllib.load(stream)


def atomic_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise


def campaign_hydrophone(campaign: dict) -> int:
    hydrophone = campaign.get("population", {}).get("hydrophone", 1)
    if isinstance(hydrophone, bool) or not isinstance(hydrophone, int):
        raise RuntimeError("campaign hydrophone must be an integer")
    if hydrophone not in (1, 2, 3):
        raise RuntimeError("campaign hydrophone must be 1, 2, or 3")
    return hydrophone


def case_id(
    pilot: str, capture: int, snr: float, frame: int, hydrophone: int = 1
) -> str:
    return (
        f"{pilot}-snr{int(round(snr)):02d}-red{capture}-"
        f"h{hydrophone}-f{frame:02d}"
    )


def case_path(
    root: Path, pilot: str, capture: int, snr: float, frame: int,
    hydrophone: int = 1,
) -> Path:
    return (
        root
        / "cases"
        / pilot
        / f"red{capture}"
        / f"h{hydrophone}"
        / f"s{int(round(snr)):02d}"
        / f"f{frame:02d}"
    )


def expected_cases(
    root: Path, hydrophone: int = 1
) -> Iterator[tuple[str, str, int, float, int, Path]]:
    for pilot in PILOTS:
        for capture in CAPTURES:
            for snr in SNRS:
                for frame in FRAMES:
                    identifier = case_id(pilot, capture, snr, frame, hydrophone)
                    yield identifier, pilot, capture, snr, frame, case_path(
                        root, pilot, capture, snr, frame, hydrophone
                    )


def read_source_lock(root: Path, campaign: dict) -> list[dict[str, str]]:
    lock = root / campaign["paths"]["source_lock"]
    if sha256(lock) != campaign["provenance"]["frozen_lock_sha256"]:
        raise RuntimeError("frozen source-lock file changed")
    with lock.open(newline="", encoding="utf-8") as stream:
        rows = list(csv.DictReader(stream))
    if not rows:
        raise RuntimeError("empty frozen source lock")
    return rows


def validate_frozen(root: Path, campaign: dict) -> list[str]:
    errors: list[str] = []
    for row in read_source_lock(root, campaign):
        path = root / "frozen" / row["relative_path"]
        if not path.is_file():
            errors.append(f"missing frozen file: {row['relative_path']}")
            continue
        if path.stat().st_size != int(row["bytes"]):
            errors.append(f"frozen size changed: {row['relative_path']}")
            continue
        if sha256(path) != row["sha256"]:
            errors.append(f"frozen hash changed: {row['relative_path']}")
    return errors


def reference_capture_hashes(path: Path) -> dict[str, str]:
    with path.open(newline="", encoding="utf-8") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames is None or not {"capture", "capture_sha256"} <= set(
            reader.fieldnames
        ):
            raise RuntimeError("reference index lacks capture hash columns")
        expected: dict[str, str] = {}
        for row in reader:
            name = f"red_{int(row['capture'])}.mat"
            digest = row["capture_sha256"]
            if name in expected and expected[name] != digest:
                raise RuntimeError(f"conflicting reference hashes for {name}")
            expected[name] = digest
    if set(expected) != {f"red_{capture}.mat" for capture in CAPTURES}:
        raise RuntimeError("reference index does not register Red 1 through Red 4")
    return expected


def validate_data_captures(root: Path, campaign: dict) -> list[str]:
    errors: list[str] = []
    reference_path = root / campaign["paths"]["reference_index"]
    try:
        expected = reference_capture_hashes(reference_path)
        with reference_path.open(newline="", encoding="utf-8") as stream:
            hydrophones = {
                int(row["hydrophone"]) for row in csv.DictReader(stream)
            }
        if hydrophones != {campaign_hydrophone(campaign)}:
            errors.append(
                "reference-index hydrophone differs from campaign population"
            )
    except Exception as exc:
        return [f"cannot establish registered capture hashes: {exc}"]
    recorded = campaign.get("provenance", {}).get("data_capture_sha256", {})
    if recorded != expected:
        errors.append("campaign data-capture hash contract differs from reference index")
    data_root = Path(campaign["paths"]["data_root"])
    for name, digest in expected.items():
        path = data_root / name
        if not path.is_file():
            errors.append(f"missing registered Red capture: {path}")
        elif sha256(path) != digest:
            errors.append(f"registered Red capture hash mismatch: {path}")
    return errors


def validate_case(
    path: Path, expected_id: str, expected_hydrophone: int = 1
) -> tuple[dict | None, list[str]]:
    errors: list[str] = []
    completion_path = path / "completion.toml"
    if not completion_path.is_file():
        return None, [f"missing completion: {path}"]
    try:
        completion = load_toml(completion_path)
    except Exception as exc:  # retained as integrity evidence
        return None, [f"invalid completion {completion_path}: {exc}"]
    if completion.get("case_id") != expected_id:
        errors.append(f"case ID mismatch at {path}")
    if completion.get("atomic_complete") is not True:
        errors.append(f"case is not atomically complete: {path}")
    artifacts = completion.get("artifact_sha256", {})
    expected_artifacts = {
        "input.toml",
        "lfm_trace.bin",
        "trace.bin",
        "payload.bin",
        "result.toml",
    }
    if set(artifacts) != expected_artifacts:
        errors.append(f"artifact set mismatch at {path}")
    for relative, expected_hash in artifacts.items():
        artifact = path / relative
        if not artifact.is_file():
            errors.append(f"missing artifact: {artifact}")
        elif sha256(artifact) != expected_hash:
            errors.append(f"artifact hash mismatch: {artifact}")
    if errors:
        return completion, errors
    result = load_toml(path / "result.toml")
    input_record = load_toml(path / "input.toml")
    if result.get("case_id") != expected_id or input_record.get("case_id") != expected_id:
        errors.append(f"case artifact identity mismatch: {path}")
    if input_record.get("hydrophone") != expected_hydrophone:
        errors.append(f"case hydrophone mismatch: {path}")
    if input_record.get("reference_match") is not True:
        errors.append(f"reference identity not passed: {path}")
    certificate_expected = (
        result.get("syndrome") == 0
        and result.get("known_bits_valid") is True
        and result.get("crc_valid") is True
    )
    if result.get("certificate_valid") is not certificate_expected:
        errors.append(f"certificate metric is inconsistent: {path}")
    ber_expected = all(
        result.get(field) is True
        for field in (
            "execution_succeeded",
            "audit_passed",
            "numerical_valid",
            "usable_output",
            "payload_returned",
        )
    )
    if result.get("ber_eligible") is not ber_expected:
        errors.append(f"BER eligibility is inconsistent: {path}")
    strict_expected = (
        ber_expected
        and certificate_expected
        and result.get("payload_errors") == 0
    )
    if result.get("strict_accepted") is not strict_expected:
        errors.append(f"strict-acceptance metric is inconsistent: {path}")
    if ber_expected and (
        result.get("decoded_bits") != input_record.get("payload_bits")
        or not isinstance(result.get("payload_errors"), int)
        or result.get("payload_errors") < 0
    ):
        errors.append(f"BER numerator or denominator is invalid: {path}")
    return completion, errors


def audit_campaign(root: Path) -> dict:
    root = root.resolve()
    campaign_path = root / "campaign.toml"
    if not campaign_path.is_file():
        raise FileNotFoundError(campaign_path)
    campaign = load_toml(campaign_path)
    if campaign.get("status") != "prepared":
        raise RuntimeError("campaign is not in prepared state")
    if campaign["population"]["expected_cases"] != EXPECTED_CASES:
        raise RuntimeError("campaign population is not 9,024 cases")
    hydrophone = campaign_hydrophone(campaign)
    expected_thread_environment = {
        "JULIA_NUM_THREADS": "1",
        "OPENBLAS_NUM_THREADS": "1",
        "OMP_NUM_THREADS": "1",
        "MKL_NUM_THREADS": "1",
        "BLIS_NUM_THREADS": "1",
        "GOTO_NUM_THREADS": "1",
        "VECLIB_MAXIMUM_THREADS": "1",
        "NUMEXPR_NUM_THREADS": "1",
        "FFTW_NUM_THREADS": "1",
        "OMP_DYNAMIC": "FALSE",
        "MKL_DYNAMIC": "FALSE",
    }
    if campaign["execution"].get("thread_environment") != expected_thread_environment:
        raise RuntimeError("campaign one-thread environment contract changed")
    frozen_errors = validate_frozen(root, campaign)
    data_errors = validate_data_captures(root, campaign)
    complete: list[tuple] = []
    missing: list[str] = []
    corrupt: list[str] = []
    for identifier, pilot, capture, snr, frame, path in expected_cases(
        root, hydrophone
    ):
        if not path.exists():
            missing.append(identifier)
            continue
        completion, errors = validate_case(path, identifier, hydrophone)
        if errors:
            corrupt.extend(errors)
        else:
            complete.append((identifier, pilot, capture, snr, frame, path, completion))
    staging = sorted(
        str(path.relative_to(root))
        for path in (root / "cases").rglob(".staging-*")
        if path.is_dir()
    )
    return {
        "root": root,
        "campaign": campaign,
        "frozen_errors": frozen_errors,
        "data_errors": data_errors,
        "complete": complete,
        "missing": missing,
        "corrupt": corrupt,
        "staging": staging,
    }


def csv_text(fieldnames: list[str], rows: list[dict]) -> str:
    from io import StringIO

    buffer = StringIO(newline="")
    writer = csv.DictWriter(buffer, fieldnames=fieldnames, lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return buffer.getvalue()


def toml_scalar(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        if value != value or value in (float("inf"), float("-inf")):
            raise ValueError("nonfinite TOML value")
        return repr(value)
    escaped = str(value).replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def flat_toml(record: dict) -> str:
    return "".join(f"{key} = {toml_scalar(value)}\n" for key, value in record.items())

