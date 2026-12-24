from __future__ import annotations

import hashlib
import json
import tomllib
from pathlib import Path


RUN = Path(r"C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\payload-pilot-fill-3hosts-acer-20261224-001")
DIAG = RUN / "canonical-diagnostic-004"
NATIVE = DIAG / "native"
SPEED = RUN / "canonical-diagnostic-006" / "speed01"
REFERENCE = DIAG / "canonical-reference" / "witness" / "cases"
CASE_PLAN = DIAG / "canonical-cases.toml"
OUT = RUN / "canonical-diagnostic-004" / "comparison.json"

INPUT_HASH_FIELDS = (
    "payload_sha256",
    "transmitted_sha256",
    "replayed_sha256",
    "noise_sha256",
    "received_sha256",
    "corrected_sha256",
)
RECEIVER_FIELDS = (
    "payload_bits",
    "payload_errors",
    "syndrome",
    "crc_valid",
    "known_bits_valid",
    "strict_accepted",
    "decoder_iterations",
    "word_sha256",
    "decoded_payload_sha256",
)
COORDINATE_FIELDS = (
    "configuration",
    "pilot",
    "N",
    "rate",
    "hydrophone",
    "red",
    "snr_db",
    "frame",
    "capture_sha256",
    "configuration_sha256",
    "graph_sha256",
    "snapshot",
    "payload_seed",
    "noise_seed",
    "reference_power",
    "noise_power",
)


def load(path: Path) -> dict:
    return tomllib.loads(path.read_text(encoding="utf-8"))


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def comparison(left: dict, right: dict, fields: tuple[str, ...]) -> dict:
    mismatches = []
    matched = 0
    for field in fields:
        if left.get(field) == right.get(field):
            matched += 1
        else:
            mismatches.append(
                {
                    "field": field,
                    "left": left.get(field),
                    "right": right.get(field),
                }
            )
    return {"checked": len(fields), "matched": matched, "mismatches": mismatches}


def case_ids() -> list[str]:
    return [str(case["case_id"]) for case in load(CASE_PLAN)["cases"]]


def mode_case(root: Path, case_id: str) -> tuple[dict, dict, dict, dict]:
    case = root / "cases" / case_id
    return (
        load(case / "input.toml"),
        load(case / "standard_ofdm.toml"),
        load(case / "partial_fft.toml"),
        load(case / "complete.toml"),
    )


def main() -> None:
    ids = case_ids()
    result = {
        "schema_version": 1,
        "status": "pass",
        "case_count": len(ids),
        "input_hash_fields": list(INPUT_HASH_FIELDS),
        "receiver_fields": list(RECEIVER_FIELDS),
        "coordinate_fields": list(COORDINATE_FIELDS),
        "native_vs_speed01": {
            "input_hash_equalities": {"checked": 0, "matched": 0, "mismatches": []},
            "receiver_field_equalities": {"checked": 0, "matched": 0, "mismatches": []},
        },
        "mode_vs_canonical": {"native": {}, "speed01": {}},
        "cases": [],
    }
    for case_id in ids:
        expected_input = load(REFERENCE / case_id / "input.toml")
        expected_receivers = {
            "standard_ofdm": load(REFERENCE / case_id / "standard_ofdm.toml"),
            "partial_fft": load(REFERENCE / case_id / "partial_fft.toml"),
        }
        native_input, native_std, native_partial, native_complete = mode_case(NATIVE, case_id)
        speed_input, speed_std, speed_partial, speed_complete = mode_case(SPEED, case_id)
        native_receivers = {"standard_ofdm": native_std, "partial_fft": native_partial}
        speed_receivers = {"standard_ofdm": speed_std, "partial_fft": speed_partial}
        native_input_cmp = comparison(native_input, expected_input, INPUT_HASH_FIELDS)
        speed_input_cmp = comparison(speed_input, expected_input, INPUT_HASH_FIELDS)
        native_speed_input_cmp = comparison(native_input, speed_input, INPUT_HASH_FIELDS)
        result["native_vs_speed01"]["input_hash_equalities"]["checked"] += native_speed_input_cmp["checked"]
        result["native_vs_speed01"]["input_hash_equalities"]["matched"] += native_speed_input_cmp["matched"]
        result["native_vs_speed01"]["input_hash_equalities"]["mismatches"].extend(
            [{"case_id": case_id, **item} for item in native_speed_input_cmp["mismatches"]]
        )
        case_result = {
            "case_id": case_id,
            "input_hashes": {
                "native_vs_canonical": native_input_cmp,
                "speed01_vs_canonical": speed_input_cmp,
                "native_vs_speed01": native_speed_input_cmp,
            },
            "coordinates": {
                "native_vs_canonical": comparison(native_input, expected_input, COORDINATE_FIELDS),
                "speed01_vs_canonical": comparison(speed_input, expected_input, COORDINATE_FIELDS),
            },
            "receivers": {},
            "state": {},
        }
        for mode, mode_input, receivers, complete in (
            ("native", native_input, native_receivers, native_complete),
            ("speed01", speed_input, speed_receivers, speed_complete),
        ):
            input_cmp = comparison(mode_input, expected_input, INPUT_HASH_FIELDS)
            result["mode_vs_canonical"][mode].setdefault(
                "input_hash_equalities", {"checked": 0, "matched": 0, "mismatches": []}
            )
            result["mode_vs_canonical"][mode]["input_hash_equalities"]["checked"] += input_cmp["checked"]
            result["mode_vs_canonical"][mode]["input_hash_equalities"]["matched"] += input_cmp["matched"]
            if input_cmp["mismatches"]:
                result["mode_vs_canonical"][mode]["input_hash_equalities"]["mismatches"].extend(
                    [{"case_id": case_id, **item} for item in input_cmp["mismatches"]]
                )
            result["mode_vs_canonical"][mode].setdefault(
                "coordinate_equalities", {"checked": 0, "matched": 0, "mismatches": []}
            )
            coordinate_cmp = comparison(mode_input, expected_input, COORDINATE_FIELDS)
            result["mode_vs_canonical"][mode]["coordinate_equalities"]["checked"] += coordinate_cmp["checked"]
            result["mode_vs_canonical"][mode]["coordinate_equalities"]["matched"] += coordinate_cmp["matched"]
            case_result["state"][mode] = {
                "complete_status": complete.get("status"),
                "complete_sha256": digest((NATIVE if mode == "native" else SPEED) / "cases" / case_id / "complete.toml"),
                "state_jls_sha256": digest((NATIVE if mode == "native" else SPEED) / "cases" / case_id / "state.jls"),
                "state_jls_bytes": ((NATIVE if mode == "native" else SPEED) / "cases" / case_id / "state.jls").stat().st_size,
            }
            for receiver, actual in receivers.items():
                canonical_cmp = comparison(actual, expected_receivers[receiver], RECEIVER_FIELDS)
                native_speed_cmp = comparison(native_receivers[receiver], speed_receivers[receiver], RECEIVER_FIELDS)
                case_result["receivers"].setdefault(receiver, {})[mode + "_vs_canonical"] = canonical_cmp
                bucket = result["mode_vs_canonical"][mode].setdefault(
                    "receiver_field_equalities", {"checked": 0, "matched": 0, "mismatches": []}
                )
                bucket["checked"] += canonical_cmp["checked"]
                bucket["matched"] += canonical_cmp["matched"]
                if canonical_cmp["mismatches"]:
                    bucket["mismatches"].extend(
                        [{"case_id": case_id, "receiver": receiver, **item} for item in canonical_cmp["mismatches"]]
                    )
                if mode == "native":
                    case_result["receivers"][receiver]["native_vs_speed01"] = native_speed_cmp
                    result["native_vs_speed01"]["receiver_field_equalities"]["checked"] += native_speed_cmp["checked"]
                    result["native_vs_speed01"]["receiver_field_equalities"]["matched"] += native_speed_cmp["matched"]
                    if native_speed_cmp["mismatches"]:
                        result["native_vs_speed01"]["receiver_field_equalities"]["mismatches"].extend(
                            [{"case_id": case_id, "receiver": receiver, **item} for item in native_speed_cmp["mismatches"]]
                        )
        result["cases"].append(case_result)

    checks = [
        result["native_vs_speed01"]["input_hash_equalities"],
        result["native_vs_speed01"]["receiver_field_equalities"],
        *(
            result["mode_vs_canonical"][mode][key]
            for mode in ("native", "speed01")
            for key in ("input_hash_equalities", "receiver_field_equalities", "coordinate_equalities")
        ),
    ]
    if any(check["matched"] != check["checked"] for check in checks):
        result["status"] = "fail"
    result["summary"] = {
        "native_vs_speed01_input_hash_equalities": result["native_vs_speed01"]["input_hash_equalities"],
        "native_vs_speed01_receiver_field_equalities": result["native_vs_speed01"]["receiver_field_equalities"],
        "native_vs_canonical_input_hash_equalities": result["mode_vs_canonical"]["native"]["input_hash_equalities"],
        "speed01_vs_canonical_input_hash_equalities": result["mode_vs_canonical"]["speed01"]["input_hash_equalities"],
    }
    OUT.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps({"status": result["status"], "case_count": len(ids), "out": str(OUT), "summary": result["summary"]}, indent=2))


if __name__ == "__main__":
    main()
