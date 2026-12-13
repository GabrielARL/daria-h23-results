"""Publish startup repair, preserved zero-case failure and verified live launch."""
from pathlib import Path
import json,sys,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R
import publish_h3_half_resume as P
import h3_status_journal as J
P.OUT=R.QUEUE;P.STAGE=P.OUT/'publication'
P.PREFIX='experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-launched-003'

def prepare():
    job=R.check();proof=json.loads((R.QUEUE/'live-launch-verification.json').read_text())
    assert proof['status']=='verified_live_production' and proof['completed_cases_at_verification']>2
    files={name:(R.QUEUE/name).read_bytes() for name in ('README.md','job.json','startup-registration.toml',
        'preserved-startup-failure.json','predecessor-verification.json','preflight-verification.json',
        'host-ack.json','launch-confirmed.json','live-launch-verification.json')}
    for name,record in job['files'].items():
        path=Path(record['path'])
        if name.startswith('recovery-'):
            data=path.read_bytes();assert P.sha(data)==record['sha256']
            files['implementation/'+path.name]=data
    for name in ('verify_iris_recovery003.py','publish_iris_recovery003.py','h3_status.py'):
        files['implementation/'+name]=(R.Q.ROOT/'work'/name).read_bytes()
    for name in ('python-controller-tests','julia-campaign-tests','julia-canonical-bundle-tests','two-case-preflight'):
        for artifact in ('command.json','result.json','stdout.log','stderr.log'):
            files['tests/'+name+'/'+artifact]=(R.QUEUE/'steps'/name/artifact).read_bytes()
    for name in ('passed-startup-regression','preserved-launcher-test-failure','preserved-macro-test-failure'):
        for path in sorted((R.QUEUE/name).glob('*')):
            if path.is_file():files['tests/'+name+'/'+path.name]=path.read_bytes()
    for name in ('worker.log','failure.toml','controller_failure.json','controller_launch.json','controller_plan.json'):
        files['prior-failed-startup/'+name]=(R.ORIGINAL_OUTPUT/name).read_bytes()
    for name in ('run.toml','startup_adapter.toml','controller_plan.json','controller_launch.json','validation/p025.toml'):
        files['execution/'+name]=(R.OUTPUT/name).read_bytes()
    for r in proof['first_three_case_states_authenticated']:
        identifier=r['case_id']
        for folder in ('cases','case_completion'):
            name=folder+'/'+identifier+'.toml';files['execution/'+name]=(R.OUTPUT/name).read_bytes()
        assert R.sha(R.OUTPUT/r['state_path'])==r['state_sha256']
    files['current-status.json']=json.dumps(J.latest(R.OUTPUT/'status.json'),indent=2).encode()
    files['manifest.json']=json.dumps({'files':{k:{'bytes':len(v),'sha256':P.sha(v)} for k,v in files.items()}},indent=2).encode()
    message=('Launch Acer IRIS H3 rate-1/2 after a preserved zero-case Julia startup failure\n\n'
        'The original preflight stopped before run registration or any decoder case: Julia 1.12 could not see '
        'CompatibleIRISInputBundle after lazy inclusion inside bundle_module. Preserve execution-001 and its logs/failure inventory. '
        'The user explicitly requested launch; register fresh execution-003. '
        'Preserve the intervening launcher-only test failures, which decoded no receiver cases, and the corrected standalone test results.\n\n'
        'Use an externally registered bootstrap that includes the unchanged campaign and input-bundle module at top level before '
        'entering the original main function. Pin the bootstrap/manifest and retain startup_adapter.toml for both preflight and production. '
        'The clean source remains 4605e5f283b317c1ab4cb9000f0466257a290995; no receiver function, input byte, stopping rule, likelihood or native budget changed.\n\n'
        'Reauthenticate all 6000 S2 predecessor states and require prior workers stopped and controller locks free. '
        'Pass Python tests, the new Julia 1.12 real-bundle startup regression, original native campaign and bundle tests, and the two-case '
        'native/optimized raw/BP equivalence preflight. Verify compressed states, scoring order, actual work counts and measured storage reserve. '
        'Resume the same fresh output for production, preserving both preflight cases.\n\n'
        f'Live launch verified: {proof["completed_cases_at_verification"]} cases completed, first three state/receipt/marker sets authenticated, '
        'both preflight state hashes unchanged, and the correct Python controller and Julia worker alive. '
        'One numerical worker, offline inputs/runtime, N=1024, rate1/2, H3 cases 1-6000, legacy likelihood, at most four native BP calls '
        'of eight iterations each. Rejections remain measured outcomes. No automatic failed execution retry. '
        'This is confirmed production launch evidence, not merely a queue acknowledgement; full states remain locally preserved.\n')
    P.STAGE.mkdir()
    for name,data in files.items():
        path=P.STAGE/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
    (P.OUT/'commit-message.txt').write_text(message,encoding='utf-8')

P.prepare=prepare
if __name__=='__main__':P.main()
