"""Publish authenticated completion using bounded additive Git tree updates."""
from pathlib import Path
import datetime as dt,json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
from github_owner_access import api,owner_environment
import publish_h3_half_resume as P
OUT=Q.ROOT/'outputs/iris-r12-h3-tail-completion-001'
P.OUT=OUT;P.STAGE=OUT/'publication'
P.PREFIX='experiments/receiver-compatibility-n1024/results/iris-h3-r05-tail-6001-8272-windows-20261214-001'

def prepare():
    Q.registration();proof=json.loads((OUT/'completion-verification.json').read_text())
    assert proof['status']=='passed' and proof['combined_completed_cases']==8272
    assert proof['authenticated_tail_cases']==2272 and proof['authenticated_preserved_prefix_cases']==6000
    assert proof['prefix_unchanged_since_launch_audit'] and not proof['full_population_complete']
    assert not P.STAGE.exists()
    files={name:(OUT/name).read_bytes() for name in ('completion-verification.json','tail-audit.json',
        'prefix-audit.json','tail-results.csv','prefix-results.csv')}
    for label,root in (('tail',Q.OUTPUT),('preserved-prefix',Q.PREDECESSOR)):
        for name in ('run.toml','summary.toml','completion.toml','progress.toml','controller_plan.json','controller_launch.json'):
            files[label+'/'+name]=(root/name).read_bytes()
        files[label+'/final-status.json']=json.dumps(J.latest(root/'status.json'),indent=2).encode()
    for name in ('startup_adapter.toml','validation/p05.toml','validation/p15.toml','worker.log'):
        files['tail/'+name]=(Q.OUTPUT/name).read_bytes()
    for name in ('job.json','startup-registration.toml','receiver-source-comparison.json','source-publication.json',
                 'preflight-verification.json','live-launch-verification.json','publication.json'):
        files['registration/'+name]=(Q.QUEUE/name).read_bytes()
    files['registration/handoff-final-status.json']=json.dumps(J.latest(Q.QUEUE/'status.json'),indent=2).encode()
    for name in ('command.json','process.json','result.json','stdout.log','stderr.log'):
        files['production-supervisor/'+name]=(Q.QUEUE/'steps/production'/name).read_bytes()
    for name in ('audit_iris_h3_tail_completion.py','publish_iris_h3_tail_completion.py'):
        files['implementation/'+name]=(Q.ROOT/'work'/name).read_bytes()
    for label,root in (('tail',Q.OUTPUT),('prefix',Q.PREDECESSOR)):
        audit=json.loads(files[label+'-audit.json'])
        assert P.sha(files[label+'-audit.json'])==proof[label+'_audit_sha256']
        assert Q.sha(root/'run.toml')==proof[label+'_run_sha256']
        assert Q.sha(root/'summary.toml')==audit['summary_sha256']
        assert Q.sha(root/'completion.toml')==audit['completion_sha256']
        if label=='tail':
            for r in audit['inventory']:
                for kind in ('receipt','marker'):
                    path=r[kind+'_path'];data=(root/path).read_bytes()
                    assert P.sha(data)==r[kind+'_sha256']
                    files['tail/'+path]=data
                assert (root/r['state_path']).stat().st_size==r['state_bytes']
    files['README.md']=(
        '# IRIS H3 rate 1/2: tail complete through case 8272\n\n'
        'N=1024. The separate 6001–8272 assignment completed all 2,272 cases with exit code 0. '
        'The earlier 1–6000 execution remains unchanged. After completion, the native controller '
        'reauthenticated all 8,272 lossless state/receipt/marker triples, both source closures, '
        'completion records, summary hashes and receipt-derived totals under exclusive locks.\n\n'
        'The two preflight states are unchanged. Both p05 and p15 native full raw/BP exact-equivalence '
        'gates passed. Every case records verified lossless readback before payload scoring; '
        'legacy likelihood, native strict stopping and at most four BP calls of eight iterations '
        'were preserved. All rejected outcomes remain in the denominator.\n\n'
        '| Scope | Cases | Payload errors | Payload bits | Strict successes | False accepts |\n'
        '|---|---:|---:|---:|---:|---:|\n'+''.join(
            '| '+label+' | '+str(t['cases'])+' | '+str(t['payload_errors'])+' | '+str(t['payload_bits'])+
            ' | '+str(t['strict_successes'])+' | '+str(t['false_accepts'])+' |\n'
            for label,t in [('Preserved 1–6000',proof['prefix_totals']),('Tail 6001–8272',proof['tail_totals']),
                            ('Combined available prefix',proof['totals'])])+ '\n'
        'These ranges contain different pilot/capture/SNR mixtures; their aggregate error counts '
        'are not a matched performance comparison. Per-case CSVs and original tail receipts are included.\n\n'
        'Full compressed states (17,949,316,639 bytes across both runs) remain locally preserved; '
        'the audits contain every state SHA-256, byte count, receipt hash and marker hash. '
        'This publication includes all 2,272 original tail receipts and completion markers, '
        'both native summaries, completion proofs, registration and verification helpers.\n\n'
        'Coverage is 8,272/9,024, not a complete population. Cases 8273–9024 remain pending '
        'independent p15/Red4 reference records and a separate canonical input delivery. '
        'The user confirmed no archive is known. No expected hashes were synthesized and no '
        'receiver job was created for the missing 752 cases.\n').encode('utf-8')
    assert proof['compressed_state_bytes_local']==17949316639
    files['manifest.json']=json.dumps({'files':{k:{'bytes':len(v),'sha256':P.sha(v)} for k,v in files.items()}},indent=2).encode()
    P.STAGE.mkdir()
    for name,data in files.items():
        path=P.STAGE/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
    message=(
        'Complete IRIS H3 rate-1/2 tail; authenticate 8272 combined cases\n\n'
        'IRIS-R12-H3-002 completed cases 6001-8272 (2272 cases) with worker and supervisor exit '
        'code 0, offline on Windows, N=1024, rate 1/2, one worker/thread. Frozen source '
        +proof['source_commit']+'; tail run SHA '+proof['tail_run_sha256']+'.\n\n'
        'After completion, acquire released watcher/controller/machine-numerical locks and '
        'reauthenticate every state/receipt/marker triple across the tail and preserved '
        '6000-case prefix. Verify both source closures, completion/summary bindings, complete '
        'case inventories and totals. Prefix run, summary, completion and controller plan '
        'hashes match the pre-launch audit. Both preflight states and p05/p15 native raw/BP '
        'equivalence gates remain valid. No output or receiver algorithm was changed.\n\n'
        'Publish all 2272 tail receipts and completion markers, per-case CSVs for both '
        'ranges, native completion/summary files, and full state-hash inventories. Full '
        'lossless compressed states remain locally preserved (17949316639 bytes). '
        'Tail totals: 980322 errors / 8091008 payload bits, 738 strict successes, '
        '740 exact payloads, zero false accepts. Keep every rejection in the denominator. '
        'These aggregate figures do not compare matched pilot/capture/SNR populations.\n\n'
        'Coverage is 8272/9024. STILL NEEDED for 8273-9024: independent p15/Red4 reference '
        'records, followed by a separate canonical input delivery, scoped registration '
        'and native two-case preflight. User disposition: no archive known; keep 752 pending. '
        'No replacement expected hashes or final-752 receiver jobs were generated.\n')
    (OUT/'commit-message.txt').write_text(message,encoding='utf-8')
    print(json.dumps({'status':'staged','files':len(files),'bytes':sum(map(len,files.values()))}),flush=True)

def publish():
    manifest=json.loads((P.STAGE/'manifest.json').read_text())
    files={n:(P.STAGE/n).read_bytes() for n in [*manifest['files'],'manifest.json']}
    for name,r in manifest['files'].items():assert P.sha(files[name])==r['sha256'] and len(files[name])==r['bytes']
    wanted={P.PREFIX+'/'+n:P.blob_sha(data) for n,data in files.items()}
    message=(OUT/'commit-message.txt').read_text(encoding='utf-8');env,_=owner_environment()
    receipt=OUT/'publication.json'
    if receipt.exists():
        saved=json.loads(receipt.read_text());commit=api(P.REMOTE+'/git/commits/'+saved['commit'],env)
        P.verify_remote(commit['tree']['sha'],wanted,env);assert commit['message'].strip()==message.strip()
        print(json.dumps(saved,indent=2));return
    chunks=[];current=[];size=0
    for name,data in files.items():
        entry={'path':P.PREFIX+'/'+name,'mode':'100644','type':'blob','content':data.decode('utf-8')}
        estimate=len(json.dumps(entry).encode())
        if current and size+estimate>1000000:chunks.append(current);current=[];size=0
        current.append(entry);size+=estimate
    if current:chunks.append(current)
    for attempt in range(3):
        head=api(P.REMOTE+'/git/ref/heads/main',env)['object']['sha']
        parent=api(P.REMOTE+'/git/commits/'+head,env);node=parent['tree']['sha'];exists=True
        for part in P.PREFIX.split('/'):
            item=next((x for x in api(P.REMOTE+'/git/trees/'+node,env)['tree'] if x['path']==part),None)
            if item is None:exists=False;break
            assert item['type']=='tree';node=item['sha']
        assert not exists,'Refusing to overwrite an existing completion publication'
        tree_sha=parent['tree']['sha']
        for index,entries in enumerate(chunks,1):
            tree=api(P.REMOTE+'/git/trees',env,'POST',{'base_tree':tree_sha,'tree':entries});tree_sha=tree['sha']
            print('STAGED_TREE',index,'/',len(chunks),flush=True)
        P.verify_remote(tree_sha,wanted,env)
        commit=api(P.REMOTE+'/git/commits',env,'POST',{'message':message,'tree':tree_sha,'parents':[head]})
        if api(P.REMOTE+'/git/ref/heads/main',env)['object']['sha']!=head:continue
        try:api(P.REMOTE+'/git/refs/heads/main',env,'PATCH',{'sha':commit['sha'],'force':False})
        except RuntimeError:
            observed_head=api(P.REMOTE+'/git/ref/heads/main',env)['object']['sha']
            if observed_head==head:raise
            if observed_head!=commit['sha']:continue
        observed=api(P.REMOTE+'/git/commits/'+commit['sha'],env)
        assert observed['message'].strip()==message.strip();P.verify_remote(observed['tree']['sha'],wanted,env)
        result={'status':'published','branch':'main','commit':commit['sha'],'parent':head,
            'commit_url':'https://github.com/GabrielARL/daria-h23-results/commit/'+commit['sha'],
            'files_verified':len(files),'remote_file_digests_verified':True,'authenticated_tail_cases':2272,
            'combined_completed_cases':8272,'full_population_complete':False,'final_752_pending':True,
            'publication_transport':'bounded additive inline UTF-8 Git trees','published_utc':dt.datetime.now(dt.timezone.utc).isoformat()}
        receipt.write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result,indent=2),flush=True);return
    raise RuntimeError('Main advanced repeatedly; no forced update attempted')

if __name__=='__main__':
    if not P.STAGE.exists():prepare()
    publish()
