#!/usr/bin/env python3
"""Check, validate and publish the Receiver 6/7 assignment; launch needs authorization."""
import argparse
from collections import Counter
import datetime as dt
import hashlib
import importlib.util
import itertools
import json
import math
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PLAN = Path(__file__).with_name('plan.json')
RECEIVERS = ('receiver6', 'receiver7')
CONFIGS = ('n1024-p025', 'n1024-p05', 'n1024-p075', 'n1024-p12', 'n1024-p15')
OWNERS = {'gabiel-ThinkPad-L440':1, 'DESKTOP-18TO2OC':2, 'DESKTOP-BIIAJA2':3}
_spec = importlib.util.spec_from_file_location('receiver67_reference', ROOT/'experiments/two_lfm/receiver5_queue.py')
reference = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(reference)
_spec = importlib.util.spec_from_file_location('receiver67_aggregate', ROOT/'experiments/two_lfm/publish_incremental.py')
publication = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(publication)
aggregate_rows = publication.aggregate_rows
read_json, write_json, sha, read_rows, require = (reference.read_json, reference.write_json,
                                               reference.sha, reference.read_rows, reference.require)
HASH_FIELDS = reference.HASH_FIELDS
PAIR_FIELDS = reference.PAIR_FIELDS


def load_plan(path=PLAN):
    plan = read_json(path)
    check_plan(plan)
    return plan


def check_plan(plan):
    require(plan['study']=='receiver67_n1024' and plan['report']=='N1024R3.pdf', 'wrong study')
    require(plan['receivers']==list(RECEIVERS), 'only Receivers 6 and 7 may run')
    require(isinstance(plan['launch_authorized'],bool), 'launch authorization must be explicit')
    expected=set(itertools.product(CONFIGS,range(1,5),range(1,4)))
    actual=[(j['configuration'],j['capture'],j['hydrophone']) for j in plan['jobs']]
    require(len(actual)==len(set(actual))==60 and set(actual)==expected, 'wrong job matrix')
    require(len({j['id'] for j in plan['jobs']})==60, 'duplicate job IDs')
    for job in plan['jobs']:
        require(job['receivers']==list(RECEIVERS), 'job contains another receiver')
        require(OWNERS.get(job['machine'])==job['hydrophone'], 'wrong machine assignment')
    require(plan['frames']==47 and plan['snr_db']==list(range(0,31,2)), 'wrong frame/SNR matrix')
    require(plan['receiver_evaluations']==90240 and plan['shared_cases']==45120, 'wrong evaluation count')
    require((plan['nfft'],plan['cp'],plan['ldpc_n'],plan['ldpc_k'],plan['ldpc_npc'],
             plan['ofdm_symbols'],plan['packet_samples'])==(1024,512,10200,2550,14,5,9600), 'wrong archived geometry')
    require({a['machine']:a['hydrophone'] for a in plan['assignments']}==OWNERS, 'wrong assignments')
    require(all(a['jobs']==20 and a['receiver_evaluations']==30080 for a in plan['assignments']), 'wrong owner counts')


def select_cases(rows):
    selected=reference.select_cases(rows)
    for frame in range(1,48):
        group=[r for r in selected if int(r['frame'])==frame]
        for field in ('snapshot','payload_seed','noise_seed','payload_sha256','transmitted_sha256',
                      'replayed_sha256','reference_power','payload_bits'):
            require(len({r[field] for r in group})==1, f'frame replay field changes across SNR: {frame} {field}')
    return selected


def reference_rows(job,root=ROOT):
    cases,manifest=reference.reference_rows(job,root)
    require(all(int(r['capture'])==job['capture'] and int(r['hydrophone'])==job['hydrophone'] for r in cases), 'reference row path differs')
    modem=manifest['configuration']['modem']
    require((modem['np'],modem['ldpc_n'],modem['ldpc_k'],modem['ldpc_npc'],
             modem['frame_ofdm_symbols'],modem['frame_duration_s'])==(512,10200,2550,14,5,1), 'wrong reference geometry')
    require(modem['partial_fft_combiner']=='anchored' and modem['partial_fft_parts']==4, 'wrong reference combiner')
    return select_cases(read_rows(root/job['reference_job']/'frames.csv')),manifest


def prepare_cases(job,destination,root=ROOT,authorized=False):
    reference_rows(job,root)
    reference.prepare_cases(job,destination,root)
    path=Path(destination)
    path.write_text('launch_authorized = '+str(bool(authorized)).lower()+'\n'+path.read_text(),encoding='utf-8')


def check_sources(plan,root=ROOT):
    require(bool(plan['source_sha256']), 'source hashes must be pinned before this queue is ready')
    for name,digest in plan['source_sha256'].items():
        path=root/name
        require(path.is_file(), 'missing pinned source: '+name)
        actual=hashlib.sha256(path.read_bytes().replace(b'\r\n',b'\n')).hexdigest()
        require(actual==digest, 'source differs from assignment: '+name)


def check_result_row(row,original,*,cross_platform=False):
    require(row['receiver'] in RECEIVERS, 'result contains another receiver')
    require(all(row.get('reference_'+field)==original[field] for field in HASH_FIELDS), 'missing or wrong reference sample hash')
    require(row.get('sample_hashes_match') in ('true','false'), 'sample identity flag required')
    reference.check_result_row(dict(row,receiver='receiver5'),original,cross_platform=cross_platform)


def result_folder(job,plan=None,root=ROOT):
    plan=load_plan() if plan is None else plan
    owner=next(a for a in plan['assignments'] if a['machine']==job['machine'])
    return root/owner['package_root']/'jobs'/job['id']


def artifact(folder,relative):
    path=(folder/relative).resolve()
    require(folder.resolve() in path.parents, 'artifact escapes result directory')
    require(path.is_file() and not (folder/relative).is_symlink(), 'missing regular artifact: '+relative)
    return path


def source_name(archive):
    prefixes={'source/JunaCore/':'JunaCore/', 'source/experiment/':'experiments/red12_four_receivers/',
              'source/receiver67_n1024/':'experiments/receiver67_n1024/',
              'source/two_lfm/':'experiments/two_lfm/',
              'source/receiver_diagnostics/':'experiments/receiver_diagnostics/'}
    for prefix,target in prefixes.items():
        if archive.startswith(prefix): return target+archive[len(prefix):]
    return None


def validate_result(folder,job,root=ROOT,plan=None,verify_inputs=False):
    folder=Path(folder);plan=load_plan() if plan is None else plan
    cases,original=reference_rows(job,root);by_case={reference.key(r):r for r in cases}
    manifest=read_json(artifact(folder,'manifest.json'));done=read_json(artifact(folder,'completion.json'))
    require(manifest['study']=='receiver67_n1024' and manifest['scope']=='full', 'wrong result study/scope')
    matrix=manifest['matrix']
    require(matrix['receivers']==list(RECEIVERS) and matrix['capture']==job['capture'] and
            matrix['hydrophone']==job['hydrophone'] and matrix['frame_indices']==list(range(1,48)) and
            matrix['snr_db']==list(range(0,31,2)) and matrix['frame_rows']==1504, 'wrong result matrix')
    require(manifest['reference_job']==job['id'] and manifest['reference_hashes']==job['reference_hashes'], 'wrong reference assignment')
    require(manifest['reference_kernel']==original['environment']['kernel'], 'reference platform differs')
    require(manifest['environment']['julia']=='1.12.6' and manifest['environment']['threads']==1, 'wrong runtime')
    cross_platform=manifest['environment']['kernel']!=original['environment']['kernel']
    require(done['status']=='complete' and done['frame_rows']==1504 and done['aggregate_rows']==32, 'incomplete result matrix')
    for stem,ext in (('frames','csv'),('aggregate','csv'),('manifest','json')):
        require(sha(artifact(folder,f'{stem}.{ext}'))==done[stem+'_sha256'], 'result hash differs: '+stem)
    require(sha(artifact(folder,'config.toml'))==job['reference_hashes']['config.toml']==manifest['configuration_sha256'], 'configuration changed')
    require(sha(artifact(folder,'reference_cases.toml'))==manifest['reference_cases_sha256'], 'reference cases changed')
    entries=manifest['source']['files']+manifest['frontend_source']+manifest['environment']['files']
    require(manifest['source']['files'] and len(manifest['environment']['files'])==2, 'missing source/environment evidence')
    pinned={}
    for entry in entries:
        path=artifact(folder,entry['archive'])
        require(sha(path)==entry['sha256'], 'runtime source/environment hash differs')
        name=source_name(entry['archive'])
        if name is not None: pinned[name]=hashlib.sha256(path.read_bytes().replace(b'\r\n',b'\n')).hexdigest()
    require(bool(plan['source_sha256']), 'source hashes are not pinned')
    for name,digest in plan['source_sha256'].items():
        require(pinned.get(name)==digest, 'runtime source differs from assignment: '+name)
    inputs=manifest['inputs']
    require(len(inputs)==4 and {x['capture'] for x in inputs}==set(range(1,5)), 'wrong input matrix')
    for item in inputs:
        require(item['sha256']==plan['input_sha256'][f"red_{item['capture']}.mat"] and item['bytes']>0, 'input identity differs')
        if verify_inputs:
            path=Path(item['path'])
            require(path.is_file() and not path.is_symlink() and sha(path)==item['sha256'], 'input file changed')
    rows=read_rows(folder/'frames.csv')
    expected=set(itertools.product(by_case,RECEIVERS))
    require(len(rows)==1504 and {(reference.key(r),r['receiver']) for r in rows}==expected, 'incomplete or duplicate result matrix')
    pairs={}
    for row in rows:
        k=reference.key(row);check_result_row(row,by_case[k],cross_platform=cross_platform)
        pairs.setdefault(k,[]).append(row)
        trace_path=artifact(folder,row['receiver_trace'])
        require(sha(trace_path)==row['receiver_trace_sha256'], 'receiver trace hash differs')
        if row['status']=='decoded':
            trace=read_json(trace_path)
            require(isinstance(trace,list) and len(trace)==1 and trace[0]['mode']==row['receiver'] and
                    trace[0].get('baseline_likelihood')=='pilot_variance' and trace[0].get('variance_combiner')=='fixed' and
                    trace[0].get('fallback_used') is False and trace[0].get('ldpc_scope')=='frame' and
                    trace[0].get('frontend')==('standard' if row['receiver']=='receiver6' else 'pfft') and
                    trace[0].get('decoder_calls')==1 and trace[0].get('codewords')==1, 'wrong receiver execution trace')
    for k,group in pairs.items():
        for field in HASH_FIELDS+('acquired','timing_samples','time_scale','frequency_offset_hz'):
            require(len({r[field] for r in group})==1, f'new receivers are unpaired: {k} {field}')
    expected_aggregate={(float(r['snr_db']),r['receiver']):r for r in aggregate_rows(rows,['snr_db','receiver'])}
    aggregates=read_rows(folder/'aggregate.csv')
    require(len(aggregates)==32 and {(float(r['snr_db']),r['receiver']) for r in aggregates}==set(expected_aggregate), 'wrong aggregate matrix')
    for row in aggregates:
        for field,value in expected_aggregate[(float(row['snr_db']),row['receiver'])].items():
            if field=='receiver' or value=='': require(row[field]==value, 'aggregate differs: '+field)
            else: require(math.isfinite(float(row[field])) and abs(float(row[field])-float(value))<1e-9, 'aggregate differs: '+field)
    exact=sum(all(r.get('sample_hashes_match','true')=='true' for r in group) for group in pairs.values())
    return {'job_id':job['id'],'status':'validated','scope':'full','receivers':list(RECEIVERS),
            'receiver_evaluations':1504,'paired_cases':752,'exact_sample_cases':exact,'cross_platform_cases':752-exact,
            'frames_sha256':done['frames_sha256'],'source_and_input_identities_validated':True,
            'local_input_files_hashed':verify_inputs}


def launch(plan,output,data,julia,machine=None):
    require(plan.get('launch_authorized') is True, 'Receiver 6/7 launch is not authorized; queue only')
    require(plan['status']=='queued' and not (PLAN.parent/'STOP.json').exists(), 'Receiver 6/7 queue is disabled')
    machine=socket.gethostname() if machine is None else machine
    owner=next((a for a in plan['assignments'] if a['machine'].lower()==machine.lower()),None)
    require(owner is not None and socket.gethostname().lower()==owner['machine'].lower(), 'assignment belongs to another machine')
    check_plan(plan);check_sources(plan)
    output=Path(output).resolve();data=Path(data).resolve()
    require(not output.exists() and output!=ROOT and ROOT not in output.parents, 'use a new external output directory')
    for name,digest in plan['input_sha256'].items():
        path=data/name
        require(path.is_file() and not path.is_symlink() and sha(path)==digest, 'input differs: '+name)
    jobs=[dict(j,status='queued') for j in plan['jobs'] if j['machine']==owner['machine']]
    for job in jobs: reference_rows(job)
    output.mkdir(parents=True);source=output/'source'/'JunaV2';source.mkdir(parents=True)
    tracked=subprocess.check_output(['git','ls-files','-z'],cwd=ROOT).decode().split('\0')
    names=set(tracked)|set(plan['source_sha256'])|{str(p.relative_to(ROOT)) for p in PLAN.parent.glob('*') if p.is_file()}
    for name in sorted(filter(None,names)):
        if name.startswith('paper/') or '/results/' in name: continue
        origin=ROOT/name
        if not origin.is_file():continue
        destination=source/name;destination.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(origin,destination)
    check_sources(plan,source)
    revision=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    dirty=subprocess.check_output(['git','status','--porcelain=v1','--untracked-files=all'],cwd=ROOT,text=True)
    state={'study':plan['study'],'status':'preparing','machine':owner['machine'],'receivers':list(RECEIVERS),
           'source_commit':revision,'source_dirty_state':dirty,'plan_sha256':sha(PLAN),'jobs':jobs,
           'created_utc':dt.datetime.now(dt.timezone.utc).isoformat()}
    write_json(output/'queue.json',state)
    environment=output/'environment';environment.mkdir()
    shutil.copy2(source/'experiments/receiver_diagnostics/Project.toml',environment/'Project.toml')
    env=dict(os.environ,JULIA_NUM_THREADS='1',OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',
             JUNA_CORE_ROOT=str(source/'JunaCore'),JUNA_TWO_LFM_SOURCE_COMMIT=revision,
             JUNA_TWO_LFM_SOURCE_DIRTY=dirty,JUNA_RECEIVER67_LAUNCH_AUTHORIZED='true')
    try:
        with (output/'setup.log').open('w') as log:
            subprocess.run([julia,'--startup-file=no',f'--project={environment}','-e',
                'using Pkg; Pkg.develop(path=ARGS[1]); Pkg.instantiate()',str(source/'JunaCore')],
                env=env,stdout=log,stderr=subprocess.STDOUT,check=True)
        state['status']='running'
        for job in jobs:
            require(read_json(PLAN).get('launch_authorized') is True and not (PLAN.parent/'STOP.json').exists(), 'Receiver 6/7 stop requested')
            ref=output/'references'/job['id'];ref.mkdir(parents=True)
            shutil.copy2(ROOT/job['reference_job']/'config.toml',ref/'config.toml')
            prepare_cases(job,ref/'cases.toml',authorized=True)
            job['status']='running';write_json(output/'queue.json',state)
            target=output/'results'/job['id']
            command=[julia,'--startup-file=no',f'--project={environment}',str(source/'experiments/receiver67_n1024/run.jl'),
                     str(ref/'config.toml'),str(ref/'cases.toml'),str(data),str(target)]
            with (output/(job['id']+'.log')).open('w') as log:
                subprocess.run(command,env=env,stdout=log,stderr=subprocess.STDOUT,check=True)
                receipt=validate_result(target,job,plan=plan,verify_inputs=True)
                log.write(json.dumps(receipt)+'\n')
            job['status']='validated';job['finished_utc']=dt.datetime.now(dt.timezone.utc).isoformat()
            write_json(output/'queue.json',state)
        state['status']='complete'
    except BaseException as exc:
        state['status']='failed';state['error']=str(exc)
        for job in jobs:
            if job['status']=='running':job['status']='failed'
        raise
    finally:write_json(output/'queue.json',state)


def publish(plan,run_root):
    run_root=Path(run_root);state=read_json(run_root/'queue.json')
    require(state['study']==plan['study'] and state['receivers']==list(RECEIVERS), 'wrong queue')
    owner=next(a for a in plan['assignments'] if a['machine']==state['machine'])
    package=ROOT/owner['package_root'];receipts=[]
    selected={j['id'] for j in state['jobs'] if j['status']=='validated'}
    for job in plan['jobs']:
        if job['id'] not in selected:continue
        require(job['machine']==state['machine'], 'result belongs to another owner')
        src=run_root/'results'/job['id'];receipt=validate_result(src,job,plan=plan,verify_inputs=True)
        manifest=read_json(src/'manifest.json');rows=read_rows(src/'frames.csv')
        names={'config.toml','reference_cases.toml','frames.csv','aggregate.csv','manifest.json','completion.json'}
        names.update(r['receiver_trace'] for r in rows)
        names.update(e['archive'] for e in manifest['source']['files']+manifest['frontend_source']+manifest['environment']['files'])
        target=result_folder(job,plan);target.mkdir(parents=True,exist_ok=True)
        for name in names:
            destination=target/name;destination.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(artifact(src,name),destination)
        validate_result(target,job,plan=plan)
        receipts.append(receipt)
    require(receipts, 'no validated full jobs to publish')
    write_json(package/'queue.json',state);write_json(package/'validation.json',receipts)
    write_json(package/'verification.json',{'status':state['status'],'published_jobs':len(receipts),'expected_jobs':20,
        'receiver_evaluations':1504*len(receipts),'receivers':list(RECEIVERS),'external_run_root':str(run_root)})
    (package/'.gitattributes').write_text('* -text\n')
    publication.write_sha256sums(package)
    print(json.dumps({'published_jobs':len(receipts),'package':str(package)}))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    group=parser.add_mutually_exclusive_group();group.add_argument('--run',action='store_true');group.add_argument('--publish',action='store_true')
    parser.add_argument('--output',type=Path);parser.add_argument('--data-dir',type=Path);parser.add_argument('--julia',default='julia')
    args=parser.parse_args();plan=load_plan()
    if args.run:
        require(plan['launch_authorized'], 'Receiver 6/7 launch is not authorized; queue only')
        require(args.output is not None and args.data_dir is not None, '--run needs --output and --data-dir')
        launch(plan,args.output,args.data_dir,args.julia)
    elif args.publish:
        require(args.output is not None, '--publish needs the external --output')
        publish(plan,args.output)
    else:
        check_sources(plan)
        for job in plan['jobs']:reference_rows(job)
        print(json.dumps({'status':'queued','launch_authorized':plan['launch_authorized'],'launched':False,
                          'jobs':60,'receivers':list(RECEIVERS),'receiver_evaluations':90240,
                          'assignments':[{k:a[k] for k in ('machine','hydrophone','jobs')} for a in plan['assignments']]},indent=2))


if __name__=='__main__':main()
