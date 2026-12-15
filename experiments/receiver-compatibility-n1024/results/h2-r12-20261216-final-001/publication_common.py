"""H2 publication checks; metadata only, with no receiver execution."""
import csv
import gzip
import hashlib
import io
import json
import re
import tarfile
import tomllib
from collections import defaultdict
from functools import lru_cache
from pathlib import Path, PurePosixPath

COMMIT = 'bfc7bec1e4235d3ab8fc4776ad7998e0694a6400'
FIVE = tuple(k+'_sha256' for k in ('payload','transmitted','replayed','noise','received'))
MATCH = FIVE + ('snapshot','payload_seed','noise_seed','payload_bits','configuration')
BITS = {'p025':4834,'p05':4574,'p15':3554}
GRAPH = 'a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34'
PARAMETERS = {'anchor_weight':4.,'bp_iterations':8,'channel_damping':.5,'channel_step_size':.2,
              'channel_steps':8,'data_weight_caps':[.25,.5,1.],'feedback_updates':3,'folds':3,
              'ici_half_width':1,'maximum_backtracks':16,'posterior_clip':20.,'smoothness_weight':.2}
PREFIX = [('daria-1-6000','daria','s2-log-h2-rate12-20261213-partial-6000',1,6000),
          ('daria-6001-8987','daria','s2-log-h2-rate12-20261213-tail-6001-8987',6001,8987),
          ('iris-1-8272','iris','iris-bp-r12-h2-20261214-complete-8272',1,8272)]
SCIENCE = {'daria':'6840bb2a8076d50f799940da3f5107b42b555b0c',
           'iris':'4605e5f283b317c1ab4cb9000f0466257a290995'}
OLD_DARIA = 'e45394774fbe3a056ca328d6b6b0b4746c3a7850'
START = {'daria':8988,'iris':8273}
BOOLS = ('crc_valid','known_bits_valid','strict_accepted','false_accept')
METRICS = ('payload_bits','payload_errors','syndrome','iterations_run')

def need(ok,message):
    if not ok: raise ValueError(message)

def sha(data): return hashlib.sha256(data).hexdigest()
def hash_file(path):
    with Path(path).open('rb') as stream: return hashlib.file_digest(stream,'sha256').hexdigest()
def load(path): return tomllib.loads(Path(path).read_text())
def document(path): return json.loads(Path(path).read_text())
def toml(data): return tomllib.loads(data.decode())
@lru_cache(maxsize=1)
def population():
    return [f'{p}-snr{s:02d}-red{c}-h2-f{f:02d}' for p in BITS for c in range(1,5)
            for s in range(0,31,2) for f in range(1,48)]
def axis(case):
    match = re.fullmatch(r'(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h2-f([0-9]{2})',case)
    need(match is not None,'Invalid H2 case identifier')
    p,s,c,f=match.groups();s,c,f=int(s),int(c),int(f)
    need(s in range(0,31,2) and f in range(1,48),'Invalid H2 grid coordinate')
    return p,c,s,f
def boolean(value):
    need(type(value) is bool or value in ('True','False'),'Invalid boolean')
    return value is True or value=='True'
def metrics(row):
    result={k:int(row[k]) for k in METRICS}
    result.update({k:boolean(row[k]) for k in BOOLS})
    need(result['payload_bits']==BITS[axis(row['case_id'])[0]] and
         0<=result['payload_errors']<=result['payload_bits'],'Wrong BER denominator/error count')
    need(result['syndrome']>=0 and result['iterations_run']>=0,'Negative scientific count')
    need(result['false_accept']==(result['strict_accepted'] and result['payload_errors']>0),'Wrong false acceptance')
    need(result['strict_accepted']==(result['crc_valid'] and result['syndrome']==0 and result['known_bits_valid']),
         'Strict acceptance differs from CRC/parity/known bits')
    return result
def totals(rows):
    return dict(cases=len(rows),payload_bits=sum(r['payload_bits'] for r in rows),
                payload_errors=sum(r['payload_errors'] for r in rows),
                exact_payloads=sum(r['payload_errors']==0 for r in rows),
                strict_successes=sum(r['strict_accepted'] for r in rows),false_accepts=sum(r['false_accept'] for r in rows))
def csv_rows(data): return list(csv.DictReader(io.StringIO(data.decode())))
def write_csv(path,rows):
    with Path(path).open('w',newline='') as stream:
        writer=csv.DictWriter(stream,fieldnames=list(rows[0]));writer.writeheader();writer.writerows(rows)
def write_json(path,value):
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(value,indent=2,sort_keys=True,allow_nan=False)+'\n')
def archive(data):
    result={}
    with tarfile.open(fileobj=io.BytesIO(data),mode='r:*') as tf:
        for member in tf:
            p=PurePosixPath(member.name)
            need(not p.is_absolute() and '..' not in p.parts,'Unsafe archive path')
            if member.isdir():continue
            need(member.isfile() and member.name not in result,'Linked or duplicate archive entry')
            result[member.name]=tf.extractfile(member).read()
    return result
def write_archive(path,entries):
    with Path(path).open('wb') as raw,gzip.GzipFile(fileobj=raw,filename='',mode='wb',mtime=0) as z:
        with tarfile.open(fileobj=z,mode='w') as tf:
            for name,data in sorted(entries.items()):
                p=PurePosixPath(name);need(not p.is_absolute() and '..' not in p.parts,'Unsafe archive name')
                member=tarfile.TarInfo(name);member.size=len(data);member.mode=0o644;member.mtime=0
                tf.addfile(member,io.BytesIO(data))
def scientific_binary(path):
    name=str(path).lower()
    return any(name.endswith(ext) for ext in ('.jls','.jls.gz','.bin','.mat','.npz','.npy','.wav','.h5',
        '.dll','.dylib','.ji','.pyc','.pyd','.o','.a')) or re.search(r'\.so(?:\.[0-9]+)*$',name) is not None

def verify_receipt(receiver,index,rb,mb,run_sha,source,expected,local=False):
    rec,mark=toml(rb),toml(mb);case=population()[index-1];p,c,s,f=axis(case)
    need(rec['case_id']==mark['case_id']==case and rec['status']=='complete' and
         rec['numerical_status']=='passed','Incomplete or foreign receipt')
    need(rec['population_case_index']==index and rec['rate']=='1/2' and
         rec['run_sha256']==mark['run_sha256']==run_sha and rec['source_commit']==source,'Case/run/source binding')
    need(mark['receipt_sha256']==sha(rb) and mark['state_sha256']==rec['state_sha256'],'Receipt/marker/state hash binding')
    need(rec['state_persisted_before_payload_scoring'] is True,'State must precede payload scoring')
    actual=rec['input_identity']
    need((actual['case_id'],actual['pilot_id'],actual['capture'],actual['hydrophone'],actual['snr_db'],actual['frame'])==
         (case,p,c,2,s,f) and actual['graph_sha256']==GRAPH,'Physical axes/graph changed')
    for key in MATCH: need(actual[key]==expected[key],f'Physical input differs at {case}: {key}')
    m=metrics(rec);cfg=rec['configuration']
    if receiver=='daria':
        need(m['iterations_run']==50 and cfg['formula']=='2log1p(E/2)' and cfg['weight_formula']=='2/(2+E)' and
             cfg['iterations']==50 and cfg['early_stop_on_accepted'] is False and
             cfg['channel_kkt_tolerance']==cfg['nonincrease_tolerance']==1e-10 and
             cfg['coordinate']==dict(beta=.8,rho=3.,channel_anchor_weight=4.,channel_smoothness_weight=.2,
                                     expected_variance_weight=1.),'DARIA scientific schedule/objective changed')
    else:
        need(rec['receiver'] in ('IRIS-BP','iris') and cfg['receiver']=='IRIS-BP' and cfg['N']==1024 and
             cfg['rate']=='1/2' and cfg['code_n']==10200 and cfg['code_k']==5100 and cfg['optimized'] is True and
             cfg['baseline_likelihood']=='legacy' and cfg['native_strict_early_stopping'] is True and
             cfg['native_parameters']==PARAMETERS,'IRIS native scientific profile changed')
        need(1<=rec['decoder_calls']<=4 and 0<=m['iterations_run']<=8*rec['decoder_calls'] and
             rec['feedback_updates']==rec['decoder_calls']-1 and 0<=rec['selected_round']<rec['decoder_calls'],
             'IRIS native work bounds changed')
        need(rec['state_lossless_readback_verified'] is True and rec['canonical_five_hashes_agree'] is True,
             'IRIS persistence/input proof missing')
    if local:
        new=index>=8988
        need(rec['receiver']==receiver and rec['case_index']==mark['case_index']==index and
             rec['lossless_readback'] is True and rec['N']==1024 and rec['hydrophone']==2,'Local scope/readback')
        for key in ('input_origin','newly_registered_case','recovered_preexisting_identity'):
            need(rec[key]==actual[key]==expected[key],'Input origin differs')
        need(actual['newly_registered_case'] is new and actual['recovered_preexisting_identity'] is not new and
             actual['prospective_new_inputs'] is new and actual['historical_reference_equivalence_claimed'] is not new,
             '715 recovered /37 new provenance differs')
        need(rec['native_optimized_exact'] is (index in (START[receiver],START[receiver]+1)),'Native preflight scope differs')
        if receiver=='iris' and rec['native_optimized_exact']:
            need(rec['native_bp_scratch_exact'] and rec['native_full_raw_exact'],'IRIS full-state native preflight missing')
    return rec,m

def frame(receiver,index,rec,m,rb,mb,segment,archive_path,receipt_member,marker_member,local):
    p,c,s,f=axis(rec['case_id']);identity=rec['input_identity'];new=index>=8988
    return dict(case_id=rec['case_id'],population_case_index=index,pilot_id=p,capture=c,hydrophone=2,snr_db=s,frame=f,
                **m,state_sha256=rec['state_sha256'],state_bytes=rec.get('state_bytes',''),receipt_sha256=sha(rb),
                completion_marker_sha256=sha(mb),run_sha256=rec['run_sha256'],source_commit=rec['source_commit'],
                input_sha256=rec['input_sha256'],word_sha256=rec['word_sha256'],
                **{k:identity[k] for k in MATCH if k!='payload_bits'},graph_sha256=identity['graph_sha256'],
                input_identity_configuration_sha256=identity.get('configuration_sha256',''),
                recorded_runtime_configuration_sha256=identity.get('recorded_runtime_configuration_sha256',''),
                input_origin=identity.get('input_origin','previously_published_h2_physical_input'),
                newly_registered_input=new,recovered_preexisting_input=(local and not new),
                historical_input_identity=new is False,segment=segment,
                state_rehashed_this_export=local,state_verification_scope=('fresh_local_saved_state_sha256' if local else
                    'exact_published_receipts_and_publisher_saved_state_audit'),
                receipt_archive=archive_path,receipt_member=receipt_member,marker_member=marker_member)

def reconstruct(root):
    """Portable raw-receipt reconstruction used independently by the verifier."""
    root=Path(root);ids=population();historical=load(root/'evidence/inputs/historical-reference.toml')['cases']
    late=load(root/'evidence/inputs/reference.toml')['cases']
    expected=dict(historical);need(len(expected)==8272,'Historical reference scope')
    need(set(late)==set(ids[8272:]),'Late physical input reference scope');expected.update(late)
    need(set(expected)==set(ids),'Physical reference coverage')
    result={'daria':[],'iris':[]};source_maps={}
    for label,receiver,_,first,last in PREFIX:
        base=root/'evidence/published'/label;run_data=(base/'run.toml').read_bytes();run=toml(run_data)
        source=OLD_DARIA if receiver=='daria' else SCIENCE['iris']
        need(run['source_commit']==source and run['rate']=='1/2' and run['hydrophone']==2,'Published native run scope')
        name='receipts.tar.gz' if receiver=='daria' else 'receipts-and-markers.tar.gz'
        data=archive((base/name).read_bytes());want={f'{kind}/{case}.toml' for kind in ('cases','case_completion') for case in ids[first-1:last]}
        need(set(data)==want,'Published raw receipt archive complete range')
        csvdata=csv_rows((base/('frames.csv' if receiver=='daria' else 'cases.csv')).read_bytes())
        need([x['case_id'] for x in csvdata]==ids[first-1:last],'Published CSV case coverage')
        before=len(result[receiver])
        for index,oldrow in enumerate(csvdata,first):
            case=ids[index-1];rn=f'cases/{case}.toml';mn=f'case_completion/{case}.toml'
            rec,m=verify_receipt(receiver,index,data[rn],data[mn],sha(run_data),source,expected[case])
            need(metrics(oldrow)==m and oldrow['receipt_sha256']==sha(data[rn]) and oldrow['state_sha256']==rec['state_sha256'] and
                 oldrow['word_sha256']==rec['word_sha256'] and oldrow['input_sha256']==rec['input_sha256'],
                 'Published CSV does not match original raw receipt')
            result[receiver].append(frame(receiver,index,rec,m,data[rn],data[mn],label,
                f'evidence/published/{label}/{name}',rn,mn,False))
        summary=document(base/('snapshot.json' if receiver=='daria' else 'summary.json'))
        t=totals(result[receiver][before:])
        need(summary['completed_cases']==last-first+1 and summary['run_sha256']==sha(run_data) and
             all(summary[k]==v for k,v in t.items() if k!='cases'),'Published totals differ')
        need(summary.get('case_state_hashes_verified',summary.get('state_files_verified'))==last-first+1,
             'Published prior state audit coverage missing')
        source_maps[label]=run['sources']
    data=archive((root/'receipts-and-markers.tar.gz').read_bytes())
    want={f'{receiver}/{kind}/{case}.toml' for receiver in START for kind in ('cases','completion') for case in ids[START[receiver]-1:]}
    need(set(data)==want,'Local789 receipt/marker archive coverage')
    for receiver in START:
        run_data=(root/f'evidence/current/control/{receiver}/run.toml').read_bytes();run=toml(run_data)
        need(run['receiver']==receiver and run['source_commit']==SCIENCE[receiver] and run['case_start']==START[receiver] and
             run['case_end']==9024 and run['preserved_completed_cases']==START[receiver]-1,'Local run scope')
        for index in range(START[receiver],9025):
            case=ids[index-1];rn=f'{receiver}/cases/{case}.toml';mn=f'{receiver}/completion/{case}.toml'
            rec,m=verify_receipt(receiver,index,data[rn],data[mn],sha(run_data),SCIENCE[receiver],late[case],True)
            result[receiver].append(frame(receiver,index,rec,m,data[rn],data[mn],'local-final-tail',
                'receipts-and-markers.tar.gz',rn,mn,True))
        need([r['case_id'] for r in result[receiver]]==ids,'Complete ordered population9024')
        need(totals(result[receiver])['payload_bits']==38989696,'Complete physical denominator')
        source_maps[receiver+'-local-scientific']=load(root/f'evidence/current/{receiver}-scientific-source-run.toml')['sources']
    for a,b in zip(result['daria'],result['iris']):
        need(a['case_id']==b['case_id'] and all(a[k]==b[k] for k in MATCH),'Receivers did not consume same physical input identity')
    return result,source_maps

def aggregate(rows,cell):
    groups=defaultdict(list)
    for row in rows:
        key=(row['pilot_id'],row['capture'],row['snr_db']) if cell else (row['pilot_id'],row['snr_db'])
        groups[key].append(row)
    result=[]
    for key,group in sorted(groups.items()):
        need(len(group)==(47 if cell else 188),'Incomplete aggregation group')
        axes=dict(pilot_id=key[0],snr_db=key[-1])
        if cell:axes['capture']=key[1]
        t=totals(group)
        result.append(dict(**axes,**t,ber=t['payload_errors']/t['payload_bits'],complete=True,
            newly_registered_input_cases=sum(r['newly_registered_input'] for r in group),
            recovered_preexisting_input_cases=sum(r['recovered_preexisting_input'] for r in group)))
    need(len(result)==(192 if cell else 48),'Incorrect aggregate count')
    return result
