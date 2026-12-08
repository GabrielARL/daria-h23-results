#!/usr/bin/env python3
"""Check, run, validate and publish the queued Receiver 5 comparison."""
import argparse
from collections import Counter
import csv
import datetime as dt
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import shutil
import socket
import subprocess

ROOT = Path(__file__).resolve().parents[2]
PLAN = Path(__file__).with_name('receiver5_n1024_jobs.json')
CONFIGS = ('n1024-p025','n1024-p05','n1024-p075','n1024-p12','n1024-p15')
REUSED = ('standard','partial_fft','receiver3','receiver4')
HASH_FIELDS = ('payload_sha256','transmitted_sha256','replayed_sha256',
               'noise_sha256','received_sha256','corrected_sha256')
INT_FIELDS = ('capture','hydrophone','frame','snapshot','payload_seed','noise_seed',
              'payload_bits','transmit_samples','received_samples')
FLOAT_FIELDS = ('snr_db','transmit_seconds','reference_power','noise_power',
                'timing_samples','time_scale','frequency_offset_hz')
PAIR_FIELDS = HASH_FIELDS + INT_FIELDS + FLOAT_FIELDS + ('acquired','trace_sha256')
RESULT_FILES = ('config.toml','reference_cases.toml','frames.csv','aggregate.csv',
                'manifest.json','completion.json')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def write_json(path, value):
    path = Path(path)
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(value,indent=2)+'\n',encoding='utf-8')
    temporary.replace(path)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def read_rows(path):
    with Path(path).open(newline='',encoding='utf-8') as f:
        return list(csv.DictReader(f))


def key(row):
    return int(row['frame']),float(row['snr_db'])


def check_plan(plan):
    require(plan['receivers']==['receiver5'],'queue must run only Receiver 5')
    expected = set(itertools.product(CONFIGS,range(1,5),range(1,4)))
    actual = [(j['configuration'],j['capture'],j['hydrophone']) for j in plan['jobs']]
    require(len(actual)==len(set(actual))==60 and set(actual)==expected,'queue matrix differs')
    require(len({j['id'] for j in plan['jobs']})==60,'duplicate job IDs')
    require(all(j['ici_half_width']==1 for j in plan['jobs']),'queue must retain K=1')
    require(all(j['receivers']==['receiver5'] for j in plan['jobs']),'job contains another receiver')
    require(plan['frames']==47 and plan['snr_db']==list(range(0,31,2)),'wrong frame/SNR matrix')
    require(plan['receiver_evaluations']==60*47*16,'wrong evaluation count')


def select_cases(rows):
    groups = {}
    for row in rows:
        groups.setdefault(key(row),[]).append(row)
    expected = set(itertools.product(range(1,48),range(0,31,2)))
    require(set(groups)==expected,'reference has missing or extra cases')
    selected = []
    for k, group in sorted(groups.items()):
        require(len(group)==4 and {r['receiver'] for r in group}==set(REUSED),'reference receiver matrix differs')
        for field in PAIR_FIELDS:
            require(len({r[field] for r in group})==1,f'unpaired reference: {k} {field}')
        selected.append(next(r for r in group if r['receiver']=='standard'))
    return selected


def reference_rows(job, root=ROOT):
    folder = root/job['reference_job']
    for name,digest in job['reference_hashes'].items():
        require(sha(folder/name)==digest,f'reference changed: {folder/name}')
    manifest,done = read_json(folder/'manifest.json'),read_json(folder/'completion.json')
    require(done['status']=='complete' and manifest['scope']=='full','reference is incomplete')
    for stem,ext in (('frames','csv'),('aggregate','csv'),('manifest','json')):
        require(done[stem+'_sha256']==job['reference_hashes'][stem+'.'+ext],'reference receipt hash differs')
    matrix = manifest['matrix']
    require(matrix['capture']==job['capture'] and matrix['hydrophone']==job['hydrophone'],'reference path differs')
    require(matrix['frame_indices']==list(range(1,48)) and matrix['snr_db']==list(range(0,31,2)),
            'reference frame/SNR matrix differs')
    require(manifest['configuration']['modem']['nc']==1024 and
            manifest['configuration']['modem']['joint_ici_half_width']==1,'reference N or K differs')
    require(manifest['configuration_sha256']==job['reference_hashes']['config.toml'],'reference config differs')
    return select_cases(read_rows(folder/'frames.csv')),manifest


def check_predecessor(queue,receipts,expected_jobs):
    require(queue['status']=='complete','owner has not completed its N2048 queue')
    jobs = queue['jobs']
    require(len(jobs)==20 and {j['id'] for j in jobs}==set(expected_jobs),'wrong N2048 predecessor jobs')
    require(all(j['status']=='validated' for j in jobs),'N2048 predecessor jobs remain unfinished')
    good = {r['job_id'] for r in receipts if r.get('status')=='validated' and
            r.get('scope')=='full' and r.get('receiver_evaluations')==3008}
    require(set(expected_jobs)<=good,'N2048 validation receipts are incomplete')


def remote_predecessor(plan):
    prefix = plan['predecessor']['package_root']
    ref = 'origin/main'
    def blob(name):
        return subprocess.check_output(['git','show',f'{ref}:{prefix}/{name}'],cwd=ROOT,stderr=subprocess.DEVNULL)
    queue = json.loads(blob('queue.json'))
    receipts = [json.loads(line) for line in blob('validation.log').decode().splitlines() if line.strip()]
    expected = plan['predecessor']['expected_jobs']
    check_predecessor(queue,receipts,expected)
    for jid in expected:
        done = json.loads(blob(f'jobs/{jid}/completion.json'))
        require(done['status']=='complete' and done['frame_rows']==3008 and done['aggregate_rows']==64,
                f'incomplete published predecessor {jid}')
        for stem,ext in (('frames','csv'),('aggregate','csv'),('manifest','json')):
            require(hashlib.sha256(blob(f'jobs/{jid}/{stem}.{ext}')).hexdigest()==done[stem+'_sha256'],
                    f'published predecessor hash differs: {jid}/{stem}')


def check_sources(plan, root=ROOT):
    for name,digest in plan['source_sha256'].items():
        actual = hashlib.sha256((root/name).read_bytes().replace(b'\r\n',b'\n')).hexdigest()
        require(actual==digest,f'source differs from Receiver 5 assignment: {name}')


def prepare_cases(job,destination,root=ROOT):
    rows,manifest = reference_rows(job,root)
    lines = [f'job_id = {json.dumps(job["id"])}',f'capture = {job["capture"]}',
             f'hydrophone = {job["hydrophone"]}',
             f'reference_kernel = {json.dumps(manifest["environment"]["kernel"])}','[reference_hashes]']
    lines += [f'{json.dumps(k)} = {json.dumps(v)}' for k,v in job['reference_hashes'].items()]
    for row in rows:
        lines += ['','[[cases]]']
        for field in PAIR_FIELDS:
            value = row[field]
            if field in INT_FIELDS: value = int(value)
            elif field in FLOAT_FIELDS: value = float(value)
            elif field=='acquired': value = value=='true'
            lines.append(f'{field} = {json.dumps(value)}')
    Path(destination).write_text('\n'.join(lines)+'\n',encoding='utf-8')


def check_result_row(row,reference,*,cross_platform=False):
    require(row['receiver']=='receiver5','result contains another receiver')
    for field in PAIR_FIELDS:
        target = 'reference_trace_sha256' if field=='trace_sha256' else field
        # A row supplied directly by a test can still carry the original name.
        value = row.get(target,row.get(field))
        if field in HASH_FIELDS:
            require(row.get('reference_'+field,reference[field])==reference[field],'wrong reference hash')
            require(len(value)==64 and all(c in '0123456789abcdef' for c in value),'invalid sample hash')
            require(cross_platform and field!='payload_sha256' or value==reference[field],
                    f'pairing changed: {field}')
        elif field in ('reference_power','noise_power'):
            require(math.isclose(float(value),float(reference[field]),rel_tol=1e-12,abs_tol=1e-30),
                    f'replay power differs: {field}')
        elif field in FLOAT_FIELDS:
            require(float(value)==float(reference[field]),f'pairing changed: {field}')
        else:
            require(str(value)==str(reference[field]),f'pairing changed: {field}')
    exact = all(row[field]==reference[field] for field in HASH_FIELDS)
    require(row.get('sample_hashes_match',str(exact).lower())==str(exact).lower(),'incorrect sample identity flag')
    bits = int(reference['payload_bits'])
    if row['status']=='decoded':
        require(row['acquired']=='true' and int(row['decoded_bits'])==bits,'decoded bit count differs')
        require(0<=int(row['bit_errors'])<=bits,'invalid error count')
        require((row['frame_success']=='true')==(int(row['bit_errors'])==0),'exact-payload flag differs')
    else:
        require(row['status'] in ('decode_error','acquisition_error') and int(row['decoded_bits'])==0
                and row['bit_errors']=='' and row['frame_success']=='false','invalid erasure')
        require((row['status']=='acquisition_error')==(row['acquired']=='false'),'acquisition decision differs')


def validate_result(folder,job,root=ROOT):
    folder = Path(folder)
    cases,original = reference_rows(job,root)
    reference = {key(r):r for r in cases}
    manifest,done = read_json(folder/'manifest.json'),read_json(folder/'completion.json')
    require(manifest['study']=='two_lfm_receiver5' and manifest['scope']=='full','wrong result study')
    matrix = manifest['matrix']
    require(matrix['receivers']==['receiver5'],'result must contain only Receiver 5')
    require(matrix['capture']==job['capture'] and matrix['hydrophone']==job['hydrophone'] and
            matrix['frame_indices']==list(range(1,48)) and matrix['snr_db']==list(range(0,31,2)) and
            matrix['frame_rows']==752,'result manifest matrix differs')
    require(manifest['reference_job']==job['id'] and manifest['reference_hashes']==job['reference_hashes'],
            'result reference differs from queue')
    require(manifest['environment']['julia']=='1.12.6' and manifest['environment']['threads']==1,'wrong runtime')
    cross_platform = manifest['environment']['kernel']!=original['environment']['kernel']
    require(manifest['reference_kernel']==original['environment']['kernel'],'reference platform differs')
    require(done['status']=='complete' and done['frame_rows']==752 and done['aggregate_rows']==16,'incomplete result')
    for stem,ext in (('frames','csv'),('aggregate','csv'),('manifest','json')):
        require(sha(folder/f'{stem}.{ext}')==done[stem+'_sha256'],f'result hash differs: {stem}')
    require(sha(folder/'config.toml')==job['reference_hashes']['config.toml'],'result configuration differs')
    require(sha(folder/'reference_cases.toml')==manifest['reference_cases_sha256'],'reference cases changed')
    for entry in manifest['source']['files']+manifest['frontend_source']+manifest['environment']['files']:
        require(sha(folder/entry['archive'])==entry['sha256'],'runtime source or environment changed')
    rows = read_rows(folder/'frames.csv')
    require(len(rows)==len({key(r) for r in rows})==752 and {key(r) for r in rows}==set(reference),'result matrix differs')
    for row in rows:
        check_result_row(row,reference[key(row)],cross_platform=cross_platform)
        trace = folder/row['receiver_trace']
        require(sha(trace)==row['receiver_trace_sha256'],'receiver trace changed')
        if row['status']=='decoded':
            entries = read_json(trace)
            require(len(entries)==1 and entries[0]['mode']=='receiver5' and
                    entries[0]['bp_input']=='negative_optimized_logits' and not entries[0]['fallback_used'] and
                    entries[0]['ici_half_width']==1,
                    'wrong receiver execution trace')
    from publish_incremental import aggregate_rows
    expected = {float(r['snr_db']):r for r in aggregate_rows(rows,['snr_db','receiver'])}
    aggregates = read_rows(folder/'aggregate.csv')
    require(len(aggregates)==16 and len({float(r['snr_db']) for r in aggregates})==16,'aggregate matrix differs')
    for row in aggregates:
        for field,value in expected[float(row['snr_db'])].items():
            if field=='decoded_ber' and value=='':
                require(row[field]=='','decoded BER must be missing for an erasure-only group')
            elif field=='receiver': require(row[field]==value,'wrong aggregate receiver')
            else: require(abs(float(row[field])-float(value))<1e-9,f'aggregate differs: {field}')
    exact = sum(r['sample_hashes_match']=='true' for r in rows)
    return {'job_id':job['id'],'status':'validated','scope':'full','receiver_evaluations':752,
            'paired_cases':752,'exact_sample_cases':exact,'cross_platform_cases':752-exact,
            'reference_samples':'exact' if exact==752 else 'same seeds and correction; different platform; not byte identical',
            'frames_sha256':done['frames_sha256']}


def launch(plan,output,data,julia):
    require(not (ROOT/"experiments/two_lfm/STOP.json").exists(),
            "This campaign is retired; use experiments/n1024r5/QUEUE.md")
    require(socket.gethostname().lower()==plan['machine'].lower(),'this queue is assigned to '+plan['machine'])
    subprocess.run(['git','fetch','origin'],cwd=ROOT,check=True)
    remote_predecessor(plan)
    check_sources(plan)
    require(not output.exists() and ROOT not in output.parents and output!=ROOT,'use a new external output directory')
    for capture in range(1,5):
        path = data/f'red_{capture}.mat'
        require(path.is_file() and not path.is_symlink(),f'missing regular capture: {path}')
    for job in plan['jobs']: reference_rows(job)
    output.mkdir(parents=True)
    source = output/'source'/'JunaV2'
    # Include required new files even before staging. Historical result packages
    # stay in the checkout; their small per-job reference files are copied below.
    paths = set(subprocess.check_output(['git','ls-files','-z'],cwd=ROOT).decode().split('\0'))
    paths.update(plan['source_sha256'])
    for name in sorted(paths):
        if not name or name.startswith(('paper/','experiments/two_lfm/results/',
                'experiments/red12_four_receivers/results/','experiments/receiver_diagnostics/results/')): continue
        target = source/name
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(ROOT/name,target)
    check_sources(plan,source)
    revision = subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    dirty = subprocess.check_output(['git','status','--porcelain=v1','--untracked-files=all'],cwd=ROOT,text=True)
    state = {'status':'preparing','machine':plan['machine'],'source_commit':revision,'source_dirty_state':dirty,
             'plan_sha256':sha(PLAN),'receivers':['receiver5'],'jobs':copy_jobs(plan['jobs']),
             'created_utc':dt.datetime.now(dt.timezone.utc).isoformat()}
    write_json(output/'queue.json',state)
    environment = output/'environment'; environment.mkdir()
    shutil.copy2(source/'experiments/receiver_diagnostics/Project.toml',environment/'Project.toml')
    env = dict(os.environ,JULIA_NUM_THREADS='1',OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',
               JUNA_CORE_ROOT=str(source/'JunaCore'),JUNA_TWO_LFM_SOURCE_COMMIT=revision,JUNA_TWO_LFM_SOURCE_DIRTY=dirty)
    try:
        with (output/'setup.log').open('w') as log:
            subprocess.run([julia,'--startup-file=no',f'--project={environment}','-e',
                'using Pkg; Pkg.develop(path=ARGS[1]); Pkg.instantiate()',str(source/'JunaCore')],
                env=env,stdout=log,stderr=subprocess.STDOUT,check=True)
        state['status']='running'
        for job in state['jobs']:
            ref = output/'references'/job['id']; ref.mkdir(parents=True)
            shutil.copy2(ROOT/job['reference_job']/'config.toml',ref/'config.toml')
            prepare_cases(job,ref/'cases.toml')
            job['status']='running'; write_json(output/'queue.json',state)
            destination = output/'results'/job['id']
            command = [julia,'--startup-file=no',f'--project={environment}',
                str(source/'experiments/two_lfm/receiver5_run.jl'),str(ref/'config.toml'),
                str(ref/'cases.toml'),str(data),str(destination)]
            with (output/(job['id']+'.log')).open('w') as log:
                subprocess.run(command,env=env,stdout=log,stderr=subprocess.STDOUT,check=True)
                receipt = validate_result(destination,job)
                log.write(json.dumps(receipt)+'\n')
            job['status']='validated'; job['finished_utc']=dt.datetime.now(dt.timezone.utc).isoformat()
            write_json(output/'queue.json',state)
        state['status']='complete'
    except BaseException as exc:
        state['status']='failed'; state['error']=str(exc)
        for job in state['jobs']:
            if job['status']=='running': job['status']='failed'
        raise
    finally:
        write_json(output/'queue.json',state)


def copy_jobs(jobs):
    return [dict(j,status='queued') for j in jobs]


def publish(plan,run_root,package):
    state = read_json(run_root/'queue.json')
    require(state['receivers']==['receiver5'],'wrong run queue')
    selected = {j['id'] for j in state['jobs'] if j['status']=='validated'}
    receipts = []
    for job in plan['jobs']:
        if job['id'] not in selected: continue
        src = run_root/'results'/job['id']
        receipt = validate_result(src,job)
        target = package/'jobs'/job['id']; target.mkdir(parents=True,exist_ok=True)
        for name in RESULT_FILES: shutil.copy2(src/name,target/name)
        shutil.copy2(run_root/(job['id']+'.log'),target/'run.log')
        receipts.append(receipt)
    require(bool(receipts),'no validated Receiver 5 jobs to publish')
    shutil.copy2(run_root/'queue.json',package/'queue.json')
    write_json(package/'validation.json',receipts)
    write_json(package/'verification.json',{'status':state['status'],'published_jobs':len(receipts),
        'expected_jobs':60,'receiver_evaluations':752*len(receipts),'receivers':['receiver5'],
        'external_run_root':str(run_root),'trace_policy':'retained with frozen source in external run root'})
    (package/'README.md').write_text('# N1024 Receiver 5 results\n\n'
        f'This package contains {len(receipts)} of 60 validated Receiver 5 jobs.\n'
        'The original four receiver results remain in their reference packages.\n'
        'Each job reuses the reference seeds, channel snapshots and LFM correction.\n'
        'Validation receipts distinguish exact samples from different-platform replays.\n'
        'Receiver traces and frozen source remain in the external run root recorded in verification.json.\n',encoding='utf-8')
    (package/'.gitattributes').write_text('* -text\n',encoding='utf-8')
    from publish_incremental import write_sha256sums
    write_sha256sums(package)
    print(json.dumps({'published_jobs':len(receipts),'package':str(package)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--run',action='store_true')
    mode.add_argument('--publish',action='store_true')
    mode.add_argument('--check-predecessor',action='store_true')
    parser.add_argument('--output',type=Path)
    parser.add_argument('--data-dir',type=Path)
    parser.add_argument('--julia',default='julia')
    args = parser.parse_args()
    if (ROOT/'experiments/two_lfm/STOP.json').exists() and not args.publish:
        if args.run:
            parser.error('This campaign is retired; use experiments/n1024r5/QUEUE.md')
        print(json.dumps({'status':'retired','launch_requested':False,'replacement':'experiments/n1024r5/plan.json'}))
        return
    plan = read_json(PLAN); check_plan(plan); check_sources(plan)
    if args.run:
        require(args.output is not None and args.data_dir is not None,'--run needs --output and --data-dir')
        launch(plan,args.output.expanduser().resolve(),args.data_dir.expanduser().resolve(),args.julia)
    elif args.publish:
        require(args.output is not None,'--publish needs the external run --output')
        publish(plan,args.output.expanduser().resolve(),ROOT/plan['package_root'])
    elif args.check_predecessor:
        subprocess.run(['git','fetch','origin'],cwd=ROOT,check=True)
        remote_predecessor(plan)
        print('Owner N2048 queue is complete, validated and published.')
    else:
        for job in plan['jobs']: reference_rows(job)
        print(json.dumps({'status':'queued','machine':plan['machine'],'jobs':60,
            'receiver_evaluations':45120,'receivers':['receiver5'],'launch_requested':False}))


if __name__=='__main__':
    main()
