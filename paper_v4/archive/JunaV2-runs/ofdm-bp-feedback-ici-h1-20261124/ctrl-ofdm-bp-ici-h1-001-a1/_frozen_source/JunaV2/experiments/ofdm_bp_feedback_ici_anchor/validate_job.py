#!/usr/bin/env python3
"""Validate one exposed CTRL-OFDM-BP-ICI-001-A1 measured-data job."""

from __future__ import annotations

import csv
import hashlib
import json
import sys
from collections import defaultdict
from pathlib import Path


ATTEMPT_ID = "CTRL-OFDM-BP-ICI-001-A1"
CONTINUATION_ID = "CTRL-OFDM-BP-ICI-001"
SOURCE_ATTEMPT_ID = "CTRL-OFDM-BP-CE-002-A1"
RECEIVERS = (
    "standard",
    "standard_bp32",
    "fixed_ici_bp32",
    "ofdm_bp_feedback_ici",
)
HASH_COLUMNS = (
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
REFERENCE_SHA256 = {
    "frames.csv": "cafb1647283e3d8546b07d9c42e9ff96ccb783e2b055334b7343d56c905464b8",
    "paired.csv": "97c4d7cc0e9c88f62c97e648b60338c03ba99db506f0b739113904799885ed87",
    "manifest.json": "5280f09acfaeed24f21e5a36999b68c6c40f2decd91d9cca62323da3376dad1d",
    "validation.json": "e8770a1a8e4a76bb7b94f92e1a4803a296f70ea2993d9940bc0972757a8e3799",
    "anchor_gate.json": "552495569fd6f32b2e12724bbc6b86a16db5a7d3f3e99cf6568317424acd02c7",
    "completion.json": "8c324ea319b5c945a2b67392a888a1bdb6ed0eac9516eea2fe9124fcb548ae91",
    "input_gate.json": "d953df632f820d5c082b7fd250c71784b7ef2fe537113bc346246f4f67bee99f",
    "round0_gate.json": "089f0164bc08d93bb2c405b4bf8f10d65e952749454c8d986e7217e6cded7b72",
    "aggregate.csv": "efb51737dbeb4d29dfe53da05eb4c212bd2bff61fe1f5f178b757329a84fe681",
}
CONFIGURATION_SHA256 = "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def as_bool(value: str) -> bool:
    text = value.strip().lower()
    if text not in ("true", "false"):
        raise ValueError(f"invalid Boolean {value!r}")
    return text == "true"


def add(errors: list[str], condition: bool, message: str) -> None:
    if not condition:
        errors.append(message)


def safe_artifact(root: Path, relative: str) -> Path | None:
    path = Path(relative)
    if path.is_absolute() or ".." in path.parts:
        return None
    return root / path


def reference_controls(reference_root: Path):
    controls: dict[tuple[int, float, str], dict[str, str]] = {}
    for row in read_csv(reference_root / "frames.csv"):
        receiver = row.get("receiver")
        if receiver not in ("standard", "standard_bp32"):
            continue
        if int(row["capture"]) != 2 or int(row["hydrophone"]) != 1:
            continue
        frame, snr = int(row["frame"]), float(row["snr_db"])
        if frame not in range(1, 48) or snr not in (16.0, 30.0):
            continue
        controls[(frame, snr, receiver)] = row
    pairs = {
        (int(row["frame"]), float(row["snr_db"])): row
        for row in read_csv(reference_root / "paired.csv")
        if int(row["capture"]) == 2
        and int(row["hydrophone"]) == 1
        and int(row["frame"]) in range(1, 48)
        and float(row["snr_db"]) in (16.0, 30.0)
    }
    return controls, pairs


def validate(root: Path, reference_root: Path):
    errors: list[str] = []
    required = (
        "manifest.json",
        "input_gate.json",
        "round0_gate.json",
        "frames.csv",
        "paired.csv",
        "aggregate.csv",
        "completion.json",
        "config.toml",
        "implementation/targeted_test.log",
    )
    for name in required:
        add(errors, (root / name).is_file(), f"missing {name}")
    for name, digest in REFERENCE_SHA256.items():
        source = reference_root / name
        archived = root / "reference" / "ce002" / name
        add(errors, source.is_file(), f"missing source reference {name}")
        add(errors, archived.is_file(), f"missing archived reference {name}")
        if source.is_file():
            add(errors, sha256(source) == digest, f"source reference {name} differs")
        if archived.is_file():
            add(errors, sha256(archived) == digest, f"archived reference {name} differs")
    if errors:
        return errors, {"frame_rows": 0, "paired_rows": 0, "source_files": 0}

    manifest = read_json(root / "manifest.json")
    input_gate = read_json(root / "input_gate.json")
    round0_gate = read_json(root / "round0_gate.json")
    completion = read_json(root / "completion.json")
    frames = read_csv(root / "frames.csv")
    pairs = read_csv(root / "paired.csv")
    aggregates = read_csv(root / "aggregate.csv")
    controls, reference_pairs = reference_controls(reference_root)

    add(errors, manifest.get("attempt_id") == ATTEMPT_ID, "manifest attempt ID differs")
    add(errors, manifest.get("continuation_id") == CONTINUATION_ID,
        "manifest continuation ID differs")
    add(errors, manifest.get("source_attempt_id") == SOURCE_ATTEMPT_ID,
        "manifest source attempt differs")
    add(errors, manifest.get("study") == "ofdm_bp_feedback_ici_anchor",
        "manifest study differs")
    add(errors, manifest.get("evidence_class") == "exposed_anchor_development_evidence",
        "evidence class differs")
    add(errors, manifest.get("parameter_tuning") is False, "parameter tuning is enabled")
    add(errors, manifest.get("residual_carrier_offset_search") is False,
        "residual carrier-offset search is enabled")
    add(errors, manifest.get("payload_error_selection") is False,
        "payload-error selection is enabled")
    implementation_gate = manifest.get("implementation_gate", {})
    add(errors, implementation_gate.get("status") == "pass",
        "targeted implementation gate did not pass")
    add(errors, implementation_gate.get("suite") == "ofdm-bp-feedback-ici",
        "targeted implementation suite differs")
    test_evidence = implementation_gate.get("evidence", {})
    add(errors, test_evidence.get("sha256") == sha256(root / "implementation/targeted_test.log"),
        "targeted implementation-test log hash differs")

    matrix = manifest.get("matrix", {})
    add(errors, matrix.get("capture") == 2 and matrix.get("hydrophone") == 1,
        "capture or hydrophone differs")
    add(errors, matrix.get("pilot_id") == "p05", "pilot ID differs")
    add(errors, matrix.get("frame_indices") == list(range(1, 48)), "frame selector differs")
    add(errors, matrix.get("snr_db") == [16.0, 30.0], "SNR selector differs")
    add(errors, tuple(matrix.get("receivers", ())) == RECEIVERS, "receiver order differs")
    add(errors, matrix.get("contexts") == 94 and matrix.get("frame_rows") == 376,
        "matrix counts differ")
    add(errors, sha256(root / "config.toml") == CONFIGURATION_SHA256,
        "archived configuration differs")

    arms = manifest.get("arms", {})
    add(errors, arms.get("standard", {}).get("source") == "authenticated CE-002 import",
        "Standard BP8 is not an authenticated import")
    add(errors, arms.get("standard_bp32", {}).get("source") == "authenticated CE-002 import",
        "Standard BP32 is not an authenticated import")
    add(errors, arms.get("fixed_ici_bp32", {}).get("bp_iterations_total_max") == 32,
        "fixed ICI budget differs")
    add(errors, arms.get("fixed_ici_bp32", {}).get("release_diagnostic_only") is True,
        "fixed ICI arm is not marked diagnostic")
    persistent = arms.get("ofdm_bp_feedback_ici", {})
    add(errors, persistent.get("bp_iterations_per_call") == 8,
        "persistent per-call budget differs")
    add(errors, persistent.get("bp_iterations_total_max") == 32,
        "persistent total budget differs")
    parameters = persistent.get("parameters", {})
    expected_parameter_values = {
        "ici_half_width": 1,
        "feedback_updates": 3,
        "bp_iterations": 8,
        "channel_anchor_weight": 4.0,
        "channel_smoothness_weight": 0.2,
        "channel_step_size": 0.2,
        "channel_steps": 8,
        "channel_backtracks": 16,
        "feedback_damping": 0.5,
        "posterior_clip": 20.0,
        "folds": 3,
    }
    aliases = {
        "ici_half_width": ("ici_half_width", "half_width"),
        "feedback_updates": ("feedback_updates",),
        "bp_iterations": ("bp_iterations",),
        "channel_anchor_weight": ("channel_anchor_weight", "anchor_weight"),
        "channel_smoothness_weight": ("channel_smoothness_weight", "smoothness_weight"),
        "channel_step_size": ("channel_step_size", "initial_step_size"),
        "channel_steps": ("channel_steps", "gradient_steps"),
        "channel_backtracks": ("channel_backtracks", "maximum_backtracks"),
        "feedback_damping": ("feedback_damping", "channel_damping"),
        "posterior_clip": ("posterior_clip", "llr_clip"),
        "folds": ("folds", "soft_information_folds"),
    }
    for logical, expected in expected_parameter_values.items():
        actual = next((parameters[key] for key in aliases[logical] if key in parameters), None)
        add(errors, actual == expected, f"{logical} differs from the card")
    caps = parameters.get("data_weight_caps")
    add(errors, caps in ([0.25, 0.5, 1.0], {"1": 0.25, "2": 0.5, "3": 1.0}),
        "data-information caps differ")

    archived_sources = 0
    for entry in manifest.get("experiment_source", []):
        relative = entry.get("archive", "")
        artifact = safe_artifact(root, relative)
        add(errors, artifact is not None, f"unsafe source archive {relative!r}")
        if artifact is not None:
            add(errors, artifact.is_file(), f"missing source archive {relative}")
            if artifact.is_file():
                archived_sources += 1
                add(errors, sha256(artifact) == entry.get("sha256"),
                    f"source archive hash differs for {relative}")
    add(errors, archived_sources >= 11, "experiment-source archive is incomplete")

    package_sources = 0
    package_archives: set[str] = set()
    for entry in manifest.get("source", {}).get("files", []):
        relative = entry.get("archive", "")
        artifact = safe_artifact(root, relative)
        add(errors, artifact is not None, f"unsafe package-source archive {relative!r}")
        if artifact is not None:
            add(errors, artifact.is_file(), f"missing package-source archive {relative}")
            if artifact.is_file():
                package_sources += 1
                package_archives.add(relative)
                add(errors, sha256(artifact) == entry.get("sha256"),
                    f"package-source archive hash differs for {relative}")
    add(errors, package_sources >= 15, "package-source archive is incomplete")
    add(errors, "source/JunaCore/src/Juna.jl" in package_archives,
        "Juna include source is not archived")
    add(errors, "source/JunaCore/src/juna/ofdm_bp_feedback_ici.jl" in package_archives,
        "ICI implementation source is not archived")

    add(errors, len(frames) == 376, "frames.csv row count differs")
    add(errors, len(pairs) == 94, "paired.csv row count differs")
    add(errors, len(aggregates) == 8, "aggregate.csv row count differs")
    expected_keys = {(frame, snr) for frame in range(1, 48) for snr in (16.0, 30.0)}
    groups: dict[tuple[int, float], list[dict[str, str]]] = defaultdict(list)
    totals: dict[str, tuple[int, int]] = {}
    for row in frames:
        try:
            key = (int(row["frame"]), float(row["snr_db"]))
            groups[key].append(row)
            receiver = row["receiver"]
            add(errors, receiver in RECEIVERS, f"unknown receiver at {key}")
            add(errors, row["status"] == "decoded", f"undecoded row at {key}, {receiver}")
            add(errors, int(row["payload_bits"]) == 2024, f"payload length differs at {key}")
            add(errors, int(row["decoded_bits"]) == 2024, f"decoded length differs at {key}")
            bit_errors = int(row["bit_errors"])
            add(errors, 0 <= bit_errors <= 2024, f"invalid bit errors at {key}, {receiver}")
            add(errors, as_bool(row["frame_success"]) == (bit_errors == 0),
                f"exact flag differs at {key}, {receiver}")
            add(errors, as_bool(row["raw_exact"]) == (int(row["raw_bit_errors"]) == 0),
                f"raw exact flag differs at {key}, {receiver}")
            add(errors, int(row["guarded_bit_errors"]) == bit_errors and
                as_bool(row["guarded_exact"]) == as_bool(row["frame_success"]),
                f"guarded and reported outputs differ at {key}, {receiver}")
            for column in HASH_COLUMNS:
                add(errors, len(row[column]) == 64, f"invalid {column} at {key}, {receiver}")
            trace = safe_artifact(root, row["receiver_trace"])
            add(errors, trace is not None and trace.is_file(),
                f"missing receiver trace at {key}, {receiver}")
            if trace is not None and trace.is_file():
                add(errors, sha256(trace) == row["receiver_trace_sha256"],
                    f"receiver trace hash differs at {key}, {receiver}")
            acquisition = safe_artifact(root, row["acquisition_trace"])
            add(errors, acquisition is not None and acquisition.is_file(),
                f"missing acquisition trace at {key}")
            if acquisition is not None and acquisition.is_file():
                add(errors, sha256(acquisition) == row["acquisition_trace_sha256"],
                    f"acquisition trace hash differs at {key}")
            iterations = int(row["decoder_iterations"])
            calls = int(row["decoder_calls"])
            if receiver == "standard":
                add(errors, row["evidence_source"] == "authenticated_ce002_import",
                    f"Standard BP8 provenance differs at {key}")
                add(errors, 1 <= iterations <= 8 and calls == 1,
                    f"Standard BP8 budget differs at {key}")
            elif receiver == "standard_bp32":
                add(errors, row["evidence_source"] == "authenticated_ce002_import",
                    f"Standard BP32 provenance differs at {key}")
                add(errors, 1 <= iterations <= 32 and calls == 1,
                    f"Standard BP32 budget differs at {key}")
            elif receiver == "fixed_ici_bp32":
                add(errors, row["evidence_source"] == "new_anchor_execution",
                    f"fixed ICI provenance differs at {key}")
                add(errors, iterations <= 32 and calls == 1,
                    f"fixed ICI budget differs at {key}")
                add(errors, int(row["feedback_updates"]) == 0 and
                    int(row["fit_updates"]) == 1,
                    f"fixed ICI update accounting differs at {key}")
            else:
                add(errors, row["evidence_source"] == "new_anchor_execution",
                    f"persistent ICI provenance differs at {key}")
                add(errors, iterations <= 32 and calls <= 4,
                    f"persistent ICI budget differs at {key}")
                updates, fits = int(row["feedback_updates"]), int(row["fit_updates"])
                add(errors, 0 <= updates <= 3 and fits == updates,
                    f"persistent ICI update accounting differs at {key}")
                reason = row["selected_reason"].lower()
                add(errors, "payload" not in reason and "bit_error" not in reason,
                    f"payload-dependent selection label at {key}")
        except (KeyError, TypeError, ValueError) as exception:
            errors.append(f"invalid frame row: {exception}")
    add(errors, set(groups) == expected_keys, "frame context keys differ")
    for key, rows in groups.items():
        add(errors, tuple(row["receiver"] for row in rows) == RECEIVERS,
            f"receiver order differs at {key}")
        for column in HASH_COLUMNS:
            add(errors, len({row[column] for row in rows}) == 1,
                f"{column} differs between arms at {key}")
        reference_pair = reference_pairs.get(key)
        add(errors, reference_pair is not None, f"missing CE-002 pair at {key}")
        if reference_pair is not None:
            for column in HASH_COLUMNS:
                add(errors, rows[0][column] == reference_pair[column],
                    f"{column} differs from CE-002 at {key}")
        for receiver in ("standard", "standard_bp32"):
            actual = next(row for row in rows if row["receiver"] == receiver)
            expected = controls.get((key[0], key[1], receiver))
            add(errors, expected is not None, f"missing CE-002 {receiver} at {key}")
            if expected is not None:
                add(errors, actual["bit_errors"] == expected["bit_errors"],
                    f"imported {receiver} errors differ at {key}")
                add(errors, actual["frame_success"] == expected["frame_success"],
                    f"imported {receiver} exact flag differs at {key}")
                if reference_pair is not None:
                    prefix = "standard" if receiver == "standard" else "standard_bp32"
                    add(errors,
                        actual["decoder_calls"] == reference_pair[prefix + "_decoder_calls"],
                        f"imported {receiver} decoder calls differ at {key}")
                    add(errors,
                        actual["decoder_iterations"] ==
                        reference_pair[prefix + "_decoder_iterations"],
                        f"imported {receiver} decoder iterations differ at {key}")

    pair_keys = set()
    for row in pairs:
        try:
            key = (int(row["frame"]), float(row["snr_db"]))
            pair_keys.add(key)
            add(errors, as_bool(row["all_sample_hashes_match"]),
                f"pairing gate failed at {key}")
            for column in HASH_COLUMNS:
                add(errors, len(row[column]) == 64, f"invalid paired {column} at {key}")
            add(errors, int(row["fixed_decoder_iterations"]) <= 32,
                f"fixed paired budget differs at {key}")
            add(errors, int(row["feedback_decoder_iterations"]) <= 32,
                f"feedback paired budget differs at {key}")
        except (KeyError, TypeError, ValueError) as exception:
            errors.append(f"invalid paired row: {exception}")
    add(errors, pair_keys == expected_keys, "paired context keys differ")

    for receiver in RECEIVERS:
        receiver_rows = [row for row in frames if row.get("receiver") == receiver]
        totals[receiver] = (
            sum(int(row["bit_errors"]) for row in receiver_rows),
            sum(as_bool(row["frame_success"]) for row in receiver_rows),
        )
    add(errors, totals.get("standard") == (16831, 22), "Standard BP8 totals differ")
    add(errors, totals.get("standard_bp32") == (14307, 27), "Standard BP32 totals differ")

    aggregate_map = {(float(row["snr_db"]), row["receiver"]): row for row in aggregates}
    add(errors, len(aggregate_map) == 8, "aggregate keys differ")
    for snr in (16.0, 30.0):
        for receiver in RECEIVERS:
            group = [row for row in frames
                     if float(row["snr_db"]) == snr and row["receiver"] == receiver]
            aggregate = aggregate_map.get((snr, receiver))
            add(errors, aggregate is not None, f"missing aggregate at {snr}, {receiver}")
            if aggregate is not None:
                add(errors, int(aggregate["frames"]) == 47,
                    f"aggregate frame count differs at {snr}, {receiver}")
                add(errors, int(aggregate["bit_errors"]) ==
                    sum(int(row["bit_errors"]) for row in group),
                    f"aggregate errors differ at {snr}, {receiver}")
                add(errors, int(aggregate["exact_frames"]) ==
                    sum(as_bool(row["frame_success"]) for row in group),
                    f"aggregate exact count differs at {snr}, {receiver}")

    add(errors, input_gate.get("status") == "pass", "input gate did not pass")
    add(errors, input_gate.get("contexts") == 94 and
        input_gate.get("hashes_compared") == 94 * len(HASH_COLUMNS) and
        input_gate.get("mismatch_count") == 0, "input gate accounting differs")
    add(errors, round0_gate.get("status") == "pass" and
        round0_gate.get("exact") is True and
        round0_gate.get("contexts_checked") == 94, "round-zero gate differs")
    add(errors, completion.get("status") == "complete", "completion status differs")
    add(errors, completion.get("contexts") == 94 and completion.get("frame_rows") == 376,
        "completion counts differ")
    add(errors, completion.get("acquisition_failures") == 0 and
        completion.get("decode_errors") == 0 and
        completion.get("reference_hash_mismatches") == 0 and
        completion.get("round0_mismatches") == 0, "completion integrity differs")
    completion_hashes = {
        "manifest_sha256": "manifest.json",
        "input_gate_sha256": "input_gate.json",
        "round0_gate_sha256": "round0_gate.json",
        "frames_sha256": "frames.csv",
        "paired_sha256": "paired.csv",
        "aggregate_sha256": "aggregate.csv",
    }
    for field, name in completion_hashes.items():
        add(errors, completion.get(field) == sha256(root / name),
            f"completion hash differs for {name}")

    summary = {
        "frame_rows": len(frames),
        "paired_rows": len(pairs),
        "aggregate_rows": len(aggregates),
        "experiment_source_files": archived_sources,
        "package_source_files": package_sources,
        "totals": {receiver: {"bit_errors": value[0], "exact_frames": value[1]}
                   for receiver, value in totals.items()},
    }
    return errors, summary


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        raise SystemExit("usage: validate_job.py OUTPUT CE002_REFERENCE_ROOT")
    root, reference_root = Path(argv[1]).resolve(), Path(argv[2]).resolve()
    errors, summary = validate(root, reference_root)
    result = {
        "schema_version": 1,
        "attempt_id": ATTEMPT_ID,
        "status": "pass" if not errors else "fail",
        "error_count": len(errors),
        "errors": errors,
        "summary": summary,
    }
    target = root / "validation.json"
    temporary = root / "validation.json.tmp"
    temporary.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(target)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"Validated exposed ICI anchor job: {root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
