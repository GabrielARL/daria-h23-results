"""Metadata/serialization tests only: no Julia, receiver, or input generation."""
import copy
import ast
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

SPEC = importlib.util.spec_from_file_location("acer_verify_handoff", Path(__file__).with_name("verify_handoff.py"))
V = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(V)


def documents():
    ids = [case[0] for case in V.population()]
    meta = dict(N=2048, rate="1/4", code_n=12240, code_k=3060, frame_ofdm_symbols=3,
                hydrophone=1, population_complete=True, population_cases=9024,
                cases=9024, case_indices=list(range(1, 9025)), case_ids=ids,
                provenance_sha256="a" * 64)
    done = dict(status="complete", production_receiver_solves=0, julia_version="1.12.6",
                metadata=meta, cases=dict.fromkeys(ids, "c" * 64), reference_sha256="b" * 64)
    reference = dict(metadata=copy.deepcopy(meta), cases=dict.fromkeys(ids, {}))
    prov = dict(N=2048, rate="1/4", hydrophone=1, case_indices=meta["case_indices"].copy(),
                producer_hostname=V.PRODUCER, runtime_revision=V.RUNTIME,
                configs=V.CONFIG.copy(), captures=V.CAPTURES.copy(), graph_sha256=V.GRAPH,
                receiver_solves=0, offline=True,
                execution=dict(julia_threads=1, gc_threads=1, blas_threads=1,
                               fftw_threads=1, compiled_modules=False, julia_sha256="d" * 64))
    return done, prov, reference


def receipt(index=1505):
    case, p, c, s, f = V.population()[index - 1]
    identity = dict(case_id=case, configuration=f"n2048-{p}", configuration_sha256=V.CONFIG[p],
                    graph_sha256=V.GRAPH, capture_sha256=V.CAPTURES[c - 1], payload_bits=V.PAYLOAD[p],
                    payload_seed=4 + 100000 * c + f, noise_seed=4 + 10000000 + 100000 * c + 1000 + f,
                    snapshot=100 + f)
    arrays = {}
    for number, name in enumerate(V.FIVE):
        value = f"{number + 1:064x}"
        n = V.PAYLOAD[p] if name == "payload" else (9600 if name == "transmitted" else 4)
        identity[name + "_sha256"] = value
        arrays[name] = dict(path=f"objects/{value}.bin", sha256=value, elements=n,
                            bytes=n * (1 if name == "payload" else 16), shape=[n],
                            dtype="UInt8" if name == "payload" else "ComplexF64",
                            endianness="little", storage_order="column-major")
    return dict(case_id=case, population_case_index=index, N=2048, rate="1/4", hydrophone=1,
                pilot=p, capture=c, snr_db=s, frame=f, canonical_identity=identity, arrays=arrays,
                provenance_sha256="a" * 64, no_receiver_solve=True, sample_rate_hz=9600)


class MetadataTests(unittest.TestCase):
    def test_complete_quarter_metadata(self):
        V.check_metadata(*documents(), "a" * 64, "b" * 64)

    def test_actual_producer_provenance_constructor_matches_intake_schema(self):
        # Evaluate only the current producer's metadata expression with synthetic
        # values. Importing/running its generator or Julia is deliberately avoided.
        producer = Path(__file__).resolve().parents[2] / "preparation-20261217-001/r14_inputs.py"
        tree = ast.parse(producer.read_text(encoding="utf-8"))
        constructors = [node.value for node in ast.walk(tree) if isinstance(node, ast.Assign)
                        and any(isinstance(t, ast.Name) and t.id == "provenance" for t in node.targets)]
        self.assertEqual(len(constructors), 1)
        done, _, reference = documents()
        prep = dict(source_commit="d" * 40, sources={}, project="C:/project",
                    source_inventory_sha256="e" * 64, exporter="C:/export_inputs.jl")
        runtime = SimpleNamespace(REVISION=V.RUNTIME, RUNTIME_MANIFEST_SHA=V.RUNTIME_MANIFEST,
                                  CONFIG=V.CONFIG, CAPTURE=V.CAPTURES, GRAPH=V.GRAPH,
                                  sha=lambda path: "f" * 64)
        values = dict(V=runtime, Path=Path, args=SimpleNamespace(mode="full", hydrophone=1,
                      preparation_sha256="a" * 64, sample_verification_sha256="b" * 64,
                      lock="C:/numerical.lock"), host=V.PRODUCER, prep=prep,
                      indices=list(range(1, 9025)), julia=Path("C:/julia"), depot=Path("C:/depot"),
                      MAX_RSS=3500 * 1024**2, RESERVE=10 * 1024**3,
                      TEMP_RESERVE=256 * 1024**2, full_budget=5 * 1024**3)
        expression = ast.Expression(constructors[0])
        provenance = eval(compile(expression, str(producer), "eval"), {"dict": dict}, values)
        V.check_metadata(done, provenance, reference, "a" * 64, "b" * 64)
        self.assertEqual(provenance["producer_commit"], provenance["source_commit"])
        self.assertEqual(provenance["source_inventory_sha256"], prep["source_inventory_sha256"])
        self.assertEqual(provenance["execution"]["julia_threads"], provenance["execution"]["threads"])

    def test_rate_and_code_dimension_relabel_refused(self):
        for key, value in (("rate", "1/2"), ("code_k", 6120), ("N", 1024), ("hydrophone", 3)):
            done, prov, reference = documents()
            done["metadata"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                V.check_metadata(done, prov, reference, "a" * 64, "b" * 64)

    def test_missing_or_noncanonical_full_population_refused(self):
        for action in (lambda d, p, r: d["metadata"]["case_indices"].pop(),
                       lambda d, p, r: d["cases"].pop(next(iter(d["cases"]))),
                       lambda d, p, r: r["cases"].update(foreign={}),
                       lambda d, p, r: d["metadata"]["case_ids"].reverse()):
            done, prov, reference = documents()
            action(done, prov, reference)
            with self.assertRaises(ValueError):
                V.check_metadata(done, prov, reference, "a" * 64, "b" * 64)

    def test_unapproved_host_runtime_graph_config_or_threads_refused(self):
        for action in (lambda p: p.update(producer_hostname="Acer"),
                       lambda p: p.update(runtime_revision="f" * 40),
                       lambda p: p.update(graph_sha256="f" * 64),
                       lambda p: p["configs"].update(p025="f" * 64),
                       lambda p: p["execution"].update(blas_threads=2),
                       lambda p: p.update(receiver_solves=1)):
            done, prov, reference = documents()
            action(prov)
            with self.assertRaises(ValueError):
                V.check_metadata(done, prov, reference, "a" * 64, "b" * 64)

    def test_boolean_integer_aliases_refused(self):
        for action in (lambda d, p, r: p.update(hydrophone=True),
                       lambda d, p, r: d["metadata"].update(hydrophone=True),
                       lambda d, p, r: d["metadata"]["case_indices"].__setitem__(0, True),
                       lambda d, p, r: p["execution"].update(julia_threads=True),
                       lambda d, p, r: d.update(production_receiver_solves=False)):
            done, prov, reference = documents()
            action(done, prov, reference)
            with self.assertRaises(ValueError):
                V.check_metadata(done, prov, reference, "a" * 64, "b" * 64)

    def test_acer_is_disjoint_red3_red4_union_not_a_contiguous_half(self):
        pop = V.population()
        assigned = [i for i in range(1, 9025) if V.selected(i)]
        self.assertEqual(len(assigned), 4512)
        self.assertTrue(all(pop[i - 1][2] in (3, 4) for i in assigned))
        self.assertEqual(assigned[0], 1505)
        self.assertFalse(V.selected(4512))
        self.assertTrue(V.selected(4513))
        self.assertEqual(assigned[-1], 9024)

    def test_receipt_binding_and_five_descriptors(self):
        row = receipt()
        V.check_receipt(row, V.population()[1504], 1505, row["canonical_identity"], "a" * 64)
        for action in (lambda r: r.update(rate="1/2"),
                       lambda r: r.update(population_case_index=4513),
                       lambda r: r["canonical_identity"].update(noise_seed=3),
                       lambda r: r["canonical_identity"].update(graph_sha256="f" * 64),
                       lambda r: r["arrays"]["payload"].update(elements=1),
                       lambda r: r["arrays"]["noise"].update(path="../outside"),
                       lambda r: r["arrays"]["received"].update(endianness="big"),
                       lambda r: r.update(hydrophone=True),
                       lambda r: r["arrays"]["transmitted"].update(elements=1, bytes=16, shape=[1]),
                       lambda r: r["arrays"]["noise"].update(bytes=True)):
            bad = copy.deepcopy(row)
            action(bad)
            with self.assertRaises(ValueError):
                V.check_receipt(bad, V.population()[1504], 1505, bad["canonical_identity"], "a" * 64)

    def test_exporter_float_sample_rate_is_supported_but_boolean_is_not(self):
        # export_inputs.jl stores context.settings.fs, a Float64 from the frozen
        # configuration reader; TOML therefore preserves 9600.0 rather than Int.
        row = receipt()
        row["sample_rate_hz"] = 9600.0
        V.check_receipt(row, V.population()[1504], 1505, row["canonical_identity"], "a" * 64)
        for value in (True, float("nan"), float("inf"), 48000, "9600"):
            row["sample_rate_hz"] = value
            with self.subTest(value=value), self.assertRaises(ValueError):
                V.check_receipt(row, V.population()[1504], 1505, row["canonical_identity"], "a" * 64)

    def test_external_manifest_pin_is_checked_before_parsing(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "completion.toml"
            path.write_text("not valid toml", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "External completion"):
                V.verify_handoff(temporary, temporary, completion_sha256="a" * 64,
                    provenance_sha256="b" * 64, reference_sha256="c" * 64,
                    preparation_sha256="a" * 64,
                    source_commit="d" * 40, source_inventory_sha256="e" * 64, exporter_sha256="f" * 64)

    def test_source_commit_inventory_exporter_and_runtime_manifest_are_bound(self):
        sources = {"parent/experiments/x/sources/runtime/manifest.json": dict(path="C:/manifest.json", sha256=V.RUNTIME_MANIFEST),
                   V.EXPORTER_KEY: dict(path="C:/export_inputs.jl", sha256="e" * 64),
                   "parent/experiments/x/inputs/export_inputs.jl": dict(path="C:/old.jl", sha256="f" * 64)}
        sources.update({f"configs/{p}.toml": dict(path=f"C:/{p}.toml", sha256=value)
                        for p, value in V.CONFIG.items()})
        manifest = dict(revision=V.RUNTIME, files=[dict(path=f"cache/core/file{i}.jl", sha256="c" * 64)
                                                 for i in range(196)])
        sources.update({f"runtime/core/file{i}.jl": dict(path=f"C:/file{i}.jl", sha256="c" * 64)
                        for i in range(196)})
        prov = dict(producer_commit="d" * 40, source_commit="d" * 40, sources=sources,
                    source_inventory_sha256=V.inventory_sha(sources), preparation_sha256="a" * 64,
                    runtime_source_manifest_sha256=V.RUNTIME_MANIFEST, mode="full", exporter_sha256="e" * 64)
        preparation = dict(source_commit="d" * 40, sources=sources,
                    source_inventory_sha256=V.inventory_sha(sources), kind="r14_input_preparation_only",
                    runtime_revision=V.RUNTIME, runtime_source_manifest_sha256=V.RUNTIME_MANIFEST,
                    N=2048, rate="1/4", code_n=12240, code_k=3060, frame_ofdm_symbols=3,
                    configs=V.CONFIG, graph_sha256=V.GRAPH, captures=V.CAPTURES,
                    receiver_runs_started=0, execution_confirmed=False, automatic_launch_authorized=False)
        done = dict(exporter_sha256="e" * 64)
        with mock.patch.object(V, "regular", side_effect=lambda root, name: Path(name)), \
             mock.patch.object(V, "sha", side_effect=lambda path: Path(path).name), \
             mock.patch.object(V, "load_json", return_value=manifest):
            self.assertEqual(V.check_sources("unused", done, prov, preparation, "a" * 64, "d" * 40,
                                              V.inventory_sha(sources), "e" * 64), (202, 7))
            for commit, inventory, exporter in (("a" * 40, V.inventory_sha(sources), "e" * 64),
                                                 ("d" * 40, "a" * 64, "e" * 64),
                                                 ("d" * 40, V.inventory_sha(sources), "a" * 64)):
                with self.assertRaises(ValueError):
                    V.check_sources("unused", done, prov, preparation, "a" * 64, commit, inventory, exporter)
            bad = copy.deepcopy(prov)
            bad["sources"]["parent/experiments/x/sources/runtime/manifest.json"]["sha256"] = "a" * 64
            with self.assertRaises(ValueError):
                V.check_sources("unused", done, bad, preparation, "a" * 64, "d" * 40, V.inventory_sha(bad["sources"]), "e" * 64)
            for field, value in (("preparation_sha256", "b" * 64), ("source_commit", "f" * 40)):
                bad = copy.deepcopy(prov)
                bad[field] = value
                with self.assertRaises(ValueError):
                    V.check_sources("unused", done, bad, preparation, "a" * 64, "d" * 40, V.inventory_sha(sources), "e" * 64)
            bad_sources = copy.deepcopy(sources)
            bad_sources.pop("runtime/core/file195.jl")
            with self.assertRaisesRegex(ValueError, "runtime source closure"):
                V.check_runtime_manifest("unused", bad_sources, dict(sha256=V.RUNTIME_MANIFEST))
            bad_sources = copy.deepcopy(sources)
            bad_sources["runtime/core/file195.jl"]["sha256"] = "a" * 64
            with self.assertRaisesRegex(ValueError, "Runtime source bytes"):
                V.check_runtime_manifest("unused", bad_sources, dict(sha256=V.RUNTIME_MANIFEST))

    def test_unsafe_digest_refused(self):
        for value in ("../escape", "A" * 64, "a" * 63, None):
            with self.assertRaises(ValueError):
                V.digest(value)


class FileTests(unittest.TestCase):
    def test_symlink_traversal_and_extra_objects_refused(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "objects").mkdir()
            target = root / "objects" / ("a" * 64 + ".bin")
            target.write_bytes(b"x")
            V.check_object_inventory(root, {"a" * 64})
            (root / "objects" / "download.tmp").write_bytes(b"unfinished")
            with self.assertRaises(ValueError):
                V.check_object_inventory(root, {"a" * 64})
            (root / "alias").symlink_to(target)
            with self.assertRaises(ValueError):
                V.regular(root, "alias")
            with self.assertRaises(ValueError):
                V.regular(root, "../outside")

    def test_report_is_exclusively_created_and_does_not_change_queue(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            queue = root / "queue.json"
            queue.write_bytes(b'{"ready":false}')
            report = root / "intake.json"
            V.write_report(report, {"status": "passed", "scope": "intake_only"})
            self.assertEqual(json.loads(report.read_text())["scope"], "intake_only")
            with self.assertRaises(FileExistsError):
                V.write_report(report, {"overwritten": True})
            self.assertEqual(queue.read_bytes(), b'{"ready":false}')


class ArrayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            import numpy as np
        except ImportError:
            raise unittest.SkipTest("Physical object tests require installed NumPy")
        cls.np = np

    def arrays(self, root, *, bad_payload=False, bad_sum=False, nonfinite=False):
        np = self.np
        clean = np.array([1 + 2j, 2 - 1j], dtype="<c16")
        noise = np.array([0.25 - 0.5j, -0.125 + 0.25j], dtype="<c16")
        received = clean + noise
        if bad_sum:
            received[0] += 0.1
        if nonfinite:
            received[0] = complex(float("inf"), 0)
        values = dict(payload=np.array([0, 2 if bad_payload else 1], dtype="u1"),
                      transmitted=clean, replayed=clean, noise=noise, received=received)
        row = dict(pilot="p025", capture=3, frame=1, snr_db=0, arrays={},
                   reference_power=float(np.mean(np.abs(clean) ** 2)),
                   noise_power=float(np.mean(np.abs(clean) ** 2)))
        for name, values in values.items():
            data = values.tobytes()
            value = hashlib.sha256(data).hexdigest()
            path = root / "objects" / f"{value}.bin"
            path.write_bytes(data)
            row["arrays"][name] = dict(path=f"objects/{value}.bin", sha256=value,
                                       elements=len(values), bytes=len(data))
        return row

    def test_physical_hash_finite_bits_and_recorded_sum(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "objects").mkdir()
            row = self.arrays(root)
            checked = set()
            count = V.check_arrays(root, row, checked, {})
            self.assertEqual(count, sum((root / "objects" / f"{value}.bin").stat().st_size for value in checked))
            self.assertEqual(len(checked), 4)  # Transmitted and replayed intentionally deduplicate.
            path = root / row["arrays"]["noise"]["path"]
            path.write_bytes(b"\0" * path.stat().st_size)
            with self.assertRaisesRegex(ValueError, "SHA"):
                V.check_arrays(root, row, set(), {})

    def test_invalid_bits_nonfinite_and_waveform_mismatch_refused(self):
        for flags in (dict(bad_payload=True), dict(bad_sum=True), dict(nonfinite=True)):
            with self.subTest(flags=flags), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                (root / "objects").mkdir()
                row = self.arrays(root, **flags)
                with self.assertRaises(ValueError):
                    V.check_arrays(root, row, set(), {})


if __name__ == "__main__":
    unittest.main()
