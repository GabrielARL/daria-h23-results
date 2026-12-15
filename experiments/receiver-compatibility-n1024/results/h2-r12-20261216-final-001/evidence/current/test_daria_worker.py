#!/usr/bin/env python3
"""Static/metadata gates only: these tests never start Julia or a receiver."""
import hashlib
from pathlib import Path
import re
import tomllib
import unittest

ROOT = Path(__file__).resolve().parent
SOURCE = (ROOT / "daria_worker.jl").read_text()
SCIENCE = Path("/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213/experiments/receiver-compatibility-n1024")


def section(start, end):
    return SOURCE[SOURCE.index(start):SOURCE.index(end)]


class DARIAWorkerContract(unittest.TestCase):
    def test_scope_is_only_thirty_seven_previously_unrun_cases(self):
        self.assertIn("const FIRST = 8988", SOURCE)
        self.assertIn("const LAST = 9024", SOURCE)
        self.assertIn("const PREFLIGHT = [8988,8989]", SOURCE)
        self.assertIn('ids=C.population(2)', SOURCE)
        self.assertIn('all(i->FIRST<=i<=LAST,indices)', SOURCE)
        self.assertIn('indices==PREFLIGHT', SOURCE)
        self.assertIn('all(i->i>last(PREFLIGHT),indices)', SOURCE)
        population = [f"{pilot}-snr{snr:02d}-red{capture}-h2-f{frame:02d}"
                      for pilot in ("p025", "p05", "p15") for capture in range(1, 5)
                      for snr in range(0, 31, 2) for frame in range(1, 48)]
        selected = population[8987:9024]
        self.assertEqual(len(selected), 37)
        self.assertEqual(selected[0], "p15-snr30-red4-h2-f11")
        self.assertEqual(selected[-1], "p15-snr30-red4-h2-f47")
        self.assertFalse(set(selected) & set(population[8272:8987]))

    def test_original_scientific_files_are_exact(self):
        for name, digest in (
            ("s2_log_campaign.jl", "c9b3db37a8dfdeb5472e06da6010e3fa8ab861b819a5a9ec6eff043c58967990"),
            ("log_error_backend.jl", "d8b6b63e7d09aa232f884a7fdf1f11b38f825be601dc449a84fbeaabc5e2cedc"),
        ):
            self.assertEqual(hashlib.sha256((SCIENCE / name).read_bytes()).hexdigest(), digest)
            self.assertIn(digest, SOURCE)
        self.assertIn('6840bb2a8076d50f799940da3f5107b42b555b0c', SOURCE)
        self.assertIn('rev-parse HEAD', SOURCE)
        self.assertIn('diff --quiet $COMMIT --', SOURCE)
        self.assertIn('Base.include(holder,joinpath(RUNNER,"s2_log_campaign.jl"))', SOURCE)
        self.assertIn('Base.include(holder,joinpath(RUNNER,"log_error_backend.jl"))', SOURCE)
        self.assertNotIn('include_string', SOURCE)
        self.assertNotIn('replace(', SOURCE)

    def test_every_registered_source_is_rehashed_before_each_solve(self):
        guard = section('function source_guard', 'function load_science')
        for text in ('pinned(run_path,run_sha)', 'run["files"]', 'isabspath(path)',
                     'pinned(path,row["sha256"])', 'issorted(', 'original["sources"]',
                     'get(files,row["path"],"")==row["sha256"]', 'pins_sha256',
                     'reference_sha256', 'scientific_source_run_sha256'):
            self.assertIn(text, guard)
        run = section('function run_case', 'function execute')
        self.assertLess(run.index('source_guard('), run.index('B.materialize'))
        self.assertEqual(run.count('source_guard('), 2)
        self.assertIn('run["pins_path"]==joinpath(TOOLS,"runtime-pins.toml")', guard)
        self.assertIn('run["reference_path"]==joinpath(run["input_root"],"reference.toml")', guard)

    def test_inherited_lock_belongs_to_actual_python_controller(self):
        lock = section('function lock_guard', 'function source_guard')
        for text in ('DARIA_IRIS_NUMERICAL_LOCK', 'DARIA_NUMERICAL_LOCK_FD', 'DARIA_CONTROLLER_PID',
                     'stat("/proc/self/fd/$fd")', 'stat("/proc/$owner/fd/$fd")',
                     '(a.device,a.inode)==(b.device,b.inode)==(c.device,c.inode)',
                     'readlines("/proc/locks")', 'fields[5]==string(owner)',
                     'owner!=getpid()', 'ccall(:flock,Cint,(Cint,Cint),fd,2|4)'):
            self.assertIn(text, lock)
        self.assertNotIn('fields[5]==string(getpid())', lock)
        self.assertIn('const ROUTE = "/tmp/jadejcade-r3-exclusive.lock"', SOURCE)
        self.assertNotIn('tempdir()', SOURCE)

    def test_all_numerical_threads_are_fixed_to_one(self):
        self.assertIn('Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1', SOURCE)
        for name in ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'OMP_NUM_THREADS',
                     'FFTW_NUM_THREADS', 'MKL_NUM_THREADS'):
            self.assertIn(name, SOURCE)
        self.assertIn('get(ENV,name,"")=="1"', SOURCE)

    def test_only_registered_arrays_not_regenerated_fixtures(self):
        for text in ('getfield(holder,:CanonicalH2Inputs)',
                     'Core.eval(holder,:(const CompatibleN1024Fixtures=$F))',
                     'B.materialize,runtime,id,run["input_root"],reference["cases"][id]',
                     'binding[key]==pins[key]'):
            self.assertIn(text, SOURCE)
        for forbidden in ('authenticated_fixture(', 'reconstruct_rate12(', 'rand(', 'randn('):
            self.assertNotIn(forbidden, SOURCE)
        self.assertIn('expected["newly_registered_case"]===true', SOURCE)
        self.assertIn('expected["recovered_preexisting_identity"]===false', SOURCE)
        self.assertIn('newly_registered_previously_unrun_h2_input', SOURCE)
        self.assertIn('"historical_reference_equivalence_claimed"=>false', SOURCE)
        self.assertIn('"recovered_preexisting_identity"=>false', SOURCE)

    def test_five_hashes_seeds_geometry_and_config_are_bound(self):
        identity = section('function identity_guard', 'function paused')
        self.assertIn('map(x->x*"_sha256",FIVE)', identity)
        for field in ('configuration', 'snapshot', 'payload_seed', 'noise_seed', 'payload_bits'):
            self.assertIn('"' + field + '"', identity)
        self.assertIn('fixture.context.graph.parity_sha256==GRAPH_SHA', identity)
        self.assertIn('fixture.context.code.n==10200 && fixture.context.code.k==5100', identity)
        self.assertIn('expected["configuration_sha256"]==CANONICAL_CONFIG_SHA', identity)
        self.assertIn('pinned(runtime_config,RUNTIME_CONFIG_SHA)', SOURCE)
        self.assertIn('sample_sha=runtime.paper.support.sha_signal(fixture.case.waveform)', SOURCE)
        self.assertIn('F.input_digest(context.ctx)==before', SOURCE)

    def test_native_and_optimized_preflight_preserves_fifty_updates(self):
        run = section('function run_case', 'function execute')
        for text in ('if mode=="preflight"', 'OLD.prepare!(base)', 'OLD.make_config(',
                     'native_configuration=OLD.configuration_record(original_config)',
                     'Base.invokelatest(OLD.solve,', 'iterations=50,early_stop_on_accepted=false',
                     'channel_kkt_tolerance=1e-10,nonincrease_tolerance=1e-10',
                     'Base.invokelatest(C.solve_case,context)', 'C.validate_raw(native_raw)',
                     'C.validate_raw(raw);C.validate_config(context.record)',
                     'C.scientific_equal(native_raw,raw)',
                     'C.scientific_equal(native_configuration,context.record)'):
            self.assertIn(text, run)
        self.assertEqual(SOURCE.count('F.score_word,'), 1)
        self.assertNotIn('fit_scale=', SOURCE)
        self.assertNotIn('beta=', SOURCE)
        self.assertNotIn('rho=', SOURCE)

    def test_complete_native_state_is_saved_before_truth_scoring(self):
        run = section('function run_case', 'function execute')
        for field in ('initial_C0=copy(context.ctx.problem.C0)', 'initial_b0=copy(context.ctx.initial_b)',
                      'derived_sources=C.portable(context.prepared.transformed_sources)',
                      'native_derived_sources=C.portable(original.transformed_sources)',
                      'native_raw,native_configuration,native_derived_sources',
                      'input_identity', 'corrected_sample_sha256=sample_sha', 'configuration=context.record'):
            self.assertIn(field, run)
        ordered = ('digest=C.write_state(p.state,saved)', 'ccall(:fsync,Cint,(Cint,),Base.fd(io))',
                   'restored=open(deserialize,p.state)', 'C.scientific_equal(saved,restored)',
                   'score=Base.invokelatest(F.score_word,')
        positions = [run.index(item) for item in ordered]
        self.assertEqual(positions, sorted(positions))
        self.assertIn('sha(p.state)==digest', run)
        self.assertIn('"lossless_readback"=>true', run)
        self.assertIn('"state_persisted_before_payload_scoring"=>true', run)

    def test_existing_cases_require_full_state_receipt_and_marker(self):
        existing = section('function existing', 'function identity_guard')
        for text in ('all(!,found) && return nothing', 'need(all(found)',
                     'r["state_sha256"]==sha(p.state)', 'r["state_bytes"]==filesize(p.state)',
                     'm["receipt_sha256"]==sha(p.receipt)', 'm["state_sha256"]==r["state_sha256"]',
                     'saved=open(deserialize,p.state)', 'C.validate_raw(saved.raw)',
                     'C.validate_config(saved.configuration)', 'C.scientific_equal(saved.native_raw,saved.raw)',
                     'r["lossless_readback"]', 'r["iterations_run"]==50'):
            self.assertIn(text, existing)
        self.assertIn('need(!ispath(p.attempt)', SOURCE)
        self.assertNotIn('force=true', SOURCE)
        self.assertNotIn('rm(', SOURCE)

    def test_campaign_reuses_two_authenticated_preflight_states(self):
        execute = section('function execute', 'function main')
        gate = execute[execute.index('if mode=="campaign"'):execute.index('runtime=')]
        self.assertIn('for index in PREFLIGHT', gate)
        self.assertIn('existing(science,output,ids[index],index,run_sha)', gate)
        self.assertIn('receipt["native_optimized_exact"]===true', gate)
        self.assertIn('existing(science,output,id,index,run_sha)!==nothing && continue', execute)

    def test_common_stop_is_a_successful_case_boundary_pause(self):
        pause = section('function paused', 'function disk_guard')
        for path in ('joinpath(TOOLS,"STOP")', 'joinpath(TOOLS,"control","STOP")',
                     'joinpath(dirname(run_path),"STOP")', 'joinpath(output,"STOP")'):
            self.assertIn(path, pause)
        self.assertGreaterEqual(SOURCE.count('paused(run_path,output) && return'), 3)
        self.assertIn('"status"=>"paused"', SOURCE)
        self.assertNotIn('catch', SOURCE)
        self.assertNotIn('systemctl', SOURCE)

    def test_disk_reserve_and_output_boundary_are_explicit(self):
        self.assertIn('const RESERVE = 10*1024^3', SOURCE)
        self.assertIn('const TEMPORARY_RESERVE = 512*1024^2', SOURCE)
        self.assertIn('Base.Filesystem.diskstat(output).available>RESERVE+TEMPORARY_RESERVE', SOURCE)
        self.assertIn('output==abspath(run["output_root"])', SOURCE)
        self.assertIn('startswith(output,abspath(TOOLS)*"/")', SOURCE)
        self.assertIn('length(ARGS)==5', SOURCE)

    def test_uniform_receipt_and_completion_contract(self):
        for key in ('case_index', 'case_id', 'source_commit', 'run_sha256', 'state_path',
                    'state_sha256', 'state_bytes', 'input_identity', 'payload_bits', 'payload_errors',
                    'strict_success', 'strict_accepted', 'false_accept', 'native_optimized_exact',
                    'receipt_sha256', 'lossless_readback'):
            self.assertIn('"' + key + '"', SOURCE)
        self.assertIn('for name in ("cases","completion","states","attempts")', SOURCE)
        self.assertIn('score.payload_bits==3554', SOURCE)
        self.assertIn('"false_accept"=>strict && score.payload_errors>0', SOURCE)
        self.assertIn('"iterations_run"=>50', SOURCE)

    def test_shared_loader_and_runtime_pins_agree_when_available(self):
        loader = (ROOT / 'input_bundle_h2.jl').read_text()
        self.assertIn('module CanonicalH2Inputs', loader)
        self.assertIn('using ..CompatibleN1024Fixtures', loader)
        self.assertIn('function materialize(runtime,id,bundle_root,reference_record)', loader)
        pins = tomllib.loads((ROOT / 'runtime-pins.toml').read_text())
        for key, constant in (('completion_sha256', 'COMPLETION_SHA'), ('reference_sha256', 'REFERENCE_SHA'),
                              ('provenance_sha256', 'PROVENANCE_SHA'), ('validation_sha256', 'VALIDATION_SHA')):
            digest = re.search(r'const ' + constant + r'="([a-f0-9]{64})"', loader)[1]
            self.assertEqual(pins[key], digest)


if __name__ == '__main__':
    unittest.main()
