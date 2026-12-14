"""Separate offline registration for IRIS-R12-H3-002."""
from pathlib import Path
import hashlib,json,os,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_queue_config as BASE
ROOT=BASE.ROOT
REPO=Path('C:/Users/Admin/.codex/worktrees/iris-tail-20261214/daria-h23-results')
RUNNER=REPO/'experiments/receiver-compatibility-n1024'
QUEUE=ROOT/'outputs/iris-r12-h3-tail-run-001'
OUTPUT=ROOT/'outputs/iris-r12-h3-cases-6001-8272-001'
DELIVERY=ROOT/'outputs/iris-r12-h3-tail-queue-001/delivery'
INPUTS=DELIVERY/'extracted/h3-r05-canonical-tail-6001-8272-20261214-001/inputs'
PREDECESSOR=ROOT/'outputs/iris-r12-h3-execution-003'
PREDECESSOR_QUEUE=ROOT/'outputs/iris-r12-h3-queue-003'
PREDECESSOR_SHA='572af9c7dea5a9f3129dd352ece8e811e400abe35d9a79e60283bcc3179a3919'
REFERENCE=BASE.REFERENCE;REFERENCE_SHA=BASE.REFERENCE_SHA
PYTHON=BASE.PYTHON;JULIA=BASE.JULIA;RUNTIME=BASE.RUNTIME
MIN_FREE=BASE.MIN_FREE;MEMORY_STOP_BYTES=BASE.MEMORY_STOP_BYTES
JOB='IRIS-R12-H3-002';START=6001;END=8272;COUNT=2272

def sha(path):
    with Path(path).open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()

def registration():
    record=json.loads((QUEUE/'job.json').read_text())
    assert record['job_id']==JOB and (record['case_start'],record['case_end'])==(START,END)
    for item in record['files'].values():
        assert sha(item['path'])==sha(QUEUE/item['snapshot'])==item['sha256'],item['path']
    assert sha(REFERENCE)==REFERENCE_SHA
    assert sha(PREDECESSOR/'run.toml')==PREDECESSOR_SHA
    return record

def environment():
    env=BASE.environment()
    env.update(DARIA_REPO_ROOT=str(REPO),DARIA_JULIA_PROJECT=str(RUNNER),
        IRIS_INPUT_BUNDLE_TEST_ROOT=str(INPUTS),IRIS_ORIGINAL_INPUT_BUNDLE_TEST_ROOT=str(BASE.INPUTS),
        DARIA_IRIS_STARTUP_MANIFEST=str(QUEUE/'startup-registration.toml'),
        DARIA_IRIS_STARTUP_MANIFEST_SHA256=sha(QUEUE/'startup-registration.toml'),
        GIT_CONFIG_COUNT='3',GIT_CONFIG_KEY_2='safe.directory',GIT_CONFIG_VALUE_2=REPO.as_posix(),
        PYTHONDONTWRITEBYTECODE='1')
    return env

def julia(script,*args):
    return [str(JULIA),'--startup-file=no','--compiled-modules=no','--threads=1','--gcthreads=1',
        '--heap-size-hint=1000M','--project='+str(RUNNER),'--depwarn=error',str(RUNNER/script),*map(str,args)]

def controller_args(limit):
    source=registration()['source_commit']
    return ['--hydrophone','3','--output',str(OUTPUT),'--source-commit',source,
        '--reference-index',str(REFERENCE),'--reference-sha256',REFERENCE_SHA,'--input-bundle',str(INPUTS),
        '--case-start',str(START),'--case-end',str(END),'--max-new-cases',str(limit)]

def controller(limit):
    return [str(PYTHON),'-B','-X','utf8',str(ROOT/'work/iris_h3_tail_controller.py'),*controller_args(limit)]
