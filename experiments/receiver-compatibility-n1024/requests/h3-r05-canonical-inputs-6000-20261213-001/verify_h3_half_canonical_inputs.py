"""Authenticate a complete half-rate sample bundle before any production solve."""
from pathlib import Path
import argparse,hashlib,json,math,re,tomllib
FIVE=('payload','transmitted','replayed','noise','received')
def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def validate_identity(actual,expected):
    keys=tuple(s+'_sha256' for s in FIVE)+('snapshot','payload_seed','noise_seed','payload_bits','configuration_sha256')
    wrong=[k for k in keys if k not in actual or k not in expected or actual[k]!=expected[k]]
    if wrong:raise ValueError('Canonical five-field or metadata mismatch: '+','.join(wrong))
    if any(not isinstance(expected[k],str) or not re.fullmatch('[0-9a-f]{64}',expected[k]) for k in keys if k.endswith('_sha256')):raise ValueError('Invalid reference digest')
def verify_object(root,info,stage,expected,seen):
    expected_path='objects/'+expected+'.bin'
    if not re.fullmatch('[0-9a-f]{64}',expected) or info['path']!=expected_path or info['sha256']!=expected:raise ValueError('Object binding mismatch')
    path=(root/info['path']).resolve()
    if not path.is_relative_to(root.resolve()):raise ValueError('Object path escapes bundle')
    dtype='UInt8' if stage=='payload' else 'ComplexF64';width=1 if stage=='payload' else 16
    if info['dtype']!=dtype or info['endianness']!='little' or info['storage_order']!='column-major':raise ValueError('Unsupported object representation')
    if info['shape']!=[info['elements']] or info['elements']<=0 or info['bytes']!=width*info['elements']:raise ValueError('Object dimensions invalid')
    if path.stat().st_size!=info['bytes']:raise ValueError('Object byte length mismatch')
    if expected not in seen:
        if sha(path)!=expected:raise ValueError('Object checksum mismatch')
        if stage=='payload' and not set(path.read_bytes())<={0,1}:raise ValueError('Payload bytes invalid')
        seen.add(expected)
def verify(request,bundle):
    req=tomllib.loads(request.read_text());request_sha=sha(request)
    if (req['ofdm_n'],req['rate_numerator'],req['rate_denominator'],req['hydrophone'])!=(1024,1,2,3):raise ValueError('Wrong scientific configuration')
    ids=req['case_ids']
    if len(ids)!=len(set(ids)) or any(id not in req['cases'] for id in ids):raise ValueError('Invalid request case set')
    done=tomllib.loads((bundle/'completion.toml').read_text())
    if done['status']!='complete' or done['request_sha256']!=request_sha:raise ValueError('Incomplete or different request')
    if done['case_ids']!=ids or set(done['cases'])!=set(ids):raise ValueError('Case coverage differs')
    seen=set()
    for id in ids:
        path=bundle/'cases'/(id+'.toml')
        if sha(path)!=done['cases'][id]:raise ValueError('Case metadata changed')
        m=tomllib.loads(path.read_text());expected=req['cases'][id]
        if m['case_id']!=id or m['request_sha256']!=request_sha:raise ValueError('Case binding differs')
        validate_identity(m['canonical_identity'],expected)
        if m['configuration_sha256']!=expected['configuration_sha256']:raise ValueError('Wrong configuration')
        if m['graph_sha256']!='a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34':raise ValueError('Wrong half-rate graph')
        for key in ('noise_power','reference_power','sample_rate_hz'):
            if not math.isfinite(m[key]) or m[key]<=0:raise ValueError('Invalid scalar input')
        if set(m['arrays'])!=set(FIVE):raise ValueError('Missing canonical stage')
        for stage in FIVE:verify_object(bundle,m['arrays'][stage],stage,expected[stage+'_sha256'],seen)
        if m['arrays']['payload']['elements']!=expected['payload_bits']:raise ValueError('Wrong payload length')
        if len({m['arrays'][s]['elements'] for s in ('replayed','noise','received')})!=1:raise ValueError('Signal lengths differ')
    return {'status':'passed','case_count':len(ids),'unique_objects_checked':len(seen),
        'request_sha256':request_sha,'bundle_completion_sha256':sha(bundle/'completion.toml'),
        'five_field_identity_verified':True,'approximate_equivalence_accepted':False,
        'corrected_samples_required_by_this_gate':False,'receiver_smoke_passed':False,'campaign_launched':False}
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('request',type=Path);p.add_argument('bundle',type=Path);p.add_argument('--output',type=Path)
    a=p.parse_args();result=verify(a.request,a.bundle);text=json.dumps(result,indent=2)+'\n'
    if a.output:
        with a.output.open('x') as f:f.write(text)
    print(text)
if __name__=='__main__':main()
