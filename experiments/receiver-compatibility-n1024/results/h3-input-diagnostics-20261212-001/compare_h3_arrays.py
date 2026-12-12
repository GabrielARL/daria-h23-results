"""Verify and compare byte-preserving H3 exports with Python 3.11+ (stdlib only)."""
from pathlib import Path
import argparse, array, hashlib, json, math, sys, tomllib

STAGES=('transmitted','replayed','noise','received','corrected','initial_b0','initial_C0')
def sha(data):return hashlib.sha256(data).hexdigest()
def checked_path(folder,name):
    p=(folder/name).resolve()
    if not p.is_relative_to(folder.resolve()):raise ValueError('Path escapes case directory')
    return p
def read_array(folder,info):
    data=checked_path(folder,info['path']).read_bytes()
    if sha(data)!=info['sha256']:raise ValueError('Array checksum mismatch: '+info['path'])
    if info['storage_order']!='column-major':raise ValueError('Unsupported storage order')
    if info['endianness'] not in ('little','big'):raise ValueError('Invalid endianness')
    if info['dtype'] not in ('Float64','ComplexF64'):raise ValueError('Unsupported dtype')
    itemsize=16 if info['dtype']=='ComplexF64' else 8
    if not info['shape'] or any(type(n)!=int or n<=0 for n in info['shape']):raise ValueError('Invalid shape')
    if len(data)!=info['bytes'] or len(data)!=math.prod(info['shape'])*itemsize:raise ValueError('Array byte length mismatch')
    values=array.array('d');values.frombytes(data)
    if sys.byteorder!=info['endianness']:values.byteswap()
    if not all(math.isfinite(v) for v in values):raise ValueError('Nonfinite array')
    return data,values
def metrics(a,b,complex_values):
    if len(a)!=len(b):raise ValueError('Array lengths differ')
    if complex_values:
        delta=[math.hypot(a[i]-b[i],a[i+1]-b[i+1]) for i in range(0,len(a),2)]
    else:delta=[abs(x-y) for x,y in zip(a,b)]
    denominator=math.sqrt(math.fsum(v*v for v in b))
    numerator=math.sqrt(math.fsum(d*d for d in delta))
    first=next((i+1 for i,d in enumerate(delta) if d!=0),None)
    return {'max_absolute_difference':max(delta,default=0.0),'difference_l2_norm':numerator,
            'reference_l2_norm':denominator,'relative_l2_norm':numerator/denominator if denominator else (0.0 if numerator==0 else None),
            'relative_l2_norm_defined':denominator!=0 or numerator==0,'first_numerically_different_linear_index_1based':first}
def verify_case(folder):
    raw=(folder/'metadata.toml').read_bytes();m=tomllib.loads(raw.decode())
    receipt_raw=(folder/'receipt.toml').read_bytes();receipt=tomllib.loads(receipt_raw.decode())
    marker_raw=(folder/'completion-marker.toml').read_bytes();marker=tomllib.loads(marker_raw.decode())
    if folder.name!=m['case_id'] or receipt['case_id']!=m['case_id']:raise ValueError('Case ID mismatch')
    if sha(receipt_raw)!=m['receipt_sha256'] or sha(receipt_raw)!=marker['receipt_sha256']:raise ValueError('Receipt binding mismatch')
    if sha(marker_raw)!=m['completion_marker_sha256']:raise ValueError('Completion marker binding mismatch')
    if receipt['state_sha256']!=marker['state_sha256'] or receipt['state_sha256']!=m['state_sha256']:raise ValueError('State binding mismatch')
    if receipt['run_sha256']!=marker['run_sha256'] or receipt['run_sha256']!=m['run_sha256']:raise ValueError('Run binding mismatch')
    if receipt['input_sha256']!=m['decoder_input_sha256']:raise ValueError('Decoder input binding mismatch')
    if sha((folder.parent/'runtime.toml').read_bytes())!=m['runtime_sha256']:raise ValueError('Runtime binding mismatch')
    if set(m['arrays'])!=set(STAGES):raise ValueError('Expected all seven arrays')
    for stage in STAGES:
        info=m['arrays'][stage];read_array(folder,info)
        if stage in STAGES[:5] and info['sha256']!=receipt['input_identity'][stage+'_sha256']:raise ValueError('Stage differs from executed receipt')
    return m
def verify(root):
    done=tomllib.loads((root/'completion.toml').read_text())
    if done['status']!='passed' or len(set(done['case_ids']))!=done['cases']:raise ValueError('Incomplete export')
    cases={id:verify_case(root/id) for id in done['case_ids']}
    if done['arrays']!=len(cases)*7:raise ValueError('Wrong array count')
    return cases
def compare(left,right,ids=None):
    lm=verify(left);rm=verify(right)
    if ids is None:
        if set(lm)!=set(rm):raise ValueError('Case sets differ; select explicit --cases')
        ids=sorted(lm)
    result=[]
    for id in ids:
        if id not in lm or id not in rm:raise ValueError('Requested case missing: '+id)
        stages={}
        for stage in STAGES:
            li=lm[id]['arrays'][stage];ri=rm[id]['arrays'][stage]
            for k in ('dtype','shape','storage_order'):
                if li[k]!=ri[k]:raise ValueError(f'{id}/{stage}: incompatible {k}')
            lb,lv=read_array(left/id,li);rb,rv=read_array(right/id,ri)
            stages[stage]={'exact_bytes_equal':lb==rb,'exact_numeric_values_equal':lv==rv,
                          **metrics(lv,rv,li['dtype']=='ComplexF64')}
        first=next((s for s in STAGES[:5] if not stages[s]['exact_bytes_equal']),None)
        result.append({'case_id':id,'left_state_sha256':lm[id]['state_sha256'],
            'right_state_sha256':rm[id]['state_sha256'],'first_differing_waveform_stage':first,'stages':stages})
    return {'schema_version':1,'compared_cases':len(result),'reference_for_relative_norm':'right',
        'exact_all_arrays':all(v['exact_bytes_equal'] for c in result for v in c['stages'].values()),
        'approximate_equivalence_accepted':False,'population_wide_equivalence_claimed':False,'cases':result}
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('left',type=Path);p.add_argument('right',type=Path,nargs='?')
    p.add_argument('--cases',nargs='+');p.add_argument('--output',type=Path);args=p.parse_args()
    if args.right:result=compare(args.left,args.right,args.cases)
    else:
        cases=verify(args.left);result={'status':'passed','cases':len(cases),'arrays':7*len(cases),
            'receipt_marker_runtime_array_bindings_verified':True,'saved_state_bytes_available_in_execution_bundle':True,
            'saved_state_bytes_rehashed_by_this_python_check':False}
    text=json.dumps(result,indent=2,allow_nan=False)+'\n'
    if args.output:
        with args.output.open('x',encoding='utf-8') as f:f.write(text)
    print(text if not args.output else json.dumps({k:v for k,v in result.items() if k!='cases' or isinstance(v,int)}))
if __name__=='__main__':main()
