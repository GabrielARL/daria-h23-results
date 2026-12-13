"""Registered fresh launch after a zero-case Julia module-admission failure."""
from pathlib import Path
import hashlib,json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_queue_config as Q
ORIGINAL_QUEUE=Q.ROOT/'outputs/iris-r12-h3-queue-001'
ORIGINAL_OUTPUT=Q.ROOT/'outputs/iris-r12-h3-execution-001'
QUEUE=Q.ROOT/'outputs/iris-r12-h3-queue-003'
OUTPUT=Q.ROOT/'outputs/iris-r12-h3-execution-003'
BOOTSTRAP=Q.ROOT/'work/iris_h3_startup_v2.jl'

def sha(path):
    with Path(path).open('rb') as stream:return hashlib.file_digest(stream,'sha256').hexdigest()

def check():
    job=json.loads((QUEUE/'job.json').read_text())
    assert job['job_id']==Q.JOB and job['source_commit']==Q.SOURCE
    assert job['recovery']['prior_completed_iris_cases']==0
    for r in job['files'].values():
        assert sha(r['path'])==sha(QUEUE/r['snapshot'])==r['sha256'],r['path']
    assert not (ORIGINAL_OUTPUT/'run.toml').exists()
    return job

def configure():
    check()
    base_env=Q.environment
    base_julia=Q.julia_command
    Q.QUEUE=QUEUE;Q.OUTPUT=OUTPUT
    def environment():
        env=base_env()
        env['DARIA_IRIS_STARTUP_MANIFEST']=str(QUEUE/'startup-registration.toml')
        env['DARIA_IRIS_STARTUP_MANIFEST_SHA256']=sha(QUEUE/'startup-registration.toml')
        return env
    def julia(script,*args):
        if script=='iris_campaign.jl' and args==('--self-test',):
            command=base_julia(script,*args)
            command[-2:]=[str(BOOTSTRAP),'--startup-self-test']
            return command
        return base_julia(script,*args)
    Q.environment=environment;Q.julia_command=julia
    Q.controller_command=lambda limit:[str(Q.PYTHON),'-B',str(Q.ROOT/'work/iris_h3_windows_controller_v4.py'),*Q.controller_args(limit)]
