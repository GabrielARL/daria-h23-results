#!/usr/bin/env python3.11
"""Read-only static/provenance checks; no Julia, replay, decoder, or result writes."""
from pathlib import Path
import hashlib
import re
import tomllib
import unittest

ROOT = Path(__file__).resolve().parent
WRAPPER = (ROOT / 'run_h3_tail.jl').read_text()
AUTH = tomllib.loads((ROOT / 'h3_authorization.toml').read_text())
REQUEST_REL = 'requests/h3-r05-canonical-tail-6001-8272-20261214-001'
PINS = {
    'iris_input_bundle.jl': '2be8a8bfe31e478b66a72dbf7519d4329231d77168e9ce97df6afa0a45a6fdb1',
    'iris_windows_startup.jl': '95963db3a4d85c6e5a0a01eb7da2ec4c5178c253481aaac9049e263a215b46cc',
    REQUEST_REL + '/canonical-input-request.toml': 'cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f',
    REQUEST_REL + '/delivery-registration.json': '4dc66fdaef45d8a224ef7b2fba0eb1a22f83013bd1ca4ffe35e63f23a16c1fdc',
    **{REQUEST_REL + '/configs/n1024-r05-' + p + '.toml': h for p, h in AUTH['reference_configuration_sha256'].items()},
}


def population():
    return [f'{p}-snr{s:02d}-red{r}-h3-f{f:02d}'
            for p in ('p025', 'p05', 'p15') for r in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


class H3TailStaticTests(unittest.TestCase):
    def test_exact_scope_and_no_missing_reference_tail(self):
        self.assertEqual((AUTH['case_start'], AUTH['case_end'], AUTH['total_cases']), (6001, 8272, 2272))
        selected = population()[6000:8272]
        self.assertEqual((selected[0], selected[-1]), ('p05-snr30-red4-h3-f32', 'p15-snr30-red3-h3-f47'))
        self.assertFalse(set(selected) & set(population()[8272:]))
        self.assertIn('const CASE_START = 6001', WRAPPER)
        self.assertIn('const CASE_END = 8272', WRAPPER)
        self.assertIn('C.population(3)[CASE_START:CASE_END]', WRAPPER)
        self.assertTrue(AUTH['final_752_pending'])

    def test_published_helper_blobs_exactly_pinned(self):
        self.assertEqual(len(PINS), 7)
        for name, digest in PINS.items():
            path = ROOT / 'support' / name
            self.assertFalse(path.is_symlink())
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), digest, name)
            self.assertIn(digest, WRAPPER)

    def test_request_exact_population_and_independent_identities(self):
        request = tomllib.loads((ROOT / 'support' / REQUEST_REL / 'canonical-input-request.toml').read_text())
        self.assertEqual(request['case_ids'], population()[6000:8272])
        self.assertEqual(set(request['cases']), set(request['case_ids']))
        self.assertEqual(request['hydrophone'], 3)
        for record in request['cases'].values():
            for name in ('payload', 'transmitted', 'replayed', 'noise', 'received'):
                self.assertRegex(record[name + '_sha256'], r'^[0-9a-f]{64}$')

    def test_actual_production_fixture_hook_without_unverified_fallback(self):
        hook = WRAPPER.split('@eval F function authenticated_fixture', 1)[1].split('Core.eval(C,', 1)[0]
        self.assertIn('runtime::NamedTuple', hook)
        self.assertIn('rate=="1/2" && hydrophone==3', hook)
        self.assertIn('id in G.SELECTED_ID_SET', hook)
        self.assertIn('Base.invokelatest(G.B.materialize', hook)
        self.assertIn('G.guard_case(runtime,fixture.context,fixture.case)', hook)
        self.assertNotIn('reconstruct_rate12', hook)
        self.assertNotIn('invoke(authenticated_fixture', hook)

    def test_only_two_execution_stages_and_full_range_registration(self):
        self.assertEqual((AUTH['preflight_new_cases'], AUTH['production_new_cases']), (2, 2270))
        self.assertIn('EXECUTION_LIMIT[]==2 && EXECUTION_INITIAL_COUNT[]==0', WRAPPER)
        self.assertIn('EXECUTION_LIMIT[]==TOTAL-2 && EXECUTION_INITIAL_COUNT[]==2', WRAPPER)
        self.assertIn('Base.invokelatest(C.campaign,options,runtime)', WRAPPER)
        self.assertNotIn('old_188', WRAPPER)

    def test_five_hash_config_graph_capture_gate_before_solve(self):
        check = WRAPPER.split('function check_identity(', 1)[1].split('function existing_ids()', 1)[0]
        self.assertIn('stage*"_sha256" for stage in FIVE', check)
        self.assertIn('actual[k]==expected[k]', check)
        self.assertIn('configuration_sha==RUNTIME_CONFIG[pilot]', check)
        self.assertIn('graph==GRAPH', check)
        guard = WRAPPER.split('function guard_case(', 1)[1].split('Core.eval(F,', 1)[0]
        self.assertIn('actual["capture_sha256"]==capture_sha', guard)
        self.assertIn('case.input_record["canonical_five_hashes_agree"]=true', guard)

    def test_no_windows_startup_execution(self):
        includes = re.findall(r'^include\((.*)\)$', WRAPPER, re.MULTILINE)
        self.assertFalse(any('iris_windows_startup' in item for item in includes))
        self.assertTrue(any('iris_input_bundle' in item for item in includes))

    def test_original_tuned_full_state_smoke_at_selected_case(self):
        smoke = WRAPPER.split('function smoke(runtime)', 1)[1].split('function synthetic_tests()', 1)[0]
        self.assertIn('C.materialize(runtime,first(selected_ids())', smoke)
        self.assertIn('iterations=50,early_stop_on_accepted=false', smoke)
        self.assertIn('C.scientific_equal(old,tuned)', smoke)
        self.assertIn('C.write_state(joinpath(CONTROL,"original-log.jls")', smoke)
        self.assertIn('C.write_state(joinpath(CONTROL,"tuned-log.jls")', smoke)
        self.assertIn('"payload_scoring_calls"=>0', smoke)
        self.assertNotIn('score_word', smoke)

    def test_every_production_state_roundtrips_before_scoring(self):
        persistence = WRAPPER.split('@eval C function write_state', 1)[1].split('@eval C function source_paths', 1)[0]
        self.assertIn('invoke(write_state,Tuple{Any,Any},path,value)', persistence)
        self.assertIn('restored=open(deserialize,path)', persistence)
        self.assertIn('scientific_equal(value,restored)', persistence)
        self.assertIn('G.VERIFIED_STATE_DIGESTS[path]=digest', persistence)
        scoring = WRAPPER.split('@eval F function score_word', 1)[1].split('Core.eval(C,', 1)[0]
        self.assertIn('haskey(G.VERIFIED_STATE_DIGESTS,path)', scoring)
        self.assertIn('invoke(score_word,Tuple{Any,Any,Any},fixture,context,word)', scoring)
        self.assertIn('case.input_record["state_roundtrip_verified_before_payload_scoring"]=true', WRAPPER)
        receipt = WRAPPER.split('@eval C function write_toml', 1)[1].split('@eval C function write_state', 1)[0]
        self.assertIn('dirname(path)==joinpath(G.OUTPUT,"cases")', receipt)
        self.assertIn('value["saved_state_readback_verified"]=true', receipt)
        self.assertIn('value["state_readback_sha256"]=G.VERIFIED_STATE_DIGESTS[state]', receipt)
        self.assertIn('G.sha(G.regular(state))==G.VERIFIED_STATE_DIGESTS[state]==value["state_sha256"]', receipt)
        self.assertTrue(AUTH['lossless_state_readback_before_scoring'])

    def test_source_claims_and_immutable_manifest_guards(self):
        self.assertEqual(AUTH['source_commit'], '6840bb2a8076d50f799940da3f5107b42b555b0c')
        self.assertEqual(AUTH['loader_source_commit'], '047ce5e2afce1acbc4822b0ef711ca55f68e41fb')
        self.assertTrue(AUTH['orchestration_source_separately_recorded'])
        self.assertFalse(AUTH['receiver_loss_or_schedule_changed'])
        self.assertFalse(AUTH['imports_permitted'])
        for name in ('canonical_bundle_completion_sha256', 'canonical_bundle_request_sha256', 'canonical_bundle_provenance_sha256'):
            self.assertIn(AUTH[name], WRAPPER)
        self.assertIn('invoke(source_paths,Tuple{Any,Any},runtime,h)', WRAPPER)
        for name in ('run_h3_tail.jl', 'h3_authorization.toml', 'test_h3_tail_static.py'):
            self.assertIn('"' + name + '"', WRAPPER)

    def test_lock_resource_and_fail_closed_resume_guards(self):
        self.assertIn('"/tmp/jadejcade-r3-exclusive.lock"', WRAPPER)
        self.assertIn('p[2]=="FLOCK" && p[4]=="WRITE" && p[5]==pid', WRAPPER)
        self.assertEqual(AUTH['disk_reserve_bytes'], 10 * 1024**3)
        self.assertIn('RESERVE+(remaining+smoke_states)*PER_STATE+HEADROOM', WRAPPER)
        self.assertIn('sets[1]==sets[2]==sets[3]', WRAPPER)
        self.assertIn('"automatic_retry"=>false', WRAPPER)
        self.assertIn('"preserved_without_retry"=>true', WRAPPER)
        self.assertIn('Uncommitted smoke state retained; no automatic rerun', WRAPPER)


if __name__ == '__main__':
    unittest.main(verbosity=2)
