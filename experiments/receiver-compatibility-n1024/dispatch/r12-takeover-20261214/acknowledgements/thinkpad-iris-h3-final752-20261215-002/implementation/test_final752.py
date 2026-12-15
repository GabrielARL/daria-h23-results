#!/usr/bin/env python3.11
"""Static and mocked orchestration tests; no receiver work is performed."""
import argparse
from contextlib import contextmanager
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("final752",HERE/"controller_final752.py")
C=importlib.util.module_from_spec(spec);spec.loader.exec_module(C)
class ContractTests(unittest.TestCase):
    def test_exact_population(self):
        self.assertEqual(len(C.ids()),752);self.assertEqual(len(set(C.ids())),752)
        self.assertEqual(C.ids()[0],"p15-snr00-red4-h3-f01")
        self.assertEqual(C.ids()[-1],"p15-snr30-red4-h3-f47")
    def test_reference_exact_population(self):
        self.assertEqual(set(C.tread(C.INPUTS/"reference.toml")["cases"]),set(C.ids()))
    def test_core_files_exact(self):
        for name,digest in C.CORE_SHA.items():self.assertEqual(C.sha(C.RUNNER/name),digest)
    def test_corrected_samples_not_archived_reference(self):
        text=(HERE/"input_bundle_final752.jl").read_text()
        self.assertIn('"historical_reference_equivalence_claimed"=>false',text)
        self.assertIn('"baseline_corrected_reference_available"=>false',text)
        self.assertNotIn('expected["corrected_sha256"]',text)
    def test_loader_requires_p15_red4_h3(self):
        text=(HERE/"input_bundle_final752.jl").read_text()
        self.assertIn('spec.hydrophone==3 && spec.pilot=="p15" && spec.capture==4',text)
        self.assertIn('sha_file(regular(path))==digest',text)
    def test_no_kernel_override(self):
        text=(HERE/"run_final752.jl").read_text()
        for forbidden in ('@eval IA','function decode_variant','function configuration(', 'function validate_raw(',
                          'function first_pilot_gate(', 'function _decode(', 'function campaign('):
            self.assertNotIn(forbidden,text)
    def test_native_exact_gate_remains(self):
        text=(C.RUNNER/"iris_campaign.jl").read_text()
        self.assertIn("isequal(saved.native_raw,saved.optimized_raw)",text)
        self.assertIn('isequal(scratch,scratch_after)',text)
    def test_state_before_score_native(self):
        text=(C.RUNNER/"iris_campaign.jl").read_text()
        self.assertLess(text.index('digest=write_state(state_path,state)'),text.index('score=F.score_word'))
    def test_pre_score_boundary_guard(self):
        text=(HERE/"run_final752.jl").read_text()
        self.assertIn('haskey(G.VERIFIED_STATES,path)',text)
        self.assertIn('isequal(saved.word,word)',text)
        self.assertIn('isequal(read_state(path*".tmp"),state)',text)
    def test_native_parameters_unchanged(self):
        text=(C.RUNNER/"iris_campaign.jl").read_text()
        self.assertIn('"bp_iterations"=>8',text);self.assertIn('raw.likelihood===:legacy',text)
        self.assertIn('raw.decoder_iterations==sum(r.iterations for r in rounds) <=32',text)
    def test_sha_and_symlink_rejection(self):
        with tempfile.TemporaryDirectory() as directory:
            p=Path(directory)/"a";p.write_bytes(b"hello")
            self.assertEqual(C.sha(p),hashlib.sha256(b"hello").hexdigest())
            alias=Path(directory)/"alias";alias.symlink_to(p)
            with self.assertRaises(ValueError):C.sha(alias)
    def test_rss_accept(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/"rss";path.write_text(" Maximum resident set size (kbytes): 1234\n Exit status: 0\n")
            self.assertEqual(C.rss_kib(path),1234)
    def test_rss_reject_failed_process(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/"rss";path.write_text("Maximum resident set size (kbytes): 1234\nExit status: 1\n")
            with self.assertRaises(ValueError):C.rss_kib(path)
    def test_budget_keeps_reserve(self):
        with patch.object(C.shutil,"disk_usage",return_value=SimpleNamespace(free=C.RESERVE+100)):
            with self.assertRaises(ValueError):C.guard_disk(750,5_000_000)
    def test_budget_exact(self):
        with patch.object(C.shutil,"disk_usage",return_value=SimpleNamespace(free=40*1024**3)):
            result=C.guard_disk(750,5_000_000)
            self.assertEqual(result["required_bytes"],C.RESERVE+C.HEADROOM+3_750_000_000)
    def test_source_guard_rejects_scope_before_io(self):
        config=dict(environment={"DARIA_IRIS_NUMERICAL_LOCK": str(C.ROUTE)},schema_version=1,authorization=C.AUTHORIZATION,N=2048,rate="1/2",hydrophone=3,
                    case_start=8273,case_end=9024)
        with self.assertRaisesRegex(ValueError,"interval"):C.source_guard(config)
    def test_worker_command_bounded_native_settings(self):
        config={}
        with patch.object(C,"source_guard"),patch.dict(C.os.environ,{"JULIA_BIN":"/usr/bin/julia","DARIA_IRIS_NUMERICAL_LOCK":str(C.ROUTE)}):
            native=C.load_native(config)
            args=C.native_args(2);cmd=native.worker_command(args)
            self.assertIn(str(HERE/"run_final752.jl"),cmd);self.assertIn("--threads=1",cmd)
            self.assertEqual(cmd[cmd.index("--case-start")+1],"8273")
            self.assertEqual(cmd[cmd.index("--case-end")+1],"9024")
            self.assertEqual(cmd[cmd.index("--max-new-cases")+1],"2")
            self.assertEqual(native.EXPORT_SHA256[3],C.tread(HERE/"runtime-pins.toml")["reference_sha256"])
    def test_no_auto_retry(self):
        text=(HERE/"controller_final752.py").read_text()
        self.assertIn('need(not (CONTROL/"failure.json").exists()',text)
        self.assertIn('need(not OUTPUT.exists()',text)
        self.assertIn('retry_automatic=False',text)
    def test_native_actual_global_lock_independent_of_tmpdir(self):
        class CapturedRoute(Exception): pass
        for temporary_root in ("/tmp","/dev/shm"):
            with self.subTest(TMPDIR=temporary_root),tempfile.TemporaryDirectory() as directory:
                with patch.dict(C.os.environ,{"TMPDIR":temporary_root,"DARIA_IRIS_NUMERICAL_LOCK":str(C.ROUTE)}):
                    native=C.load_native({})
                    native.identity=lambda args:{}
                    observed=[]
                    @contextmanager
                    def capture(path):
                        observed.append(Path(path))
                        if len(observed)==2:raise CapturedRoute()
                        yield 0
                    native.exclusive_lock=capture
                    args=SimpleNamespace(output=Path(directory)/"output",max_new_cases=2)
                    with self.assertRaises(CapturedRoute):native.run(args)
                    self.assertEqual(observed[1],C.ROUTE)
                    self.assertEqual(observed[1].resolve(),C.ROUTE.resolve())
    def test_native_rejects_missing_explicit_lock(self):
        with patch.dict(C.os.environ,{"TMPDIR":"/dev/shm"},clear=True):
            with self.assertRaisesRegex(ValueError,"Actual native"):C.load_native({})
    def test_native_rejects_wrong_explicit_lock(self):
        with patch.dict(C.os.environ,{"DARIA_IRIS_NUMERICAL_LOCK":"/dev/shm/jadejcade-r3-exclusive.lock"}):
            with self.assertRaisesRegex(ValueError,"Actual native"):C.load_native({})
    def test_native_rejects_lock_drift_before_execution(self):
        with patch.dict(C.os.environ,{"DARIA_IRIS_NUMERICAL_LOCK":str(C.ROUTE)}):
            native=C.load_native({})
            C.os.environ["DARIA_IRIS_NUMERICAL_LOCK"]="/dev/shm/wrong.lock"
            with self.assertRaisesRegex(ValueError,"drifted"):native.run(None)
    def test_config_rejects_missing_explicit_route(self):
        with self.assertRaisesRegex(ValueError,"Explicit configured"):C.source_guard({"environment":{}})
    def test_two_phase_flow_mocked(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);control=root/"control";output=root/"output"
            (root/"registration.json").write_text("{}");(root/"prefix-preservation.json").write_text("{}")
            phases=[];native=SimpleNamespace(run=lambda args:phases.append(args.max_new_cases))
            audit=dict(largest_retained_state_bytes=2_000_000,status="passed")
            with patch.multiple(C,HERE=root,CONTROL=control,OUTPUT=output),patch.object(C,"source_guard"), \
                 patch.object(C,"route_free",return_value=True),patch.object(C,"load_native",return_value=native), \
                 patch.object(C,"native_args",side_effect=lambda n:SimpleNamespace(max_new_cases=n)), \
                 patch.object(C,"extra_audit",return_value=audit.copy()),patch.object(C,"rss_kib",return_value=100_000):
                C.run(dict(environment={},_sha="a"*64))
            self.assertEqual(phases,[2,0])
            self.assertEqual(json.loads((control/"terminal.json").read_text())["combined_h3_cases"],9024)
            self.assertFalse((control/"failure.json").exists())
    def test_preflight_failure_stops_production(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);control=root/"control";output=root/"output"
            (root/"registration.json").write_text("{}");(root/"prefix-preservation.json").write_text("{}")
            phases=[]
            def fail(args):
                phases.append(args.max_new_cases);raise ValueError("simulated failure")
            native=SimpleNamespace(run=fail)
            with patch.multiple(C,HERE=root,CONTROL=control,OUTPUT=output),patch.object(C,"source_guard"), \
                 patch.object(C,"route_free",return_value=True),patch.object(C,"load_native",return_value=native), \
                 patch.object(C,"native_args",side_effect=lambda n:SimpleNamespace(max_new_cases=n)):
                with self.assertRaisesRegex(ValueError,"simulated"):C.run(dict(environment={},_sha="a"*64))
            self.assertEqual(phases,[2]);self.assertTrue((control/"failure.json").exists())
            self.assertFalse((control/"production-launch.json").exists())
if __name__=="__main__":unittest.main()

