"""Commit the verified H3 bundle index to main and publish its complete release assets."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed
import argparse, base64, hashlib, json, subprocess, sys, time
sys.path.insert(0,str(Path(__file__).resolve().parent))
from github_owner_access import api,owner_environment,GH

ROOT=Path(__file__).resolve().parent.parent
OUT=ROOT/'outputs/h3-r025-full-bundle-20261212-001'
PAYLOAD=OUT/'repo_payload'
REMOTE='repos/GabrielARL/daria-h23-results'
PREFIX='experiments/receiver-compatibility-n1024/results/h3-r025-execution-6000-20261212'
TAG='h3-r025-execution-6000-20261212'

def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()

def save(name,value):
    target=OUT/name;tmp=target.with_suffix(target.suffix+'.tmp')
    tmp.write_text(json.dumps(value,indent=2)+'\n',encoding='utf-8');tmp.replace(target)

def gitblob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()

def commit_payload(env):
    paths=sorted(p for p in PAYLOAD.iterdir() if p.is_file())
    wanted={PREFIX+'/'+p.name:gitblob(p.read_bytes()) for p in paths}
    receipt_path=OUT/'git-publication.json'
    if receipt_path.exists():
        old=json.loads(receipt_path.read_text())
        if old['files']==wanted:
            tree=api(REMOTE+'/git/trees/'+old['tree'],env)
            present={x['path']:x['sha'] for x in tree['tree']}
            # The recorded tree is the payload subtree, not the whole repository.
            assert all(present[p.name]==wanted[PREFIX+'/'+p.name] for p in paths)
            return old['commit']
    entries=[]
    for path in paths:
        data=path.read_bytes()
        blob=api(REMOTE+'/git/blobs',env,'POST',{'content':base64.b64encode(data).decode(),'encoding':'base64'})
        assert blob['sha']==wanted[PREFIX+'/'+path.name]
        entries.append({'path':PREFIX+'/'+path.name,'mode':'100644','type':'blob','sha':blob['sha']})
        print('Git blob verified: '+path.name,flush=True)
    for attempt in range(4):
        head=api(REMOTE+'/git/ref/heads/main',env)['object']['sha']
        tree_sha=api(REMOTE+'/git/commits/'+head,env)['tree']['sha']
        tree=api(REMOTE+'/git/trees',env,'POST',{'base_tree':tree_sha,'tree':entries})
        commit=api(REMOTE+'/git/commits',env,'POST',{
            'message':'Archive complete rate-1/4 H3 execution bundle for 6000 cases\n\nPreserve all 5284 original and 716 repair-continuation states, traces, receipts, frozen sources and failure provenance. Add per-file checksums, portable offline audit/replay tools, and release archive links. Coverage remains 6000/9024; no external ThinkPad waveform equality is claimed.',
            'tree':tree['sha'],'parents':[head]})
        if api(REMOTE+'/git/ref/heads/main',env)['object']['sha']!=head:continue
        try:api(REMOTE+'/git/refs/heads/main',env,'PATCH',{'sha':commit['sha'],'force':False})
        except RuntimeError:
            if api(REMOTE+'/git/ref/heads/main',env)['object']['sha']!=commit['sha']:raise
        listing=api(REMOTE+'/contents/'+PREFIX+'?ref='+commit['sha'],env)
        actual={x['path']:x['sha'] for x in listing}
        assert actual==wanted
        subtree=api(REMOTE+'/git/trees/'+tree['sha']+'?recursive=1',env)
        # Locate this shallow directory without relying on an untruncated recursive listing.
        root_tree=tree['sha']
        for part in PREFIX.split('/'):
            children=api(REMOTE+'/git/trees/'+root_tree,env)['tree']
            root_tree=next(x['sha'] for x in children if x['path']==part and x['type']=='tree')
        save('git-publication.json',{'commit':commit['sha'],'tree':root_tree,'branch':'main','files':wanted})
        print('PUSHED_MAIN '+commit['sha'],flush=True)
        return commit['sha']
    raise RuntimeError('Main advanced repeatedly; no force update attempted')

def assert_asset(asset,path,env):
    assert asset['name']==path.name and asset['size']==path.stat().st_size and asset['state']=='uploaded'
    expected=sha(path);reported=asset.get('digest')
    if reported:
        assert reported=='sha256:'+expected,'Remote asset digest mismatch: '+path.name
    else:
        command=[str(GH),'api',REMOTE+'/releases/assets/'+str(asset['id']),'-H','Accept: application/octet-stream']
        with subprocess.Popen(command,env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as process:
            actual=hashlib.file_digest(process.stdout,'sha256').hexdigest()
            assert process.wait(timeout=120)==0 and actual==expected,'Downloaded asset digest mismatch'
    return {'name':path.name,'bytes':path.stat().st_size,'sha256':expected,'id':asset['id'],'url':asset['browser_download_url']}

def main():
    parser=argparse.ArgumentParser();parser.add_argument('--publish',action='store_true');args=parser.parse_args()
    manifest=json.loads((PAYLOAD/'bundle-manifest.json').read_text(encoding='utf-8'))
    validation=json.loads((OUT/'restoration-validation.json').read_text(encoding='utf-8'))
    assert validation['status']=='passed' and validation['exact_offline_replay_cases']==2
    assert validation['bundle_manifest_sha256']==sha(PAYLOAD/'bundle-manifest.json')
    assets=[OUT/'archives'/a['name'] for a in manifest['archives']]
    assets += [PAYLOAD/name for name in ('bundle-manifest.json','SHA256SUMS','README.md','verify_h3_quarter_bundle.py','restoration-validation.json')]
    for a,path in zip(manifest['archives'],assets):
        assert path.stat().st_size==a['bytes'] and sha(path)==a['sha256']
    env,provider=owner_environment()
    commit=commit_payload(env)
    releases=api(REMOTE+'/releases?per_page=100',env)
    existing=[r for r in releases if r['tag_name']==TAG]
    notes=(PAYLOAD/'README.md').read_text(encoding='utf-8')
    notes+='\nCommitted index: https://github.com/GabrielARL/daria-h23-results/tree/'+commit+'/'+PREFIX+'\n'
    if existing:
        release=existing[0]
        assert release['target_commitish']==commit,'Release belongs to another commit'
    else:
        release=api(REMOTE+'/releases',env,'POST',{'tag_name':TAG,'target_commitish':commit,
            'name':'H3 N=1024 rate 1/4 — complete execution bundle (6000/9024)',
            'body':notes,'draft':True,'prerelease':False,'make_latest':'false'})
        save('release-draft.json',{'id':release['id'],'tag':TAG,'commit':commit})
    rid=release['id'];verified=[]
    def upload(path):
        remote=api(REMOTE+f'/releases/{rid}/assets?per_page=100',env)
        match=[a for a in remote if a['name']==path.name]
        if not match:
            if not release['draft']:raise RuntimeError('Published release is missing an asset')
            print('UPLOAD_BEGIN '+path.name,flush=True)
            for attempt in range(3):
                try:
                    result=subprocess.run([str(GH),'release','upload',TAG,str(path),'-R','GabrielARL/daria-h23-results'],
                        env=env,capture_output=True,text=True,encoding='utf-8',timeout=1800)
                    if result.returncode==0:break
                except subprocess.TimeoutExpired:pass
                remote=api(REMOTE+f'/releases/{rid}/assets?per_page=100',env)
                match=[a for a in remote if a['name']==path.name]
                if match:break
                time.sleep(5)
            remote=api(REMOTE+f'/releases/{rid}/assets?per_page=100',env)
            match=[a for a in remote if a['name']==path.name]
        assert len(match)==1,'Asset upload failed: '+path.name
        record=assert_asset(match[0],path,env)
        print('UPLOAD_VERIFIED '+path.name,flush=True)
        return record
    with ThreadPoolExecutor(max_workers=3) as pool:
        for future in as_completed([pool.submit(upload,p) for p in assets]):
            verified.append(future.result());save('upload-progress.json',{'verified':verified,'total_assets':len(assets)})
    assert len(verified)==len(assets)
    if args.publish and release['draft']:
        release=api(REMOTE+f'/releases/{rid}',env,'PATCH',{'draft':False,'make_latest':'false','body':notes})
    release=api(REMOTE+f'/releases/{rid}',env)
    tag=api(REMOTE+'/git/ref/tags/'+TAG,env)
    assert tag['object']['sha']==commit
    remote=api(REMOTE+f'/releases/{rid}/assets?per_page=100',env)
    assert {a['name'] for a in remote}=={p.name for p in assets}
    for p in assets:assert_asset(next(a for a in remote if a['name']==p.name),p,env)
    receipt={'commit':commit,'commit_url':'https://github.com/GabrielARL/daria-h23-results/commit/'+commit,
        'release_url':release['html_url'],'release_published':not release['draft'],'branch':'main',
        'completed_cases':6000,'canonical_total_cases':9024,'assets':sorted(verified,key=lambda a:a['name']),
        'credential_provider':provider,'all_remote_asset_digests_verified':True}
    save('publication.json',receipt);print(json.dumps({k:v for k,v in receipt.items() if k!='assets'}),flush=True)

if __name__=='__main__':main()
