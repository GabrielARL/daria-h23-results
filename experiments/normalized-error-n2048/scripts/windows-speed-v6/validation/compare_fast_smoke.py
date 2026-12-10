from pathlib import Path
import datetime,json,subprocess,sys,tomllib
work=Path(__file__).resolve().parent
bundle=work.parent/'outputs/daria-windows'
sys.path.insert(0,str(bundle))
import runner_fast_frontend as runner
cfg=runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=[1]))
parent=bundle/'campaign-results-windows-009/h1/campaign/cases'
current=bundle/'validation-fast-frontend/smoke-run/h1/campaign/cases'
input_fields=('case_id','payload_seed','noise_seed','snapshot','payload_sha256','transmitted_sha256','replayed_sha256','noise_sha256','received_sha256','corrected_sha256','reference_power','noise_power','graph_sha256')
result_fields=('status','payload_errors','syndrome','known_bits_valid','crc_valid','iterations_run','payload_output_sha256','decoder_bits_sha256')
count=0
for path in current.rglob('completion.toml'):
    candidate=tomllib.loads(path.read_text())
    assert 1<=candidate['ordinal']<=188
    other=parent/path.relative_to(current)
    baseline=tomllib.loads(other.read_text())
    assert baseline['case_id']==candidate['case_id']
    for name in ('posterior.bin','terminal-channel.bin','lfm_trace.bin'):
        assert baseline['artifact_sha256'][name]==candidate['artifact_sha256'][name], (candidate['case_id'],name)
    for name,fields in (('input.toml',input_fields),('result.toml',result_fields)):
        a=tomllib.loads(path.with_name(name).read_text())
        b=tomllib.loads(other.with_name(name).read_text())
        assert all(a[field]==b[field] for field in fields),(candidate['case_id'],name)
    count+=1
assert count==188,count
result=subprocess.run([str(cfg['julia']),'--startup-file=no','--history-file=no','--compiled-modules=existing',
    f'--project={bundle / "campaign-results-windows-009/scaffolds/h1/frozen/environment"}',
    str(work/'compare_fast_smoke_values.jl')],env=runner.environment(cfg),capture_output=True,text=True,check=True)
assert 'EXACT_FAST_SMOKE_VALUES_PASSED cases=188 artifacts=752' in result.stdout
report={'status':'passed','compared_cases':count,'exact_deserialized_artifact_value_matches':752,
        'exact_artifact_hash_matches':564,'parent_profile':'windows-speed-v5','candidate_profile':'windows-speed-v6',
        'input_identity_fields':input_fields,'result_fields':result_fields,
        'checked_utc':datetime.datetime.now(datetime.timezone.utc).isoformat()}
(bundle/'FAST-FRONTEND-SMOKE-EQUIVALENCE.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report))
