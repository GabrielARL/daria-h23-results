#!/usr/bin/env python3
from __future__ import annotations

import csv
import json
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))

import import_baselines  # noqa: E402
import render_panels  # noqa: E402


class BaselineImportTests(unittest.TestCase):
    def setUp(self) -> None:
        self.baseline_dir = REPO / "data/baseline"
        self.csv_path = self.baseline_dir / import_baselines.CSV_NAME
        self.json_path = self.baseline_dir / import_baselines.JSON_NAME

    def test_checked_in_baselines_have_registered_hashes(self) -> None:
        self.assertEqual(import_baselines.sha256(self.csv_path), import_baselines.CSV_SHA256)
        self.assertEqual(import_baselines.sha256(self.json_path), import_baselines.JSON_SHA256)
        import_baselines.validate_source(self.csv_path, self.json_path)

    def test_import_is_byte_identical(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            output_dir = Path(temporary) / "baseline"
            copied_csv, copied_json = import_baselines.copy_verified(
                self.csv_path,
                self.json_path,
                output_dir,
            )
            self.assertEqual(copied_csv.read_bytes(), self.csv_path.read_bytes())
            self.assertEqual(copied_json.read_bytes(), self.json_path.read_bytes())

    def test_target_baseline_grid_loads_from_full_export(self) -> None:
        errors, payload, cells, metadata = render_panels.load_baselines(self.csv_path, self.json_path)
        self.assertEqual(metadata["commit"], render_panels.BASELINE_COMMIT)
        self.assertEqual(len(errors), 4 * 5 * 16)
        self.assertEqual(len(payload), 4 * 5)
        self.assertEqual(len(cells), 4 * 5)
        self.assertEqual(len(errors[("standard", 1024, 2.5, 0.0)]), 564)
        self.assertEqual(cells["15/joint_cwz"]["unexecuted_rows_left_out"], 1880)


def cajode_fixture(*, scored: int = 564, unscored: int = 0):
    errors = {}
    payload = {}
    cells = {}
    snr_keys = {render_panels.key_number(snr): snr for snr in render_panels.SNRS}
    for pilot in render_panels.PILOTS:
        payload[("cajode", render_panels.FFT_LENGTH, pilot)] = render_panels.EXPECTED_PAYLOAD[pilot]
        for snr in render_panels.SNRS:
            errors[("cajode", render_panels.FFT_LENGTH, pilot, snr)] = [0] * scored
        cells[f"{render_panels.FFT_LENGTH}/{render_panels.key_number(pilot)}/cajode"] = {
            "paths": render_panels.PATHS,
            "payload_bits": render_panels.EXPECTED_PAYLOAD[pilot],
            "attempted_frames_per_snr": {
                key: render_panels.ATTEMPTS_PER_CELL for key in snr_keys
            },
            "scored_frames_per_snr": {key: scored for key in snr_keys},
            "unscored_frames_per_snr": {key: unscored for key in snr_keys},
        }
    metadata = {
        "schema_version": 1,
        "receiver": "cajode",
        "run_status": "complete",
        "dry_run": False,
        "case_identity_verified": True,
        "protocol_id": "R3-CAJODE-P0-SLIDES-009-011-001",
        "expected_cases": 45_120,
        "completed_cases": 45_120,
        "missing_cases": 0,
        "execution_identity_sha256": "fixture-execution-identity",
        "cells": cells,
    }
    return errors, payload, metadata


def write_completion(path: Path, csv_path: Path, metadata_path: Path, **overrides) -> None:
    values = {
        "schema_version": 1,
        "attempt_id": "R3-CAJODE-P0-SLIDES-009-011-001",
        "status": "complete",
        "gate_passed": True,
        "expected_cases": 45_120,
        "completed_cases": 45_120,
        "missing_cases": 0,
        "histogram_sha256": render_panels.sha256(csv_path),
        "metadata_sha256": render_panels.sha256(metadata_path),
        "execution_identity_sha256": "fixture-execution-identity",
    }
    values.update(overrides)
    lines = []
    for key, value in values.items():
        if isinstance(value, bool):
            encoded = "true" if value else "false"
        elif isinstance(value, int):
            encoded = str(value)
        else:
            encoded = json.dumps(value)
        lines.append(f"{key} = {encoded}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


class CajodeCoverageTests(unittest.TestCase):
    def test_missing_histogram_cell_is_refused(self) -> None:
        errors, payload, metadata = cajode_fixture()
        del errors[("cajode", 1024, 15.0, 30.0)]
        with self.assertRaisesRegex(ValueError, "histogram has 0 frames, metadata says 564"):
            render_panels.validate_cajode_data(errors, payload, metadata)

    def test_zero_scored_cell_needs_no_histogram_row(self) -> None:
        errors, payload, metadata = cajode_fixture()
        histogram_key = ("cajode", 1024, 2.5, 0.0)
        del errors[histogram_key]
        cell = metadata["cells"]["1024/2.5/cajode"]
        cell["scored_frames_per_snr"]["0"] = 0
        cell["unscored_frames_per_snr"]["0"] = 564
        normalized = render_panels.validate_cajode_data(errors, payload, metadata)
        self.assertIn(histogram_key, errors)
        self.assertEqual(errors[histogram_key], [])
        self.assertEqual(normalized["2.5/cajode"]["share_denominator_per_snr"]["0"], 564)

    def test_incomplete_attempt_count_is_refused(self) -> None:
        errors, payload, metadata = cajode_fixture(scored=563, unscored=1)
        cell = metadata["cells"]["1024/2.5/cajode"]
        cell["attempted_frames_per_snr"]["0"] = 563
        with self.assertRaisesRegex(ValueError, "attempted 563, expected 564"):
            render_panels.validate_cajode_data(errors, payload, metadata)

    def test_dry_run_is_refused(self) -> None:
        errors, payload, metadata = cajode_fixture()
        metadata["dry_run"] = True
        with self.assertRaisesRegex(ValueError, "dry-run"):
            render_panels.validate_cajode_data(errors, payload, metadata)

    def test_metadata_protocol_id_must_match_registered_attempt(self) -> None:
        errors, payload, metadata = cajode_fixture()
        metadata["protocol_id"] = "R3-CAJODE-P0-SLIDES-009-011-OTHER"
        with self.assertRaisesRegex(ValueError, "metadata protocol_id"):
            render_panels.validate_cajode_data(errors, payload, metadata)

    def test_unscored_attempts_are_accounted_for_without_invented_errors(self) -> None:
        errors, payload, metadata = cajode_fixture(scored=563, unscored=1)
        normalized = render_panels.validate_cajode_data(errors, payload, metadata)
        cell = normalized["2.5/cajode"]
        self.assertEqual(cell["scored_frames_per_snr"]["0"], 563)
        self.assertEqual(cell["unscored_frames_per_snr"]["0"], 1)
        self.assertEqual(cell["share_denominator_per_snr"]["0"], 564)
        self.assertEqual(len(errors[("cajode", 1024, 2.5, 0.0)]), 563)

    def test_missing_result_files_are_refused(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with self.assertRaisesRegex(FileNotFoundError, "will not invent a fifth panel"):
                render_panels.load_cajode(
                    root / "missing.csv", root / "missing.json", root / "completion.toml"
                )

    def test_missing_completion_record_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            csv_path = root / "receiver_frame_errors.csv"
            metadata_path = root / "receiver_frame_errors.json"
            csv_path.write_text(",".join(render_panels.SCHEMA) + "\n", encoding="utf-8")
            metadata_path.write_text("{}\n", encoding="utf-8")
            with self.assertRaisesRegex(FileNotFoundError, "terminal completion record is missing"):
                render_panels.load_cajode(csv_path, metadata_path, root / "completion.toml")

    def test_completion_refuses_tampered_hash_and_terminal_fields(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            csv_path = root / "receiver_frame_errors.csv"
            metadata_path = root / "receiver_frame_errors.json"
            completion_path = root / "completion.toml"
            csv_path.write_text(",".join(render_panels.SCHEMA) + "\n", encoding="utf-8")
            metadata_path.write_text("{}\n", encoding="utf-8")

            cases = (
                ({"attempt_id": "R3-CAJODE-P0-SLIDES-009-011-OTHER"}, "completion attempt_id"),
                ({"histogram_sha256": "0" * 64}, "histogram digest mismatch"),
                ({"metadata_sha256": "f" * 64}, "metadata digest mismatch"),
                ({"status": "incomplete"}, "status is not complete"),
                ({"gate_passed": False}, "gate did not pass"),
                ({"completed_cases": 45_119}, "completed_cases is 45119, expected 45120"),
            )
            for overrides, expected_message in cases:
                with self.subTest(overrides=overrides):
                    write_completion(completion_path, csv_path, metadata_path, **overrides)
                    with self.assertRaisesRegex(ValueError, expected_message):
                        render_panels.load_completion(completion_path, csv_path, metadata_path)

    def test_footer_assigns_47_attempts_only_to_cajode(self) -> None:
        note = render_panels.footer_note(
            protocol_id=render_panels.EXPECTED_PROTOCOL_ID,
            has_unscored=False,
        )
        self.assertIn("CAJODE: 47 attempts per path/SNR", note)
        self.assertIn("baselines retain marked historical coverage", note)
        self.assertNotIn("47 attempts per path and SNR", note)
        self.assertLessEqual(max(map(len, note.splitlines())), 110)

    def test_footer_keeps_unscored_disclosure_on_its_own_bounded_line(self) -> None:
        note = render_panels.footer_note(
            protocol_id=render_panels.EXPECTED_PROTOCOL_ID,
            has_unscored=True,
        )
        self.assertEqual(
            note.splitlines()[-1],
            "Unscored attempts had no returned hard word and are marked, not assigned bit errors.",
        )
        self.assertLessEqual(max(map(len, note.splitlines())), 110)

    def test_coverage_footer_is_bounded_and_points_to_exact_counts(self) -> None:
        note = render_panels.footer_note(
            protocol_id=render_panels.EXPECTED_PROTOCOL_ID,
            has_unscored=True,
        )
        combined = render_panels.footer_with_coverage(
            note,
            ["a deliberately long per-cell diagnostic" * 20],
        )
        self.assertIn("exact counts appear in the cells and render summary", combined)
        self.assertNotIn("deliberately long", combined)
        self.assertLessEqual(max(map(len, combined.splitlines())), 110)

    def test_complete_fixture_renders_slides_and_five_by_five_documentation_panel(self) -> None:
        _, _, metadata = cajode_fixture(scored=563, unscored=1)
        zero_cell = metadata["cells"]["1024/2.5/cajode"]
        zero_cell["scored_frames_per_snr"]["0"] = 0
        zero_cell["unscored_frames_per_snr"]["0"] = 564
        with tempfile.TemporaryDirectory(prefix=".test-render-", dir=REPO) as temporary:
            root = Path(temporary)
            csv_path = root / "receiver_frame_errors.csv"
            json_path = root / "receiver_frame_errors.json"
            with csv_path.open("w", newline="", encoding="utf-8") as handle:
                writer = csv.DictWriter(handle, fieldnames=render_panels.SCHEMA, lineterminator="\n")
                writer.writeheader()
                for pilot in render_panels.PILOTS:
                    for snr in render_panels.SNRS:
                        cell = metadata["cells"][
                            f"1024/{render_panels.key_number(pilot)}/cajode"
                        ]
                        frames = cell["scored_frames_per_snr"][render_panels.key_number(snr)]
                        if frames == 0:
                            continue
                        writer.writerow(
                            {
                                "receiver": "cajode",
                                "fft_length": 1024,
                                "pilot_percent": f"{pilot:g}",
                                "snr_db": f"{snr:g}",
                                "payload_bits": render_panels.EXPECTED_PAYLOAD[pilot],
                                "bit_errors": 0,
                                "frames": frames,
                            }
                        )
            metadata["csv_sha256"] = render_panels.sha256(csv_path)
            json_path.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
            completion_path = root / "completion.toml"
            write_completion(completion_path, csv_path, json_path)
            figures, summary = render_panels.render(
                baseline_csv=REPO / "data/baseline/receiver_frame_errors.csv",
                baseline_json=REPO / "data/baseline/receiver_frame_errors.json",
                cajode_csv=csv_path,
                cajode_json=json_path,
                cajode_completion=completion_path,
                output_dir=root / "figures",
            )
            self.assertEqual(
                [path.name for path in figures],
                [
                    "p0_slide09_cajode.pdf",
                    "p0_slide10_cajode.pdf",
                    "p0_slide11_cajode.pdf",
                    "cajode_5x5_panel.pdf",
                ],
            )
            self.assertTrue(all(path.read_bytes().startswith(b"%PDF") for path in figures))
            self.assertGreater(
                render_panels.scatter_panels.footer_height(
                    render_panels.footer_with_coverage(
                        render_panels.footer_note(
                            protocol_id=render_panels.EXPECTED_PROTOCOL_ID,
                            has_unscored=True,
                        ),
                        ["present"],
                    )
                ),
                render_panels.scatter_panels.MIN_FOOTER,
            )
            summary_text = summary.read_text(encoding="utf-8")
            self.assertIn("baseline_receivers_rerun=false", summary_text)
            self.assertIn(
                "CAJODE, 2.5 % pilots, 2,284 payload bits: scored frames per SNR 0-563; "
                "exact-payload share over the registered denominator 0.0 % at 0 dB",
                summary_text,
            )


if __name__ == "__main__":
    unittest.main()
