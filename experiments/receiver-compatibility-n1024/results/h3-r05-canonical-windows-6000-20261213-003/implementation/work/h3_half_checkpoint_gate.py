"""Authenticate serial smoke checkpoints before workers start or reuse them."""
from pathlib import Path
import hashlib,tomllib
def sha(path):
    with Path(path).open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def validate_smoke(folder,required_cases):
    folder=Path(folder);receipt=folder/'smoke.toml';data=receipt.read_bytes()
    smoke=tomllib.loads(data.decode())
    if smoke.get('status')!='passed' or smoke.get('case_count')!=len(required_cases) or set(smoke.get('cases',{}))!=set(required_cases):
        raise ValueError('Incomplete or different serial smoke population')
    for key in ('canonical_five_field_identity','checkpoint_readback_exact','native_optimized_full_state_trace_exact','repeat_exact'):
        if smoke.get(key) is not True:raise ValueError('Serial smoke check missing: '+key)
    expected={case:smoke['cases'][case]['state_sha256'] for case in required_cases}
    origin=folder/'smoke-origin.toml'
    if origin.exists():
        previous=tomllib.loads(origin.read_text())
        if previous.get('origin_smoke_sha256')!=hashlib.sha256(data).hexdigest() or previous.get('states')!=expected:
            raise ValueError('Imported smoke provenance does not bind the current receipt and states')
    observed={}
    for case,digest in expected.items():
        path=folder/'smoke-states'/(case+'.jls')
        if path.is_symlink() or not path.is_file():raise ValueError('Smoke checkpoint is missing or a symlink: '+case)
        actual=sha(path)
        if actual!=digest:raise ValueError('Smoke checkpoint SHA-256 mismatch: '+case)
        observed[case]=actual
    return {'status':'passed','checkpoints_verified':len(expected),
        'smoke_receipt_sha256':hashlib.sha256(data).hexdigest(),'checkpoint_sha256':observed}
