#!/usr/bin/env python3
"""Non-numerical contract regression tests for the bounded H2 IRIS adapter."""
from pathlib import Path
import re
import unittest

SOURCE=Path(__file__).with_name("iris_worker.jl").read_text()

class WorkerContract(unittest.TestCase):
    def test_fixed_scientific_lineage(self):
        self.assertIn('4605e5f283b317c1ab4cb9000f0466257a290995',SOURCE)
        self.assertIn('90c20bf88cf936c3ff9168ace902746749b3cb2a3512fe36489a37a853d2b583',SOURCE)
        self.assertIn('include(joinpath(RUNNER,"iris_campaign.jl"))',SOURCE)
        self.assertNotIn('include_string',SOURCE)
        self.assertNotIn('@eval',SOURCE)

    def test_bounded_population_and_preflight_reuse(self):
        self.assertIn('const FIRST=8273',SOURCE)
        self.assertIn('const LAST=9024',SOURCE)
        self.assertIn('const PREFLIGHT=[8273,8274]',SOURCE)
        self.assertIn('indices==PREFLIGHT',SOURCE)
        self.assertIn('all(i->i>last(PREFLIGHT),indices)',SOURCE)
        self.assertIn('Refusing to recompute or overwrite retained case',SOURCE)
        campaign=SOURCE[SOURCE.index('if mode=="campaign"'):SOURCE.index('cache=Dict{Symbol,Any}()')]
        self.assertIn('native_required=true',campaign)

    def test_native_gate_uses_original_implementations(self):
        for text in ('optimized=false','optimized=true','native.raw_result','actual.raw_result',
                     'native_bp_scratch=native_scratch','optimized_bp_scratch=optimized_scratch',
                     'isequal(gate.native_raw,gate.optimized_raw)','isequal(gate.native_word,gate.optimized_word)',
                     'isequal(gate.native_payload,gate.optimized_payload)',
                     'isequal(gate.native_bp_scratch,gate.optimized_bp_scratch)'):
            self.assertIn(text,SOURCE)
        for forbidden in ('bp_iterations=','channel_steps=','feedback_updates=','posterior_clip='):
            self.assertNotIn(forbidden,SOURCE)
        self.assertIn('C.configuration(context)',SOURCE)
        self.assertIn('C.validate_raw(actual.raw_result)',SOURCE)

    def test_full_state_before_truth_scoring(self):
        run=SOURCE[SOURCE.index('function run_cases'):SOURCE.index('function main(args)')]
        self.assertLess(run.index('persist_state(state_path,state)'),run.index('F.score_word('))
        self.assertEqual(SOURCE.count('F.score_word('),1)
        for field in ('raw=C.portable(actual.raw_result)','word=copy(actual.word)',
                      'payload=copy(actual.payload)','input_identity=copy(fixture.identity)',
                      'configuration,','native_gate)'):
            self.assertIn(field,run)
        self.assertIn('isequal(restored,state)',SOURCE)
        self.assertIn('C.read_state(path)',SOURCE)
        self.assertIn('Scientific state fsync failed',SOURCE)

    def test_exact_inputs_and_historical_flags(self):
        self.assertIn('const B=CanonicalH2Inputs',SOURCE)
        self.assertIn('const CompatibleN1024Fixtures=F',SOURCE)
        self.assertIn('B.materialize(runtime,id,run["input_root"],reference.cases[id])',SOURCE)
        self.assertIn('C.validate_identity(fixture.identity,reference.cases[id])',SOURCE)
        self.assertNotIn('EXPORT_SHA256',SOURCE)
        for field in ('input_origin','newly_registered_case','recovered_preexisting_identity'):
            self.assertIn('fixture.identity["'+field+'"]',SOURCE)
        self.assertNotIn('authenticated_fixture(',SOURCE)
        self.assertNotIn('reconstruct_rate12(',SOURCE)
        self.assertNotIn('rand(',SOURCE)

    def test_actual_controller_lock_owner(self):
        for text in ('DARIA_IRIS_NUMERICAL_LOCK','DARIA_NUMERICAL_LOCK_FD','DARIA_CONTROLLER_PID',
                     'stat("/proc/$owner/fd/$fd")','eachline("/proc/locks")',
                     'fields[5]==string(owner)','owner!=getpid()',
                     'ccall(:flock,Cint,(Cint,Cint),fd,2|4)'):
            self.assertIn(text,SOURCE)
        self.assertNotIn('fields[5]==string(getpid())',SOURCE)

    def test_run_and_active_source_inventory(self):
        for text in ('sha(path)==digest','run["files"]','issorted(names)',
                     'C.source_paths(runtime,reference,B,input_root)',
                     'C.check_source_commit(COMMIT)','scientific_source_run_sha256',
                     'pins_sha256','reference_sha256'):
            self.assertIn(text,SOURCE)
        loop=SOURCE[SOURCE.index('for index in indices'):SOURCE.index('fixture=B.materialize')]
        self.assertIn('source_guard(run,run_path,run_sha)',loop)
        self.assertIn('C.disk_guard(output)',loop)

    def test_uniform_artifacts_and_fail_closed(self):
        for key in ('case_index','case_id','source_commit','run_sha256','state_path','state_sha256',
                    'state_bytes','input_identity','strict_success','false_accept',
                    'native_optimized_exact','receipt_sha256'):
            self.assertIn('"'+key+'"',SOURCE)
        self.assertIn('for folder in ("cases","completion","states","attempts","worker_attempts")',SOURCE)
        self.assertIn('stop_requested(output) && return complete,"paused"',SOURCE)
        self.assertIn('joinpath(HERE,"STOP")',SOURCE)
        self.assertIn('joinpath(HERE,"control","STOP")',SOURCE)
        self.assertIn('joinpath(output,"attempts",id*".toml")',SOURCE)
        self.assertIn('joinpath(output,"worker_attempts","$mode-',SOURCE)
        self.assertIn('"lossless_readback"=>true',SOURCE)
        self.assertIn('attempt*"-failed.toml"',SOURCE)
        self.assertIn('rethrow()',SOURCE)
        self.assertIn('abspath(output)==abspath(run["output_root"])',SOURCE)
        self.assertIn('JL_O_EXCL',SOURCE)
        self.assertNotIn('force=true',SOURCE)
        self.assertNotIn('rm(',SOURCE)
        self.assertNotIn('run(`',SOURCE)
        self.assertNotIn('systemctl',SOURCE)

    def test_runtime_world_age_boundary(self):
        self.assertIn('runtime=F.load_runtime()',SOURCE)
        self.assertIn('Base.invokelatest(run_cases,',SOURCE)
        self.assertIn('Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1',SOURCE)
        for name in ('JULIA_NUM_THREADS','OPENBLAS_NUM_THREADS','OMP_NUM_THREADS','MKL_NUM_THREADS','FFTW_NUM_THREADS'):
            self.assertIn(name,SOURCE)

if __name__=="__main__":
    unittest.main()
