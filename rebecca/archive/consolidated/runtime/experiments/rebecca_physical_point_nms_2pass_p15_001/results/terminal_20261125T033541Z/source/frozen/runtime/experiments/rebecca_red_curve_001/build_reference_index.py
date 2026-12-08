#!/usr/bin/env python3
"""Build the immutable 9,024-case CORAL/DARIA physical-identity index."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import tempfile
from typing import Iterable


PILOTS = ("p025", "p05", "p15")
CAPTURES = (1, 2, 3, 4)
SNRS = tuple(float(value) for value in range(0, 31, 2))
FRAMES = tuple(range(1, 48))
EXPECTED_CASES = len(PILOTS) * len(CAPTURES) * len(SNRS) * len(FRAMES)
IDENTITY_FIELDS = (
    "snapshot",
    "payload_seed",
    "noise_seed",
    "payload_bits",
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
DARIA_DEFAULTS = {
    1: Path("/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/"
            "r3-cajode-p0-slide-009-003-20261018/results/"
            "cajode-slide09-003/frames.csv"),
    2: Path("/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/"
            "r3-cajode-red2h1-ber-001-20261019/results/"
            "cajode-red2-h1-ber-001/frames.csv"),
    3: Path("/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/"
            "r3-cajode-red3h1-ber-001-20261022/results/"
            "cajode-red3-h1-ber-001/frames.csv"),
    4: Path("/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/"
            "r3-cajode-red4h1-ber-002-20261024/results/"
            "cajode-red4-h1-ber-002/frames.csv"),
}
DARIA_SHA256 = {
    1: "6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850",
    2: "257cdede8b78235f60b81b24b7eb953326d5d262c57e17af28a80a6fb4c70c4a",
    3: "75da3b4ba4a1246e500a29a29bddc227a235a076a99e673bd5716ac61a912500",
    4: "03da6aae54b43dd4ae3ea47996215f1681c11ec395dc6f9a0682727f7d737eaf",
}
DEFAULT_CORAL_ROOT = Path("/home/gabiel/Documents/GitHub/JadeJcade-runs")


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def atomic_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as stream:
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


def case_key(row: dict[str, str]) -> tuple[str, int, int, float, int]:
    pilot = row.get("pilot_id", "")
    if not pilot:
        configuration = row.get("configuration", "")
        pilot = configuration.removeprefix("n1024-")
    return (
        pilot,
        int(row["capture"]),
        int(row["hydrophone"]),
        float(row["snr_db"]),
        int(row["frame"]),
    )


def case_id(key: tuple[str, int, int, float, int]) -> str:
    pilot, capture, hydrophone, snr, frame = key
    return f"{pilot}-snr{int(snr):02d}-red{capture}-h{hydrophone}-f{frame:02d}"


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def expected_keys() -> set[tuple[str, int, int, float, int]]:
    return {
        (pilot, capture, 1, snr, frame)
        for pilot in PILOTS
        for capture in CAPTURES
        for snr in SNRS
        for frame in FRAMES
    }


def load_daria(paths: dict[int, Path]) -> tuple[dict, list[dict]]:
    rows_by_key: dict[tuple[str, int, int, float, int], dict[str, str]] = {}
    sources: list[dict] = []
    for capture, path in paths.items():
        path = path.resolve()
        if not path.is_file():
            raise FileNotFoundError(path)
        actual_sha = sha256(path)
        expected_sha = DARIA_SHA256[capture]
        if actual_sha != expected_sha:
            raise RuntimeError(
                f"DARIA Red-{capture} table changed: {actual_sha} != {expected_sha}"
            )
        selected = 0
        for row in read_rows(path):
            key = case_key(row)
            if key[0] not in PILOTS:
                continue
            if key[1] != capture or key[2] != 1:
                raise RuntimeError(f"unexpected DARIA coordinate in {path}: {key}")
            if row.get("receiver") != "cajode":
                raise RuntimeError(f"unexpected DARIA receiver in {path}")
            if key in rows_by_key:
                raise RuntimeError(f"duplicate DARIA case: {case_id(key)}")
            rows_by_key[key] = row
            selected += 1
        if selected != 3 * 16 * 47:
            raise RuntimeError(f"DARIA Red-{capture} selected {selected}, expected 2256")
        sources.append({"capture": capture, "path": str(path), "sha256": actual_sha})
    return rows_by_key, sources


def coral_file(coral_root: Path, pilot: str, capture: int, band: str) -> Path:
    name = (
        f"jcade-paper-graph-n1024-{pilot}-red{capture}-h1-"
        f"{band}-linux-20261009"
    )
    exact = coral_root / name / "frames.csv"
    if exact.is_file():
        return exact
    matches = sorted(coral_root.glob(f"{name}*/frames.csv"))
    if len(matches) != 1:
        raise RuntimeError(f"expected one CORAL source for {name}, found {matches}")
    return matches[0]


def verify_coral_completion(frames: Path, frames_sha: str) -> Path:
    completion = frames.with_name("completion.json")
    if not completion.is_file():
        raise FileNotFoundError(f"missing CORAL completion: {completion}")
    record = json.loads(completion.read_text(encoding="utf-8"))
    if record.get("status") != "complete":
        raise RuntimeError(f"CORAL source is not complete: {completion}")
    if record.get("frames_sha256") != frames_sha:
        raise RuntimeError(f"CORAL completion does not authenticate {frames}")
    return completion


def load_coral(coral_root: Path) -> tuple[dict, list[dict]]:
    rows_by_key: dict[tuple[str, int, int, float, int], dict[str, str]] = {}
    sources: list[dict] = []
    for pilot in PILOTS:
        for capture in CAPTURES:
            for band in ("0-18", "20-30"):
                path = coral_file(coral_root, pilot, capture, band).resolve()
                frames_sha = sha256(path)
                completion = verify_coral_completion(path, frames_sha)
                selected = 0
                for row in read_rows(path):
                    if row.get("receiver") != "jcade_regularized_power":
                        continue
                    key = case_key(row)
                    if key[0] != pilot or key[1] != capture or key[2] != 1:
                        raise RuntimeError(f"unexpected CORAL coordinate in {path}: {key}")
                    if key in rows_by_key:
                        raise RuntimeError(f"duplicate CORAL case: {case_id(key)}")
                    rows_by_key[key] = row
                    selected += 1
                expected = 47 * (10 if band == "0-18" else 6)
                if selected != expected:
                    raise RuntimeError(
                        f"CORAL {pilot}/Red-{capture}/{band} selected {selected}, "
                        f"expected {expected}"
                    )
                sources.append(
                    {
                        "pilot_id": pilot,
                        "capture": capture,
                        "band": band,
                        "frames_path": str(path),
                        "frames_sha256": frames_sha,
                        "completion_path": str(completion.resolve()),
                        "completion_sha256": sha256(completion),
                    }
                )
    return rows_by_key, sources


def compare_rows(coral: dict, daria: dict) -> list[dict[str, str]]:
    wanted = expected_keys()
    if set(coral) != wanted:
        raise RuntimeError(
            f"CORAL population mismatch: missing={len(wanted - set(coral))}, "
            f"extra={len(set(coral) - wanted)}"
        )
    if set(daria) != wanted:
        raise RuntimeError(
            f"DARIA population mismatch: missing={len(wanted - set(daria))}, "
            f"extra={len(set(daria) - wanted)}"
        )
    result = []
    pilot_order = {pilot: index for index, pilot in enumerate(PILOTS)}
    for key in sorted(wanted, key=lambda value: (pilot_order[value[0]], *value[1:])):
        crow, drow = coral[key], daria[key]
        for field in IDENTITY_FIELDS:
            if crow[field] != drow[field]:
                raise RuntimeError(
                    f"CORAL/DARIA {field} mismatch at {case_id(key)}: "
                    f"{crow[field]} != {drow[field]}"
                )
        pilot, capture, hydrophone, snr, frame = key
        result.append(
            {
                "case_id": case_id(key),
                "configuration": f"n1024-{pilot}",
                "pilot_id": pilot,
                "capture": str(capture),
                "hydrophone": str(hydrophone),
                "snr_db": f"{snr:.1f}",
                "frame": str(frame),
                "snapshot": crow["snapshot"],
                "payload_seed": crow["payload_seed"],
                "noise_seed": crow["noise_seed"],
                "payload_bits": crow["payload_bits"],
                "capture_sha256": drow["capture_sha256"],
                "payload_sha256": crow["payload_sha256"],
                "transmitted_sha256": crow["transmitted_sha256"],
                "replayed_sha256": crow["replayed_sha256"],
                "noise_sha256": crow["noise_sha256"],
                "received_sha256": crow["received_sha256"],
                "corrected_sha256": crow["corrected_sha256"],
            }
        )
    return result


def csv_text(rows: Iterable[dict[str, str]]) -> str:
    rows = list(rows)
    if not rows:
        raise RuntimeError("cannot write an empty reference index")
    from io import StringIO

    buffer = StringIO(newline="")
    writer = csv.DictWriter(buffer, fieldnames=list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return buffer.getvalue()


def toml_quote(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)


def receipt_text(index_sha: str, coral_sources: list[dict], daria_sources: list[dict]) -> str:
    lines = [
        'schema_version = 1',
        'status = "passed"',
        f'expected_cases = {EXPECTED_CASES}',
        f'indexed_cases = {EXPECTED_CASES}',
        'coral_daria_identity_equal = true',
        f'reference_index_sha256 = "{index_sha}"',
        'identity_fields = [' + ", ".join(toml_quote(field) for field in IDENTITY_FIELDS) + ']',
    ]
    for source in daria_sources:
        lines.extend(
            [
                "",
                "[[daria_sources]]",
                f'capture = {source["capture"]}',
                f'path = {toml_quote(source["path"])}',
                f'sha256 = "{source["sha256"]}"',
            ]
        )
    for source in coral_sources:
        lines.extend(
            [
                "",
                "[[coral_sources]]",
                f'pilot_id = "{source["pilot_id"]}"',
                f'capture = {source["capture"]}',
                f'band = "{source["band"]}"',
                f'frames_path = {toml_quote(source["frames_path"])}',
                f'frames_sha256 = "{source["frames_sha256"]}"',
                f'completion_path = {toml_quote(source["completion_path"])}',
                f'completion_sha256 = "{source["completion_sha256"]}"',
            ]
        )
    return "\n".join(lines) + "\n"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--coral-root", type=Path, default=DEFAULT_CORAL_ROOT)
    for capture in CAPTURES:
        parser.add_argument(
            f"--daria-red{capture}",
            type=Path,
            default=DARIA_DEFAULTS[capture],
        )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    index_path = output / "reference_index.csv"
    receipt_path = output / "reference_receipt.toml"
    if index_path.exists() or receipt_path.exists():
        raise RuntimeError(f"refusing to replace reference artifacts in {output}")
    daria_paths = {
        capture: getattr(args, f"daria_red{capture}") for capture in CAPTURES
    }
    daria, daria_sources = load_daria(daria_paths)
    coral, coral_sources = load_coral(args.coral_root.resolve())
    rows = compare_rows(coral, daria)
    if len(rows) != EXPECTED_CASES:
        raise RuntimeError(f"indexed {len(rows)}, expected {EXPECTED_CASES}")
    atomic_text(index_path, csv_text(rows))
    index_sha = sha256(index_path)
    atomic_text(receipt_path, receipt_text(index_sha, coral_sources, daria_sources))
    print(f"reference identity passed: {len(rows)} cases")
    print(f"index: {index_path} sha256={index_sha}")
    print(f"receipt: {receipt_path} sha256={sha256(receipt_path)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

