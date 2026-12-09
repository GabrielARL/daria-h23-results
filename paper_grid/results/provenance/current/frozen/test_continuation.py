import copy
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import tomllib
import unittest
from unittest.mock import patch
from types import SimpleNamespace

from benchmark import SOURCE_COMMIT, RUNNER_SHA, digest, write_json
from continuation import bundle_worker, freeze_prior, load_prior_cases, merge_cases, published_workers, resolve_case
from grid_common import ROOT, validate_row
from grid_controller import batches, compare_gate_row, deploy, make_status, validate_memory_report
from prepare import CONFIGURATIONS
from publish_grid import build, complete_snapshot
from verify_grid import verify


def sample_row():
    path = ROOT / "evidence/benchmark-002/cases/n1024-r05-p15-red1-h2/f1_s18/completion.toml"
    row = tomllib.loads(path.read_text())
    row.update(status="complete", origin="new", source_commit=SOURCE_COMMIT,
               source_runner_sha256=RUNNER_SHA,
               configuration_sha256=CONFIGURATIONS[row["configuration"]][3], worker_sha256="a"*64)
    return row, path.with_name("trace.json")


def write_toml(path, row):
    path.write_text("".join(key + " = " + json.dumps(value) + "\n" for key, value in row.items()))


def prior_fixture(base, native=False):
    prior = base / "execution-001"
    (prior / "frozen").mkdir(parents=True)
    (prior / "frozen/grid_worker.jl").write_text("# original worker\n")
    worker = digest(prior / "frozen/grid_worker.jl")
    write_json(prior / "deployment.json", dict(source_commit=SOURCE_COMMIT, files={"grid_worker.jl":worker}))
    write_json(prior / "gate.json", dict(status="passed", cases=18, worker_sha256=worker))
    row, trace = sample_row()
    row["worker_sha256"] = worker
    directory = prior / "cases" / row["curve_id"] / "f1_s18"
    directory.mkdir(parents=True)
    if native:
        write_toml(directory / "completion.toml", row)
    else:
        write_json(directory / "completion.json", row)
    shutil.copyfile(trace, directory / "trace.json")
    # Uncommitted directory survives and never counts as a completed case.
    (directory.parent / "f1_s20").mkdir()
    root = base / "execution-002"
    evidence = root / "frozen/prior_runs/1"
    freeze_prior(prior, evidence)
    config = dict(prior_runs=[dict(root=str(prior), evidence="prior_runs/1")])
    return prior, root, config, row, directory


class ContinuationTests(unittest.TestCase):
    def test_gate_compares_real_benchmark_without_benchmark_only_metadata(self):
        path = ROOT / "evidence/benchmark-002/cases/n1024-r05-p15-red1-h2/f1_s18/completion.toml"
        reference = tomllib.loads(path.read_text())
        self.assertIn("historical_anchor_verified",reference)
        self.assertIn("warmup",reference)
        production = {key:value for key,value in reference.items()
                      if key not in {"historical_anchor_verified","warmup"}}
        production.update(worker_sha256="candidate",memory_overlay_sha256="overlay",decode_seconds=999)
        compare_gate_row(reference,production)
        for field in ("trace_sha256","received_sha256","bit_errors","payload_ber","numerical_status"):
            for action in ("missing","changed"):
                changed = copy.deepcopy(production)
                if action == "missing":
                    changed.pop(field)
                else:
                    changed[field] = "different"
                with self.subTest(field=field,action=action), self.assertRaisesRegex(ValueError,field):
                    compare_gate_row(reference,changed)

    def test_memory_report_pins_exact_candidate_and_scientific_comparison(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp)
            (source / "grid_worker.jl").write_text("# candidate worker\n")
            (source / "memory_overlay.jl").write_text("# candidate overlay\n")
            good = dict(status="passed", cases=18, full_trace_byte_identity=True,
                        exact_scientific_receipts=True, provenance=dict(candidate=dict(
                            worker_sha256=digest(source / "grid_worker.jl"),
                            memory_overlay_sha256=[digest(source / "memory_overlay.jl")],
                            source=dict(commit=SOURCE_COMMIT))))
            validate_memory_report(json.dumps(good),source)
            for field, value in (("status","failed"), ("cases",17), ("full_trace_byte_identity",False),
                                 ("exact_scientific_receipts",False)):
                changed = copy.deepcopy(good)
                changed[field] = value
                with self.subTest(field=field), self.assertRaises(ValueError):
                    validate_memory_report(json.dumps(changed),source)
            for field, value in (("worker_sha256","a"*64), ("memory_overlay_sha256",[]),
                                 ("memory_overlay_sha256",["b"*64]),
                                 ("memory_overlay_sha256",good["provenance"]["candidate"]["memory_overlay_sha256"]*2),
                                 ("source",dict(commit="wrong"))):
                changed = copy.deepcopy(good)
                changed["provenance"]["candidate"][field] = value
                with self.subTest(field=field,value=value), self.assertRaises(ValueError):
                    validate_memory_report(json.dumps(changed),source)

    def test_deploy_requires_valid_memory_report_before_creating_root_and_freezes_exact_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            source = base / "implementation"
            (source / "plan").mkdir(parents=True)
            (source / "grid_worker.jl").write_text("# candidate worker\n")
            (source / "memory_overlay.jl").write_text("# candidate overlay\n")
            write_json(source / "experiment.json", {})
            warm = base / "warm"
            warm.mkdir()
            write_json(warm / "report.json", dict(status="passed", cases=18))
            imports = base / "imports"
            imports.mkdir()
            write_json(imports / "imports.json",dict(source_commit=SOURCE_COMMIT,imported_cases=3760))
            args = SimpleNamespace(root=base / "execution-002",warm_output=warm,imports=imports,
                source=source,data_root=base,julia=base,historical_run=base,publish_repo=base,prior_run=[],
                memory_report=None)
            with patch("grid_controller.ROOT",source):
                with self.assertRaisesRegex(ValueError,"--memory-report"):
                    deploy(args)
                self.assertFalse(args.root.exists())
                report = dict(status="passed",cases=18,full_trace_byte_identity=True,
                    exact_scientific_receipts=True,provenance=dict(candidate=dict(
                        worker_sha256="stale",memory_overlay_sha256=[digest(source / "memory_overlay.jl")],
                        source=dict(commit=SOURCE_COMMIT))))
                args.memory_report = base / "comparison.json"
                write_json(args.memory_report, report)
                with self.assertRaisesRegex(ValueError,"candidate worker"):
                    deploy(args)
                self.assertFalse(args.root.exists())
                report["provenance"]["candidate"]["worker_sha256"] = digest(source / "grid_worker.jl")
                write_json(args.memory_report,report)
                with patch("grid_controller.subprocess.check_output",return_value="archive-commit\n"):
                    deploy(args)
            frozen_report = args.root / "frozen/memory_validation.json"
            self.assertEqual(frozen_report.read_bytes(),args.memory_report.read_bytes())
            manifest = json.loads((args.root / "deployment.json").read_text())
            self.assertEqual(manifest["files"]["memory_validation.json"],digest(args.memory_report))

    def test_source_bundle_requires_gate_for_exact_overlay(self):
        with tempfile.TemporaryDirectory() as tmp:
            prior, _, _, _, _ = prior_fixture(Path(tmp))
            overlay = prior / "frozen/memory_overlay.jl"
            overlay.write_text("# changed allocation implementation\n")
            manifest = json.loads((prior / "deployment.json").read_text())
            manifest["files"]["memory_overlay.jl"] = digest(overlay)
            write_json(prior / "deployment.json", manifest)
            with self.assertRaises(ValueError):
                bundle_worker(prior)
            gate = json.loads((prior / "gate.json").read_text())
            gate["memory_overlay_sha256"] = digest(overlay)
            write_json(prior / "gate.json", gate)
            self.assertEqual(bundle_worker(prior)[1], digest(overlay))

    def test_prior_receipts_remain_new_and_partial_cases_are_skipped(self):
        with tempfile.TemporaryDirectory() as tmp:
            prior, root, config, row, directory = prior_fixture(Path(tmp))
            done = load_prior_cases(root, config)
            self.assertEqual(len(done), 1)
            self.assertEqual(next(iter(done.values()))["origin"], "new")
            self.assertTrue((directory.parent / "f1_s20").is_dir())
            pending = {(job["curve_id"], frame, snr) for job in batches(done) for frame,snr in job["cases"]}
            self.assertEqual(len(pending), 81215)
            self.assertFalse(pending & done.keys())

    def test_prior_tamper_and_population_changes_fail(self):
        for target in ("receipt", "trace", "worker", "gate", "extra"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as tmp:
                prior, root, config, row, directory = prior_fixture(Path(tmp))
                if target == "receipt":
                    changed = dict(row, decode_seconds=999)
                    write_json(directory / "completion.json", changed)
                elif target == "trace":
                    (directory / "trace.json").write_text("{}")
                elif target == "worker":
                    (prior / "frozen/grid_worker.jl").write_text("changed")
                elif target == "gate":
                    write_json(prior / "gate.json", {"status":"failed"})
                else:
                    write_json(directory.parent / "f1_s20/completion.json", row)
                with self.assertRaises(ValueError):
                    load_prior_cases(root, config)

    def test_overlaps_fail_even_if_receipts_identical(self):
        row, _ = sample_row()
        key = (row["curve_id"], row["frame"], int(row["snr_db"]))
        with self.assertRaises(ValueError):
            merge_cases({key:row}, {key:copy.deepcopy(row)})

    def test_overlay_requires_known_worker_and_exact_digest(self):
        row, _ = sample_row()
        old, new, overlay = "a"*64, "b"*64, "c"*64
        registry = {old:"", new:overlay}
        validate_row(row, worker_overlays=registry)
        row["worker_sha256"] = new
        with self.assertRaises(ValueError):
            validate_row(row, worker_overlays=registry)
        row["memory_overlay_sha256"] = overlay
        validate_row(row, worker_overlays=registry)
        row["memory_overlay_sha256"] = "d"*64
        with self.assertRaises(ValueError):
            validate_row(row, worker_overlays=registry)
        row["worker_sha256"] = "e"*64
        with self.assertRaises(ValueError):
            validate_row(row, worker_overlays=registry)
        row["origin"] = "import"
        with self.assertRaises(ValueError):
            validate_row(row, worker_sha=old)

    def test_publisher_filters_partial_curves_and_recounts(self):
        row, _ = sample_row()
        rows = [dict(row, frame=f, snr_db=s) for f in range(1,48) for s in range(0,31,2)]
        rows.append(dict(row, curve_id="another-curve", origin="import"))
        status = make_status(dict(enumerate(rows)), "running", active={"cases":128})
        published, snapshot = complete_snapshot(rows, status)
        self.assertEqual(len(published), 752)
        self.assertEqual((snapshot["completed_cases"], snapshot["local_completed_cases"]), (752,753))
        self.assertEqual((snapshot["imported_cases"], snapshot["new_cases"]), (0,752))
        self.assertEqual(snapshot["ber_eligible_cases"],752)
        self.assertIsNone(snapshot["active"])
        self.assertEqual(status["completed_cases"],753)
        with self.assertRaises(ValueError):
            complete_snapshot(rows+[rows[0]], dict(status, completed_cases=754))

    def test_mixed_worker_curve_publishes_and_verifies_with_pinned_prior(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            prior, root, config, old_row, _ = prior_fixture(base, native=True)
            for name, text in (("grid_worker.jl", "# optimized worker\n"),
                               ("memory_overlay.jl", "# separately pinned overlay\n")):
                (root / "frozen" / name).write_text(text)
            files = {str(p.relative_to(root / "frozen")):digest(p)
                     for p in (root / "frozen").rglob("*") if p.is_file()}
            worker, overlay = files["grid_worker.jl"], files["memory_overlay.jl"]
            write_json(root / "deployment.json", dict(source_commit=SOURCE_COMMIT, files=files))
            write_json(root / "gate.json", dict(status="passed", cases=18, worker_sha256=worker,
                                                memory_overlay_sha256=overlay))
            rows = [old_row]
            for frame in range(1,48):
                for snr in range(0,31,2):
                    if (frame,snr) == (1,18):
                        continue
                    directory = root / "cases" / old_row["curve_id"] / f"f{frame}_s{snr}"
                    directory.mkdir(parents=True)
                    (directory / "trace.json").write_text("{}")
                    row = dict(old_row, frame=frame, snr_db=snr, worker_sha256=worker,
                               memory_overlay_sha256=overlay, payload_seed=4+100000+frame,
                               noise_seed=4+10000000+100000+2000+frame,
                               trace_sha256=hashlib.sha256(b"{}").hexdigest())
                    write_toml(directory / "completion.toml",row)
                    rows.append(row)
            rows.append(dict(old_row, curve_id="unfinished-curve"))
            imports = base / "imports"
            (imports / "original_receipts").mkdir(parents=True)
            write_json(imports / "imports.json",dict(imported_cases=0))
            config.update(imports=str(imports),plot_python="unused")
            write_json(root / "execution.json",config)
            write_json(root / "records.json",rows)
            write_json(root / "status.json",make_status(dict(enumerate(rows)),"running"))
            repo = base / "publication"
            with patch("publish_grid.subprocess.run"):
                self.assertEqual(build(root,repo),752)
            output = repo / "paper_grid/results"
            verify(output)
            registered = published_workers(output)
            self.assertEqual(registered,{old_row["worker_sha256"]:"",worker:overlay})
            self.assertEqual(json.loads((output / "status.json").read_text())["local_completed_cases"],753)


if __name__ == "__main__":
    unittest.main()
