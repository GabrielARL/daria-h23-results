#!/usr/bin/env python3
"""Render p0 slide 9 with CAJODE as the fifth receiver column.

The four baseline receivers are read from the frozen imported histogram.  The
script never executes them.  It requires a complete, non-dry-run CAJODE result
manifest and refuses to render if an expected attempt or payload-error score
is missing from the manifest without being accounted for as unscored.  CAJODE
is restricted to Red 1/hydrophone 1 and a maximum of 50 scientific updates;
the frozen baselines retain their original multi-path scope.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import sys
import tempfile
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.backends.backend_pdf import PdfPages

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 on the registered machine
    import tomli as tomllib

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
import scatter_panels  # noqa: E402

SCHEMA = (
    "receiver",
    "fft_length",
    "pilot_percent",
    "snr_db",
    "payload_bits",
    "bit_errors",
    "frames",
)
BASELINE_RECEIVERS = ("standard", "partial_fft", "receiver6", "joint_cwz")
RECEIVERS = BASELINE_RECEIVERS + ("cajode",)
PILOT_GROUPS = ((2.5, 5.0), (7.5, 12.0), (15.0,))
PILOTS = tuple(pilot for group in PILOT_GROUPS for pilot in group)
SNRS = scatter_panels.SNRS
FFT_LENGTH = 1024
CJ_CAPTURE = 1
CJ_HYDROPHONE = 1
CJ_PATHS = 1
FRAMES_PER_PATH = 47
ATTEMPTS_PER_CELL = CJ_PATHS * FRAMES_PER_PATH
EXPECTED_CASES = len(PILOTS) * len(SNRS) * ATTEMPTS_PER_CELL
EXPECTED_SHARDS = len(PILOTS) * CJ_PATHS
EXPECTED_PROTOCOL_ID = "R3-CAJODE-P0-SLIDE-009-003"
SCIENTIFIC_MAXIMUM_UPDATES = 50
ANCHOR_MAXIMUM_UPDATES = 200
SCIENTIFIC_ANCHOR_CASE_ID = "p075-snr18-red1-h1-f02"
EXPECTED_PAYLOAD = {2.5: 2284, 5.0: 2024, 7.5: 1774, 12.0: 1314, 15.0: 1004}
BASELINE_COMMIT = "860e09bef381aef6cd7a76b804c363f818874ad4"
BASELINE_METADATA_SHA256 = "0b6594b83ead61f747c4da80f9b7e842f693fed5e3106df866d559dbe06efb96"


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def key_number(value: float) -> str:
    return f"{value:g}"


def validate_registered_scope(record: dict, *, source: str) -> None:
    """Require the single-path scope, budgets, and independent p075 science case."""
    for field, expected in (
        ("scientific_maximum_updates", SCIENTIFIC_MAXIMUM_UPDATES),
        ("anchor_maximum_updates", ANCHOR_MAXIMUM_UPDATES),
    ):
        value = record.get(field)
        if isinstance(value, bool) or not isinstance(value, int) or value != expected:
            raise ValueError(f"CAJODE {source} {field} is {value!r}, expected {expected}")
    for field, expected in (("captures", [CJ_CAPTURE]), ("hydrophones", [CJ_HYDROPHONE])):
        value = record.get(field)
        if not isinstance(value, list) or value != expected:
            raise ValueError(f"CAJODE {source} {field} is {value!r}, expected {expected!r}")
    scientific_anchor_case_id = record.get("scientific_anchor_case_id")
    if scientific_anchor_case_id != SCIENTIFIC_ANCHOR_CASE_ID:
        raise ValueError(
            f"CAJODE {source} scientific_anchor_case_id is {scientific_anchor_case_id!r}, "
            f"expected {SCIENTIFIC_ANCHOR_CASE_ID!r}"
        )
    if record.get("scientific_anchor_case_included") is not True:
        raise ValueError(
            f"CAJODE {source} does not include the independent 50-update p075 scientific case"
        )


def validate_scientific_anchor_agreement(completion: dict, metadata: dict) -> None:
    """Require the terminal records to describe the same independent science case."""
    for field in ("scientific_anchor_case_id", "scientific_anchor_case_included"):
        if completion.get(field) != metadata.get(field):
            raise ValueError(f"CAJODE completion and metadata {field} values differ")


def read_histogram(path: Path, expected_receivers: set[str], *, select_target_scope: bool = False):
    if not path.is_file():
        raise FileNotFoundError(f"required result file is missing: {path}")
    errors: dict[tuple[str, int, float, float], list[int]] = defaultdict(list)
    payload: dict[tuple[str, int, float], int] = {}
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle)
        if tuple(reader.fieldnames or ()) != SCHEMA:
            raise ValueError(f"unexpected CSV schema in {path}: {reader.fieldnames!r}")
        for line_number, row in enumerate(reader, start=2):
            receiver = row["receiver"]
            if receiver not in expected_receivers:
                raise ValueError(f"unexpected receiver {receiver!r} at {path}:{line_number}")
            fft_length = int(row["fft_length"])
            pilot = float(row["pilot_percent"])
            snr = float(row["snr_db"])
            payload_bits = int(row["payload_bits"])
            bit_errors = int(row["bit_errors"])
            frames = int(row["frames"])
            if fft_length != FFT_LENGTH or pilot not in PILOTS or snr not in SNRS:
                if select_target_scope:
                    continue
                raise ValueError(f"out-of-scope histogram row at {path}:{line_number}")
            if payload_bits != EXPECTED_PAYLOAD[pilot]:
                raise ValueError(f"wrong payload length at {path}:{line_number}")
            if not 0 <= bit_errors <= payload_bits:
                raise ValueError(f"invalid payload-error count at {path}:{line_number}")
            if frames <= 0:
                raise ValueError(f"non-positive histogram count at {path}:{line_number}")
            errors[(receiver, fft_length, pilot, snr)].extend([bit_errors] * frames)
            payload_key = (receiver, fft_length, pilot)
            previous = payload.setdefault(payload_key, payload_bits)
            if previous != payload_bits:
                raise ValueError(f"inconsistent payload length at {path}:{line_number}")
    return errors, payload


def load_baselines(csv_path: Path, metadata_path: Path):
    if not metadata_path.is_file():
        raise FileNotFoundError(f"required baseline metadata is missing: {metadata_path}")
    if sha256(metadata_path) != BASELINE_METADATA_SHA256:
        raise ValueError("baseline metadata digest mismatch")
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    if metadata.get("commit") != BASELINE_COMMIT:
        raise ValueError("baseline source commit changed")
    if metadata.get("repository") != "https://github.com/org-arl/sonique.git":
        raise ValueError("baseline source repository changed")
    if metadata.get("code_rate") != "1/4":
        raise ValueError("baseline code rate changed")
    if metadata.get("csv_sha256") != sha256(csv_path):
        raise ValueError("baseline CSV digest mismatch")
    errors, payload = read_histogram(csv_path, set(BASELINE_RECEIVERS), select_target_scope=True)

    cells: dict[str, dict] = {}
    for receiver in BASELINE_RECEIVERS:
        for pilot in PILOTS:
            metadata_key = f"{FFT_LENGTH}/{key_number(pilot)}/{receiver}"
            source_cell = metadata.get("cells", {}).get(metadata_key)
            if source_cell is None:
                raise ValueError(f"baseline metadata is missing {metadata_key}")
            scored = {key_number(snr): len(errors[(receiver, FFT_LENGTH, pilot, snr)]) for snr in SNRS}
            declared = {key_number(snr): int(source_cell["frames_per_snr"][key_number(snr)]) for snr in SNRS}
            if scored != declared:
                raise ValueError(f"baseline histogram/metadata mismatch in {metadata_key}")
            if int(source_cell["payload_bits"]) != EXPECTED_PAYLOAD[pilot]:
                raise ValueError(f"baseline payload mismatch in {metadata_key}")
            cells[f"{pilot:g}/{receiver}"] = {
                "paths": int(source_cell["paths"]),
                "payload_bits": int(source_cell["payload_bits"]),
                "scored_frames_per_snr": scored,
                "unscored_frames_per_snr": {key_number(snr): 0 for snr in SNRS},
                "share_denominator_per_snr": scored,
                "unexecuted_rows_left_out": int(source_cell["unexecuted_rows_left_out"]),
            }
    return errors, payload, cells, metadata


def validate_cajode_data(errors, payload, metadata: dict) -> dict[str, dict]:
    """Validate full attempted coverage and honest accounting of unscored rows."""
    if metadata.get("schema_version") != 1:
        raise ValueError("unsupported CAJODE metadata schema")
    if metadata.get("receiver") != "cajode":
        raise ValueError("CAJODE metadata receiver must be 'cajode'")
    if metadata.get("run_status") != "complete":
        raise ValueError("CAJODE campaign is not complete")
    if metadata.get("dry_run") is not False:
        raise ValueError("dry-run or unspecified CAJODE results cannot be plotted")
    if metadata.get("case_identity_verified") is not True:
        raise ValueError("CAJODE case identity was not verified against the frozen campaign")
    protocol_id = metadata.get("protocol_id")
    if protocol_id != EXPECTED_PROTOCOL_ID:
        raise ValueError(
            f"CAJODE metadata protocol_id is {protocol_id!r}, expected {EXPECTED_PROTOCOL_ID!r}"
        )
    validate_registered_scope(metadata, source="metadata")

    expected_keys = {f"{FFT_LENGTH}/{key_number(pilot)}/cajode" for pilot in PILOTS}
    actual_cells = metadata.get("cells")
    if not isinstance(actual_cells, dict) or set(actual_cells) != expected_keys:
        missing = sorted(expected_keys - set(actual_cells or {}))
        extra = sorted(set(actual_cells or {}) - expected_keys)
        raise ValueError(f"CAJODE metadata cell mismatch: missing={missing!r}, extra={extra!r}")

    normalized: dict[str, dict] = {}
    expected_histogram_keys = {
        ("cajode", FFT_LENGTH, pilot, snr) for pilot in PILOTS for snr in SNRS
    }
    extra_histogram_keys = set(errors) - expected_histogram_keys
    if extra_histogram_keys:
        raise ValueError(f"CAJODE histogram has out-of-scope cells: {sorted(extra_histogram_keys)[:3]!r}")

    for pilot in PILOTS:
        cell_key = f"{FFT_LENGTH}/{key_number(pilot)}/cajode"
        cell = actual_cells[cell_key]
        if int(cell.get("paths", -1)) != CJ_PATHS:
            raise ValueError(
                f"CAJODE {cell_key} is not restricted to the registered Red 1/hydrophone 1 path"
            )
        if int(cell.get("payload_bits", -1)) != EXPECTED_PAYLOAD[pilot]:
            raise ValueError(f"CAJODE payload mismatch in {cell_key}")
        payload_key = ("cajode", FFT_LENGTH, pilot)
        csv_payload = payload.get(payload_key)
        if csv_payload is not None and csv_payload != EXPECTED_PAYLOAD[pilot]:
            raise ValueError(f"CAJODE CSV payload mismatch at {pilot:g}% pilots")

        attempted_map = cell.get("attempted_frames_per_snr", {})
        scored_map = cell.get("scored_frames_per_snr", {})
        unscored_map = cell.get("unscored_frames_per_snr", {})
        expected_snr_keys = {key_number(snr) for snr in SNRS}
        for name, mapping in (
            ("attempted_frames_per_snr", attempted_map),
            ("scored_frames_per_snr", scored_map),
            ("unscored_frames_per_snr", unscored_map),
        ):
            if not isinstance(mapping, dict) or set(mapping) != expected_snr_keys:
                raise ValueError(f"CAJODE {cell_key} has incomplete {name}")

        for snr in SNRS:
            snr_key = key_number(snr)
            attempted = int(attempted_map[snr_key])
            scored = int(scored_map[snr_key])
            unscored = int(unscored_map[snr_key])
            histogram_key = ("cajode", FFT_LENGTH, pilot, snr)
            actual = len(errors.get(histogram_key, ()))
            if attempted != ATTEMPTS_PER_CELL:
                raise ValueError(
                    f"CAJODE {cell_key} at {snr:g} dB attempted {attempted}, expected {ATTEMPTS_PER_CELL}"
                )
            if scored < 0 or unscored < 0:
                raise ValueError(f"CAJODE {cell_key} at {snr:g} dB has a negative coverage count")
            if scored + unscored != attempted:
                raise ValueError(f"CAJODE {cell_key} at {snr:g} dB does not account for every attempt")
            if actual != scored:
                raise ValueError(
                    f"CAJODE {cell_key} at {snr:g} dB histogram has {actual} frames, metadata says {scored}"
                )
            errors.setdefault(histogram_key, [])

        # A header-only histogram is legitimate when every attempt for this
        # pilot layout failed before a hard word existed. The authenticated
        # metadata still supplies the registered payload denominator.
        payload.setdefault(payload_key, EXPECTED_PAYLOAD[pilot])

        normalized[f"{pilot:g}/cajode"] = {
            "paths": CJ_PATHS,
            "payload_bits": EXPECTED_PAYLOAD[pilot],
            "scored_frames_per_snr": {key: int(value) for key, value in scored_map.items()},
            "unscored_frames_per_snr": {key: int(value) for key, value in unscored_map.items()},
            "share_denominator_per_snr": {key_number(snr): ATTEMPTS_PER_CELL for snr in SNRS},
            "unexecuted_rows_left_out": 0,
        }
    return normalized


def load_completion(completion_path: Path, csv_path: Path, metadata_path: Path) -> dict:
    if not completion_path.is_file():
        raise FileNotFoundError(f"CAJODE terminal completion record is missing: {completion_path}")
    with completion_path.open("rb") as handle:
        completion = tomllib.load(handle)

    if completion.get("schema_version") != 1:
        raise ValueError("unsupported CAJODE completion schema")
    if completion.get("attempt_id") != EXPECTED_PROTOCOL_ID:
        raise ValueError(
            f"CAJODE completion attempt_id is {completion.get('attempt_id')!r}, "
            f"expected {EXPECTED_PROTOCOL_ID!r}"
        )
    if completion.get("status") != "complete":
        raise ValueError("CAJODE completion status is not complete")
    if completion.get("gate_passed") is not True:
        raise ValueError("CAJODE completion gate did not pass")
    validate_registered_scope(completion, source="completion")
    for field, expected in (
        ("expected_cases", EXPECTED_CASES),
        ("completed_cases", EXPECTED_CASES),
        ("missing_cases", 0),
        ("expected_shards", EXPECTED_SHARDS),
        ("completed_shards", EXPECTED_SHARDS),
        ("missing_shards", 0),
    ):
        value = completion.get(field)
        if isinstance(value, bool) or not isinstance(value, int) or value != expected:
            raise ValueError(f"CAJODE completion {field} is {value!r}, expected {expected}")
    if completion.get("anchor_included_in_aggregate") is not False:
        raise ValueError("CAJODE completion does not exclude the anchor from the aggregate")
    anchor_sha256 = completion.get("anchor_completion_sha256")
    if not isinstance(anchor_sha256, str) or len(anchor_sha256) != 64:
        raise ValueError("CAJODE completion lacks an authenticated anchor digest")
    if completion.get("histogram_sha256") != sha256(csv_path):
        raise ValueError("CAJODE completion histogram digest mismatch")
    if completion.get("metadata_sha256") != sha256(metadata_path):
        raise ValueError("CAJODE completion metadata digest mismatch")
    anchor_path = completion_path.parent / "anchor" / "completion.toml"
    if not anchor_path.is_file():
        raise FileNotFoundError(f"CAJODE anchor completion record is missing: {anchor_path}")
    if sha256(anchor_path) != anchor_sha256:
        raise ValueError("CAJODE anchor completion digest mismatch")
    return completion


def footer_note(*, protocol_id: str, has_unscored: bool) -> str:
    note_lines = [
        f"Rate 1/4, N = {FFT_LENGTH}. CAJODE: Red 1/hydrophone 1 only; 47 attempts per pilot/SNR cell.",
        "CAJODE used a maximum of 50 updates; its separate p075 anchor used 200 and is excluded.",
        "Specified SNR = replayed-signal sample power / target expected added-noise power; not Eb/N0.",
        "Upper scatter: scored outputs only; orange has payload errors, blue at 0 has none.",
        "Lower curves: exact-payload share over each registered denominator; CAJODE uses all 47 attempts.",
        f"Frozen Sonique baselines ({BASELINE_COMMIT[:7]}) retain their multi-path scope; CAJODE ran under {protocol_id}.",
        "CAJODE is a single-path descriptive result; the columns do not support a pooled population comparison.",
        "Packet-level received-sample and noise-realization identity across the five columns is unverified.",
    ]
    if has_unscored:
        note_lines.append(
            "Unscored attempts returned no hard word: no BER point is invented, and they count as not exact."
        )
    return "\n".join(note_lines)


def footer_with_coverage(note: str, coverage_notes: list[str]) -> str:
    if not coverage_notes:
        return note
    return (
        note
        + "\nMarked cells report coverage exceptions; exact counts appear in the cells and render summary."
    )


def has_coverage_exceptions(cells: dict[str, dict]) -> bool:
    return any(
        sum(cell["unscored_frames_per_snr"].values()) > 0
        or int(cell.get("unexecuted_rows_left_out", 0)) > 0
        for cell in cells.values()
    )


def label_cajode_scope(figure) -> None:
    """Make the intentionally narrow CAJODE scope visible on every PDF page."""
    cajode_axes = [axis for axis in figure.axes if axis.get_title() == "CAJODE"]
    if len(cajode_axes) != 1:
        raise ValueError(f"expected one CAJODE column title, found {len(cajode_axes)}")
    cajode_axes[0].set_title(
        "CAJODE\nRed 1 / hydrophone 1\nmaximum 50 updates",
        fontsize=5.7,
        pad=2,
        weight="bold",
        linespacing=0.95,
    )


def load_cajode(csv_path: Path, metadata_path: Path, completion_path: Path):
    if not csv_path.is_file():
        raise FileNotFoundError(
            f"CAJODE results are missing: {csv_path}. Run the registered measured campaign; "
            "the plotter will not invent a fifth panel."
        )
    if not metadata_path.is_file():
        raise FileNotFoundError(f"CAJODE result metadata is missing: {metadata_path}")
    completion = load_completion(completion_path, csv_path, metadata_path)
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    if metadata.get("csv_sha256") != sha256(csv_path):
        raise ValueError("CAJODE result digest mismatch")
    if completion.get("attempt_id") != metadata.get("protocol_id"):
        raise ValueError("CAJODE completion and metadata protocol identities differ")
    validate_scientific_anchor_agreement(completion, metadata)
    if metadata.get("expected_cases") != EXPECTED_CASES:
        raise ValueError("CAJODE metadata expected-case count changed")
    if metadata.get("completed_cases") != EXPECTED_CASES or metadata.get("missing_cases") != 0:
        raise ValueError("CAJODE metadata does not record complete case coverage")
    if (
        metadata.get("expected_shards") != EXPECTED_SHARDS
        or metadata.get("completed_shards") != EXPECTED_SHARDS
        or metadata.get("missing_shards") != 0
    ):
        raise ValueError("CAJODE metadata does not record complete shard coverage")
    if completion.get("execution_identity_sha256") != metadata.get("execution_identity_sha256"):
        raise ValueError("CAJODE completion and metadata execution identities differ")
    if metadata.get("anchor_included_in_aggregate") is not False:
        raise ValueError("CAJODE metadata does not exclude the anchor from the aggregate")
    if metadata.get("anchor_completion_sha256") != completion.get("anchor_completion_sha256"):
        raise ValueError("CAJODE completion and metadata anchor digests differ")
    errors, payload = read_histogram(csv_path, {"cajode"})
    cells = validate_cajode_data(errors, payload, metadata)
    return errors, payload, cells, metadata, completion


def render(
    *,
    baseline_csv: Path,
    baseline_json: Path,
    cajode_csv: Path,
    cajode_json: Path,
    cajode_completion: Path,
    output_dir: Path,
):
    baseline_errors, baseline_payload, baseline_cells, baseline_metadata = load_baselines(
        baseline_csv, baseline_json
    )
    cajode_errors, cajode_payload, cajode_cells, cajode_metadata, cajode_terminal = load_cajode(
        cajode_csv, cajode_json, cajode_completion
    )
    errors = {**baseline_errors, **cajode_errors}
    payload = {**baseline_payload, **cajode_payload}
    cells = {**baseline_cells, **cajode_cells}

    output_dir.mkdir(parents=True, exist_ok=True)
    summary_lines = [
        "p0 slide 9 redrawn in three pages with CAJODE as the fifth receiver column",
        f"baseline_csv={baseline_csv} sha256={sha256(baseline_csv)}",
        f"baseline_source_commit={baseline_metadata['commit']}",
        f"cajode_csv={cajode_csv} sha256={sha256(cajode_csv)}",
        f"cajode_completion={cajode_completion} sha256={sha256(cajode_completion)}",
        f"cajode_completion_gate_passed={str(cajode_terminal['gate_passed']).lower()}",
        f"cajode_protocol_id={cajode_metadata['protocol_id']}",
        "cajode_scope=Red 1/hydrophone 1 only (single path)",
        f"scientific_maximum_updates={SCIENTIFIC_MAXIMUM_UPDATES}",
        f"anchor_maximum_updates={ANCHOR_MAXIMUM_UPDATES}",
        "anchor_included_in_aggregate=false",
        "claim_boundary=single-path descriptive result; not a pooled or population comparison",
        "baseline_receivers_rerun=false",
    ]
    with tempfile.TemporaryDirectory(prefix=".render-panels-", dir=output_dir) as temporary:
        temporary_dir = Path(temporary)
        temporary_path = temporary_dir / "p0_slide09_cajode.pdf"
        with PdfPages(
            temporary_path,
            metadata={
                "Title": "CAJODE, Red 1/hydrophone 1, maximum 50 scientific updates",
                "Subject": "Single-path descriptive slide-9 result; separate 200-update anchor excluded",
                "CreationDate": None,
                "ModDate": None,
            },
        ) as pdf:
            for part, pilot_group in enumerate(PILOT_GROUPS, start=1):
                selected_errors = {
                    (receiver, pilot, snr): errors[(receiver, FFT_LENGTH, pilot, snr)]
                    for receiver in RECEIVERS
                    for pilot in pilot_group
                    for snr in SNRS
                }
                selected_payload = {
                    (receiver, pilot): payload[(receiver, FFT_LENGTH, pilot)]
                    for receiver in RECEIVERS
                    for pilot in pilot_group
                }
                selected_cells = {
                    f"{pilot:g}/{receiver}": cells[f"{pilot:g}/{receiver}"]
                    for receiver in RECEIVERS
                    for pilot in pilot_group
                }
                has_unscored = any(
                    sum(cell["unscored_frames_per_snr"].values()) > 0
                    for cell in selected_cells.values()
                )
                note = footer_note(
                    protocol_id=cajode_metadata["protocol_id"], has_unscored=has_unscored
                )
                expected_coverage_notes = has_coverage_exceptions(selected_cells)
                if expected_coverage_notes:
                    note = footer_with_coverage(note, ["present"])
                figure, cell_lines, coverage_notes = scatter_panels.slide_figure(
                    n=FFT_LENGTH,
                    pilots=pilot_group,
                    receivers=RECEIVERS,
                    errors=selected_errors,
                    payload=selected_payload,
                    cells=selected_cells,
                    part=part,
                    note=note,
                )
                label_cajode_scope(figure)
                if bool(coverage_notes) != expected_coverage_notes:
                    raise ValueError("coverage annotation detection disagrees with rendered cells")
                if scatter_panels.footer_axis_clearance(figure) <= 0:
                    raise ValueError("footer overlaps the bottom-row SNR labels")
                pdf.savefig(figure, dpi=300)
                plt.close(figure)
                summary_lines.append(
                    f"page={part} pilots={','.join(f'{pilot:g}' for pilot in pilot_group)}% "
                    "cajode_scope=Red 1/hydrophone 1 only scientific_maximum_updates=50"
                )
                summary_lines.extend(cell_lines)

        final_path = output_dir / temporary_path.name
        try:
            summary_figure_path = final_path.relative_to(REPO)
        except ValueError:
            summary_figure_path = final_path
        summary_lines.append(
            f"figure={summary_figure_path} pages={len(PILOT_GROUPS)} "
            "pilot_groups=2.5,5|7.5,12|15% "
            f"sha256={sha256(temporary_path)}"
        )
        os.replace(temporary_path, final_path)

    summary_path = output_dir / "p0_slide09_cajode.txt"
    summary_path.write_text("\n".join(summary_lines) + "\n", encoding="utf-8")
    return [final_path], summary_path


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--baseline-csv",
        type=Path,
        default=REPO / "data/baseline/receiver_frame_errors.csv",
    )
    parser.add_argument(
        "--baseline-json",
        type=Path,
        default=REPO / "data/baseline/receiver_frame_errors.json",
    )
    parser.add_argument(
        "--cajode-csv",
        type=Path,
        default=REPO / "results/cajode-slide09-003/receiver_frame_errors.csv",
    )
    parser.add_argument(
        "--cajode-json",
        type=Path,
        default=REPO / "results/cajode-slide09-003/receiver_frame_errors.json",
    )
    parser.add_argument(
        "--cajode-completion",
        type=Path,
        default=REPO / "results/cajode-slide09-003/completion.toml",
    )
    parser.add_argument("--output-dir", type=Path, default=REPO / "figures")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    figures, summary = render(
        baseline_csv=args.baseline_csv,
        baseline_json=args.baseline_json,
        cajode_csv=args.cajode_csv,
        cajode_json=args.cajode_json,
        cajode_completion=args.cajode_completion,
        output_dir=args.output_dir,
    )
    for figure in figures:
        print(f"wrote {figure} sha256={sha256(figure)}")
    print(f"wrote {summary} sha256={sha256(summary)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
