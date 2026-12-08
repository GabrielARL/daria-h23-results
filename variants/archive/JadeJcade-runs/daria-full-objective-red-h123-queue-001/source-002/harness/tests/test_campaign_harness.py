from __future__ import annotations

import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


HARNESS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HARNESS))

import campaign_aggregate as aggregate
import campaign_controller as controller
import generate_cases_registry as registry_generator


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def toml_scalar(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return json.dumps(value)
    return str(value)


def write_flat_toml(path: Path, values: dict) -> None:
    path.write_text(
        "".join(f"{key} = {toml_scalar(value)}\n" for key, value in values.items()),
        encoding="utf-8",
    )


def old_case(spec: aggregate.CaseSpec, errors: int = 0) -> aggregate.OldCase:
    hashes = {name: "a" * 64 for name in aggregate.PHYSICAL_HASH_FIELDS}
    return aggregate.OldCase(
        case_id=spec.case_id,
        pilot=spec.pilot,
        capture=spec.capture,
        snr_db=spec.snr_db,
        frame=spec.frame,
        payload_bits=1000,
        payload_errors=errors,
        strict_packet_success=False,
        snapshot=11,
        payload_seed=22,
        noise_seed=33,
        physical_hashes=hashes,
        source_path="/authenticated/old.csv",
        source_sha256="b" * 64,
    )


def write_case(
    campaign: Path,
    spec: aggregate.CaseSpec,
    old: aggregate.OldCase,
    *,
    errors: int,
    eligible: bool,
) -> None:
    root = campaign / spec.relative_directory
    root.mkdir(parents=True, exist_ok=True)
    input_values = {
        "case_id": spec.case_id,
        "reference_match": True,
        "pilot_id": spec.pilot,
        "capture": spec.capture,
        "hydrophone": spec.hydrophone,
        "frame": spec.frame,
        "snr_db": float(spec.snr_db),
        "snapshot": old.snapshot,
        "payload_seed": old.payload_seed,
        "noise_seed": old.noise_seed,
        "payload_bits": old.payload_bits,
        **old.physical_hashes,
    }
    result_values = {
        "case_id": spec.case_id,
        "ordinal": spec.ordinal,
        "campaign_attempt_id": "TEST-001",
        "status": "decoded_usable" if eligible else "decoded_ineligible",
        "payload_returned": True,
        "payload_errors": errors,
        "decoded_bits": old.payload_bits,
        "ber_eligible": eligible,
        "strict_packet_success": False,
        "raw_output_durable_before_truth_scoring": True,
        "crc_not_used_as_ber_filter": True,
        "endpoint_kind": "completed_fixed_schedule",
        "syndrome": 7,
        "crc_valid": False,
        "numerical_status": "test",
        "iterations_run": 50,
        "update_attempts": 50,
    }
    write_flat_toml(root / "input.toml", input_values)
    write_flat_toml(root / "result.toml", result_values)
    for name in aggregate.CASE_ARTIFACTS - {"input.toml", "result.toml"}:
        (root / name).write_bytes((spec.case_id + name).encode())
    hashes = {name: sha(root / name) for name in aggregate.CASE_ARTIFACTS}
    completion = [
        "schema_version = 1",
        f"case_id = {json.dumps(spec.case_id)}",
        f"ordinal = {spec.ordinal}",
        'status = "finished"',
        "atomic_complete = true",
        f"ber_eligible = {str(eligible).lower()}",
        "[artifact_sha256]",
    ]
    completion.extend(
        f"{json.dumps(name)} = {json.dumps(value)}"
        for name, value in sorted(hashes.items())
    )
    (root / "completion.toml").write_text("\n".join(completion) + "\n")


class AggregateTests(unittest.TestCase):
    def campaign(self, root: Path) -> Path:
        campaign = root / "campaign"
        campaign.mkdir()
        (campaign / "campaign.toml").write_text(
            'schema_version = 1\nattempt_id = "TEST-001"\n'
            '[population]\nhydrophone = 1\n',
            encoding="utf-8",
        )
        return campaign

    def test_case_spec_is_hydrophone_parameterized(self):
        for hydrophone in (1, 2, 3):
            spec = aggregate.spec_from_ordinal(1, hydrophone)
            self.assertIn(f"-h{hydrophone}-", spec.case_id)
            self.assertIn(f"h{hydrophone}", spec.relative_directory.parts)

    def test_registry_generator_authenticates_h2_and_h3(self):
        base = Path(
            "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs"
        )
        for hydrophone in (2, 3):
            scaffold = base / f"rebecca-fast-full-red-h{hydrophone}-curve-001-a1"
            rendered = registry_generator.render_registry(scaffold)
            self.assertIn(f"hydrophone = {hydrophone}", rendered)
            self.assertIn(f"-h{hydrophone}-", rendered)
            self.assertNotIn(f"-h{5 - hydrophone}-", rendered)
            totals = aggregate.REGISTERED_OLD_TOTALS[hydrophone]
            self.assertIn(f"total_errors = {totals['total_errors']}", rendered)
            self.assertIn(
                f"strict_successes = {totals['strict_successes']}", rendered
            )
            self.assertIn(
                f"zero_error_cells = {totals['zero_error_cells']}", rendered
            )
            self.assertIn("CAJODE_simulations-worktrees", rendered)
            self.assertNotIn("JadeJcade-runs/r3-jade", rendered)

    def test_registered_old_totals_are_hydrophone_specific(self):
        self.assertEqual(
            aggregate.REGISTERED_OLD_TOTALS[2],
            {
                "total_errors": 546_477,
                "strict_successes": 4_546,
                "zero_error_cells": 63,
            },
        )
        self.assertEqual(
            aggregate.REGISTERED_OLD_TOTALS[3],
            {
                "total_errors": 417_467,
                "strict_successes": 5_637,
                "zero_error_cells": 89,
            },
        )

    def test_ineligible_returned_payload_is_still_scored(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.campaign(Path(temporary))
            spec = aggregate.spec_from_ordinal(1)
            old = old_case(spec)
            write_case(campaign, spec, old, errors=3, eligible=False)
            with mock.patch.object(
                aggregate, "verify_campaign_provenance", return_value={}
            ):
                report = aggregate.aggregate_campaign(
                    campaign, {spec.case_id: old}, specs=[spec]
                )
            self.assertEqual(report["summary"]["candidate_total_errors"], 3)
            self.assertEqual(report["summary"]["scored_payloads"], 1)
            self.assertEqual(report["summary"]["ineligible_cases"], 1)
            self.assertFalse(
                report["summary"]["gates"]["full_performance_gate_passed"]
            )

    def test_exact_five_percent_cell_boundary(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = self.campaign(Path(temporary))
            specs = [aggregate.spec_from_ordinal(value) for value in range(1, 48)]
            old = {
                spec.case_id: old_case(spec, 100 if spec.ordinal == 1 else 0)
                for spec in specs
            }
            for spec in specs:
                write_case(
                    campaign,
                    spec,
                    old[spec.case_id],
                    errors=105 if spec.ordinal == 1 else 0,
                    eligible=True,
                )
            with mock.patch.object(
                aggregate, "verify_campaign_provenance", return_value={}
            ):
                report = aggregate.aggregate_campaign(
                    campaign, old, specs=specs
                )
            self.assertTrue(report["cells"][0]["five_percent_gate_passed"])
            write_case_root = campaign / specs[0].relative_directory
            # Replace only the synthetic terminal result and its receipt.
            for path in list(write_case_root.iterdir()):
                path.unlink()
            write_case(campaign, specs[0], old[specs[0].case_id], errors=106, eligible=True)
            with mock.patch.object(
                aggregate, "verify_campaign_provenance", return_value={}
            ):
                report = aggregate.aggregate_campaign(
                    campaign, old, specs=specs
                )
            self.assertFalse(report["cells"][0]["five_percent_gate_passed"])

    def test_provenance_verifier_detects_tampering(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = Path(temporary) / "campaign"
            snapshot = campaign / "source-snapshot"
            scaffold = Path(temporary) / "scaffold"
            snapshot.mkdir(parents=True)
            scaffold.mkdir()
            scaffold_manifest = scaffold / "campaign.toml"
            scaffold_manifest.write_text('attempt_id = "S"\n')
            names = (
                "candidate",
                "anchor",
                "screen",
                "campaign_worker",
                "adapter",
                "cases",
                "prepare_campaign",
                "profile_runner",
                "campaign_controller",
                "campaign_aggregate",
            )
            paths = {}
            for name in names:
                path = snapshot / name
                path.write_text(name)
                paths[name] = path
            manifest = {
                "candidate": {"path": str(paths["candidate"]), "sha256": sha(paths["candidate"])},
                "anchor": {"path": str(paths["anchor"]), "sha256": sha(paths["anchor"])},
                "screen": {"path": str(paths["screen"]), "sha256": sha(paths["screen"])},
                "scaffold": {
                    "path": str(scaffold),
                    "campaign_toml_sha256": sha(scaffold_manifest),
                },
                "harness": {},
            }
            for name in names[3:]:
                manifest["harness"][name] = str(paths[name])
                manifest["harness"][name + "_sha256"] = sha(paths[name])
            verified = aggregate.verify_campaign_provenance(campaign, manifest)
            self.assertEqual(len(verified), 11)
            paths["candidate"].write_text("tampered")
            with self.assertRaises(aggregate.IntegrityError):
                aggregate.verify_campaign_provenance(campaign, manifest)


class ControllerTests(unittest.TestCase):
    def test_canonical_chunks_cover_all_cases_without_crossing_capture(self):
        chunks = controller.canonical_chunks()
        self.assertEqual(len(chunks), 48)
        self.assertEqual(chunks[0].label, "ordinal-0001-0188")
        self.assertEqual(chunks[-1].label, "ordinal-8837-9024")
        self.assertEqual(sum(chunk.size for chunk in chunks), 9024)

    def test_worker_command_uses_frozen_paths_and_fixed_schedule(self):
        chunk = controller.canonical_chunks()[0]
        manifest = {
            "attempt_id": "A",
            "candidate": {
                "path": "/frozen/candidate.jl",
                "sha256": "a" * 64,
                "outer_updates": 50,
                "time_limit_seconds": 60.0,
                "bit_kkt_tolerance": 1e-8,
                "bit_max_sweeps": 50,
                "channel_kkt_tolerance": 1e-10,
                "config": {"beta": 0.5, "lambda": 2.0},
            },
        }
        paths = {
            "environment": Path("/frozen/environment"),
            "worker": Path("/frozen/run_campaign_worker.jl"),
            "candidate": Path("/frozen/candidate.jl"),
            "scaffold": Path("/frozen/scaffold"),
        }
        command = controller.worker_command(
            Path("/campaign"), manifest, paths, chunk, 1, 4600
        )
        self.assertEqual(command[0], str(controller.PINNED_JULIA))
        self.assertIn("--project=/frozen/environment", command)
        self.assertIn("/frozen/run_campaign_worker.jl", command)
        self.assertEqual(command.count("--config"), 2)
        self.assertEqual(command[command.index("--rss-limit-mib") + 1], "4600")
        environment = controller.worker_environment()
        self.assertTrue(
            all(environment[name] == "1" for name in controller.THREAD_VARIABLES)
        )
        self.assertEqual(environment["OMP_DYNAMIC"], "FALSE")

    def test_quarantine_preserves_content(self):
        with tempfile.TemporaryDirectory() as temporary:
            campaign = Path(temporary) / "campaign"
            evidence = campaign / "cases" / "partial"
            evidence.mkdir(parents=True)
            (evidence / "trace.bin").write_bytes(b"evidence")
            preserved = controller.quarantine_path(campaign, evidence, "test")
            self.assertFalse(evidence.exists())
            self.assertEqual((preserved / "trace.bin").read_bytes(), b"evidence")
            self.assertTrue((preserved.parents[1] / "quarantine.json").is_file())

    def test_global_lock_is_exclusive(self):
        with tempfile.TemporaryDirectory() as temporary:
            lock = Path(temporary) / "route3.lock"
            with mock.patch.object(controller, "GLOBAL_LOCK", lock):
                first = controller.acquire_global_lock()
                try:
                    with self.assertRaises(controller.ControllerError):
                        controller.acquire_global_lock()
                finally:
                    Path(f"/proc/self/fd/{first}")  # descriptor remains live here
                    import os

                    os.close(first)

    def test_hydrophone_launcher_is_dry_run_first(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "execution-001"
            completed = subprocess.run(
                [
                    sys.executable,
                    str(HARNESS / "hydrophone_launcher.py"),
                    "anchor",
                    "--hydrophone", "2",
                    "--execution-root", str(root),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            record = json.loads(completed.stdout)
            self.assertFalse(record["execute"])
            self.assertEqual(record["hydrophone"], 2)
            self.assertIn("--profile", record["argv"])
            self.assertIn("cases-h2.toml", record["shell_command"])
            self.assertFalse(root.exists())

            run = subprocess.run(
                [
                    sys.executable,
                    str(HARNESS / "hydrophone_launcher.py"),
                    "run",
                    "--hydrophone", "2",
                    "--execution-root", str(root),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            run_record = json.loads(run.stdout)
            threshold = run_record["argv"].index(
                "--second-worker-min-available-mib"
            )
            self.assertEqual(run_record["argv"][threshold + 1], "65536")


if __name__ == "__main__":
    unittest.main()
