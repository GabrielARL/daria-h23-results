#!/usr/bin/env python3.11
"""Package authenticated H2 results. No receiver solves or input generation."""
import argparse
import shutil
import subprocess
from pathlib import Path
from publication_common import *

RUN=Path(__file__).resolve().parent.parent
REPO=Path('/home/gabiel/Documents/GitHub/daria-h23-results-h3-r12-publish-20261215-001')
BASE='experiments/receiver-compatibility-n1024/results'
RECOVERY=RUN.parent/'n1024-r12-h2-input-recovery-20261215-001'
PRIOR=RUN.parent/'n1024-r12-h2-receivers-20261215-001'

def copy(out,relative,source):
    path=out/relative;path.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(source,path)

def public_files(out):
    inventory={}
    for label,receiver,directory,_,_ in PREFIX:
        tree=f'{COMMIT}:{BASE}/{directory}'
        entries=subprocess.check_output(['git','-C',str(REPO),'ls-tree','-z',tree])
        oids={}
        for entry in entries.split(b'\0'):
            if not entry:continue
            meta,name=entry.split(b'\t',1);mode,kind,oid=meta.decode().split()
            need(mode=='100644' and kind=='blob','Unexpected published subtree entry');oids[name.decode()]=oid
        names=['SHA256.json','run.toml']
        names+=(['frames.csv','snapshot.json','receipts.tar.gz','progress.toml'] if receiver=='daria' else
                ['cases.csv','summary.json','validation.json','state-manifest.json','receipts-and-markers.tar.gz','completion.toml','reference.toml'])
        if 'failure.toml' in oids:names.append('failure.toml')
        checks=document(REPO/BASE/directory/'SHA256.json')['files']
        for name in names:
            source=REPO/BASE/directory/name;need(source.is_file() and not source.is_symlink(),'Missing materialized exact public file')
            data=source.read_bytes();oid=hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
            need(oid==oids[name],f'Published working bytes differ from Git blob: {directory}/{name}')
            if name!='SHA256.json':
                expected=checks[name];expected=expected['sha256'] if isinstance(expected,dict) else expected
                need(sha(data)==expected,'Published SHA inventory differs')
            rel=f'evidence/published/{label}/{name}';copy(out,rel,source)
            inventory[rel]=dict(commit=COMMIT,repository_path=f'{BASE}/{directory}/{name}',git_blob_oid=oid,
                                sha256=sha(data),bytes=len(data))
    write_json(out/'published-files.json',inventory)

def compatibility(source_maps):
    result={}
    for receiver in START:
        local={k.replace('\\','/'):v for k,v in source_maps[receiver+'-local-scientific'].items()}
        for label,r,_,_,_ in PREFIX:
            if r!=receiver:continue
            old={k.replace('\\','/'):v for k,v in source_maps[label].items()}
            if receiver=='daria':
                keys=[k for k in old if k.startswith('experiments/receiver-compatibility-n1024/daria_speed_') or
                      k in ('runner/daria_adapter.jl','runner/log_error_backend.jl','runner/log_error_tuned_backend.jl','runner/speed_s6_owned.jl') or
                      (k.startswith(('effective-runtime/src/','effective-sonique/')) and k.endswith('.jl'))]
                need(len(keys)>=40,'DARIA scientific kernel inventory incomplete')
            else:
                keys=[k for k in old if k.startswith('prepared/iris/') or k in ('runner/iris_adapter.jl',
                    'runner/iris_speed_adapter.jl','runner/iris_speed_geometry.jl','runner/iris_speed_kernels.jl',
                    'runner/iris_campaign.jl','runner/iris_campaign_card.toml')]
                need(len(keys)>=11,'IRIS scientific kernel inventory incomplete')
            matches={}
            for key in keys:
                need(key in local and old[key]['sha256']==local[key]['sha256'],f'Scientific kernel differs: {label}/{key}')
                matches[key]=old[key]['sha256']
            result[label]=dict(receiver=receiver,kernel_count=len(matches),matches=matches)
    return dict(status='passed',comparisons=result,scientific_kernels_equal=True,
        wrapper_runtime_byte_identity_claimed=False,cross_platform_full_state_equality_claimed=False)

def export(out):
    need(not out.exists(),'Fresh package destination required');out.mkdir(parents=True)
    config=document(RUN/'controller-config.json')
    need(hash_file(RUN/'controller-config.json')=='68685e42d6e8ef45cc0a2b2f2afebf810a2535b5abb7506eeda8938f7a515422','Frozen controller config differs')
    need(hash_file(RUN/'controller.py')==config['controller_sha256'],'Frozen controller differs')
    terminal=document(RUN/'control/terminal.json')
    need(terminal['state']=='complete' and terminal['completed_receiver_cases']==789 and terminal['daria_new_cases']==37 and
         terminal['iris_new_cases']==752 and terminal['h1_n2048_remains_paused'] is True,'Complete serial H2 terminal required')
    need(not (RUN/'control/failure.json').exists(),'Current attempt failed')
    public_files(out)
    local_files={}
    def evidence(relative,path):
        copy(out,relative,path);local_files[str(path)]=dict(package_path=relative,sha256=hash_file(path),bytes=path.stat().st_size)
    # Source/config/control evidence; no source snapshots copied blindly.
    for name in config['registered_local_files']+['controller-config.json','prefix-preservation.json','launch-verified.json']:
        evidence('evidence/current/'+name,RUN/name)
    for path in sorted((RUN/'control').rglob('*')):
        if path.is_file() and 'source_snapshot' not in path.parts and path.suffix!='.lock':
            evidence('evidence/current/'+str(path.relative_to(RUN)),path)
    for receiver in START:
        path=Path(config['receivers'][receiver]['scientific_source_run_path'])
        evidence(f'evidence/current/{receiver}-scientific-source-run.toml',path)
        evidence(f'evidence/current/output/{receiver}/summary.json',RUN/f'output/{receiver}/summary.json')
    for path,digest in config['input_pins'].items():need(hash_file(path)==digest,'Input/evidence pin changed')
    for name in ('reference.toml','completion.toml','source-provenance.toml'):
        evidence('evidence/inputs/'+name,RECOVERY/'inputs'/name)
    historical=out/'evidence/published/iris-1-8272/reference.toml'
    need(hash_file(historical)=='2c6f49b1604cfc715a4226e73074b1bded350e60d2d49a3329a3db5d86b60b91','Historical H2 reference changed')
    copy(out,'evidence/inputs/historical-reference.toml',historical)
    for name in ('input-validation.json','repair-complete.json','h2_produce_inputs.jl','h2_verify_inputs.py',
                 'test_h2_inputs.py','h2-plan.toml'):
        path=RECOVERY/name
        if path.is_file():evidence('evidence/inputs/'+name,path)
    for name in ('recovered-reference.toml','recovery-audit.json','manifest.json','verification.json'):
        evidence('evidence/inputs/recovery/'+name,RECOVERY/'evidence'/name)
    input_validation=document(RECOVERY/'input-validation.json')
    need(input_validation['status']=='passed' and input_validation['cases']==752 and
         input_validation['recovered_preexisting_cases_exact']==715 and input_validation['newly_registered_cases']==37 and
         input_validation['historical_equivalence_claimed_for_new37'] is False,'Late input classification/validation')
    need(hash_file(RECOVERY/'h2_verify_inputs.py')==input_validation['validator_sha256'],'Input validator source pin')
    # Preserve the failed bootstrap attempt, including its exact config and log.
    failure=document(PRIOR/'control/failure.json')
    need('ENOENT' in failure['error'] or 'Worker failed' in failure['error'],'Unexpected prior failure')
    for folder in ('cases','completion','states','attempts'):
        path=PRIOR/'output/daria'/folder
        need(not path.exists() or not any(path.iterdir()),'Prior attempt has scientific case artifacts')
    for name in ('controller.py','controller-config.json'):
        evidence('evidence/prior-attempt-001/'+name,PRIOR/name)
    for path in sorted((PRIOR/'control').rglob('*')):
        if path.is_file() and 'source_snapshot' not in path.parts and path.suffix!='.lock':
            evidence('evidence/prior-attempt-001/'+str(path.relative_to(PRIOR)),path)
    pairs={};state_audit={};source_blobs={};excluded={};source_inventory={}
    ids=population()
    for receiver in START:
        run_path=RUN/f'control/{receiver}/run.toml';run=load(run_path);run_sha=hash_file(run_path)
        reg=document(RUN/f'control/{receiver}/registration.json');need(reg['run_sha256']==run_sha,'Run registration SHA')
        native=document(RUN/f'control/{receiver}/preflight-passed.json')
        need(native['status']=='passed' and native['run_sha256']==run_sha and native['case_indices']==[START[receiver],START[receiver]+1] and
             native['native_optimized_full_state_exact'] is True and native['state_readback_before_scoring'] is True,'Two-case native gate')
        completion=document(RUN/f'control/{receiver}/terminal.json')
        need(completion['state']=='complete' and completion['completed_new_cases']==9025-START[receiver] and
             completion['combined_completed_cases']==9024 and completion['run_sha256']==run_sha,'Receiver complete terminal')
        need(completion['summary_sha256']==hash_file(RUN/f'output/{receiver}/summary.json'),'Terminal summary SHA')
        output=RUN/'output'/receiver
        for kind in ('cases','completion','attempts'):
            need({x.name for x in (output/kind).iterdir()}=={case+'.toml' for case in ids[START[receiver]-1:]},'Current metadata complete inventory')
        extension='.jls' if receiver=='daria' else '.jls.gz'
        need({x.name for x in (output/'states').iterdir()}=={case+extension for case in ids[START[receiver]-1:]},'Current state complete inventory')
        checked=[]
        for index in range(START[receiver],9025):
            case=ids[index-1];rec=load(output/'cases'/f'{case}.toml')
            for kind in ('cases','completion'):
                pairs[f'{receiver}/{kind}/{case}.toml']=(output/kind/f'{case}.toml').read_bytes()
            state=output/rec['state_path'];need(state.resolve()==(output/'states'/(case+extension)).resolve(),'State path scope')
            need(state.is_file() and not state.is_symlink() and not (output/'states').is_symlink(),'Unsafe saved state path')
            need(state.stat().st_size==rec['state_bytes'] and hash_file(state)==rec['state_sha256'],'Fresh actual state SHA/size')
            checked.append(dict(case_id=case,case_index=index,sha256=rec['state_sha256'],bytes=rec['state_bytes']))
        state_audit[receiver]=dict(cases=len(checked),bytes=sum(x['bytes'] for x in checked),inventory=checked)
        source_inventory[receiver]=run['files']
        for row in run['files']:
            path=Path(row['path']);digest=row['sha256'];snapshot=RUN/f'control/{receiver}/source_snapshot'/digest
            need(path.is_file() and not path.is_symlink() and snapshot.is_file() and not snapshot.is_symlink() and
                 hash_file(path)==digest and hash_file(snapshot)==digest,'Frozen source/readback changed')
            with snapshot.open('rb') as stream:magic=stream.read(4)
            if scientific_binary(path) or magic==b'\x7fELF':
                excluded[digest]=dict(sha256=digest,bytes=snapshot.stat().st_size,original_path=str(path),
                    reason='Binary scientific state/array or platform binary retained locally, excluded from ordinary Git')
            else:source_blobs['source_snapshot/'+digest]=snapshot.read_bytes()
    print('Fresh789saved states and both frozen source closures verified.',flush=True)
    write_archive(out/'receipts-and-markers.tar.gz',pairs)
    metadata={f'cases/{case}.toml':(RECOVERY/'inputs/cases'/f'{case}.toml').read_bytes() for case in ids[8272:]}
    write_archive(out/'input-case-metadata.tar.gz',metadata)
    write_archive(out/'frozen-source-snapshots.tar.gz',source_blobs)
    write_json(out/'source-inventory.json',source_inventory);write_json(out/'excluded-local-binary-sources.json',excluded)
    write_json(out/'fresh-state-audit.json',dict(status='passed',fresh_cases=789,receivers=state_audit,
        old_remote_state_bytes_rehashed=False,binary_states_uploaded=False))
    write_json(out/'local-evidence-files.json',local_files)
    rows,source_maps=reconstruct(out)
    write_json(out/'scientific-source-maps.json',source_maps)
    write_json(out/'scientific-kernel-compatibility.json',compatibility(source_maps))
    summaries={}
    for receiver,records in rows.items():
        (out/receiver).mkdir()
        write_csv(out/receiver/'frames.csv',records);write_csv(out/receiver/'cells.csv',aggregate(records,True))
        write_csv(out/receiver/'ber_vs_snr.csv',aggregate(records,False))
        summaries[receiver]=dict(status='complete',N=1024,rate='1/2',hydrophone=2,completed_cases=9024,
            complete_cells=192,complete_snr_aggregates=48,totals=totals(records),all_decodes_in_denominator=True,
            new_receiver_cases=9025-START[receiver],preserved_completed_cases=START[receiver]-1,
            newly_registered_input_cases=37,completed_receiver_cases_rerun=0)
        if receiver=='iris':summaries[receiver]['recovered_preexisting_inputs_newly_decoded']=715
        write_json(out/receiver/'summary.json',summaries[receiver])
    write_json(out/'completion.json',dict(status='complete',N=1024,rate='1/2',hydrophone=2,
        receivers=summaries,published_prefix_commit=COMMIT,fresh_local_receiver_cases=789,
        common_five_physical_hashes_verified_cases=9024,new_physical_input_cases=37,
        recovered_physical_input_cases=715,historical_equivalence_claimed_for_new37=False,
        old_remote_states='publisher SHA audit; not freshly rehashed here',h1_n2048_remained_paused_during_h2=True))
    write_json(out/'provenance.json',dict(prefix_commit=COMMIT,
        old_daria_source_commit=OLD_DARIA,local_daria_source_commit=SCIENCE['daria'],iris_source_commit=SCIENCE['iris'],
        scientific_kernel_compatibility='scientific-kernel-compatibility.json',
        config_schema_bytes_claimed_identical=False,canonical_configuration_sha256=input_validation['canonical_configuration_sha256'],
        recorded_runtime_configuration_sha256=input_validation['recorded_runtime_configuration_sha256'],
        state_verification='fresh789 local states; old17259 states publisher audit only',
        cross_platform_full_state_equivalence_claimed=False,performance_or_speed_ranking_claimed=False,
        binary_states_or_waveforms_uploaded=False,prior_bootstrap_failure_preserved=True))
    for name in ('export_h2.py','publication_common.py','verify_package.py','test_publication.py'):
        copy(out,name,Path(__file__).with_name(name))
    (out/'README.md').write_text('''# H2: N=1024, code rate 1/2\n\nDARIA s2-log and IRIS-BP each have 9,024 completed cases, 192 complete capture/SNR cells and 48 complete SNR aggregates. Every decoded case stays in the BER denominator, including rejected words. BER is total payload errors divided by total payload bits.\n\nThe original 8,987 DARIA and 8,272 IRIS cases are preserved from the exact published records. This continuation adds only 37 DARIA and 752 IRIS cases. Among the 752 physical inputs, 715 exactly reproduce the five physical hashes recorded by the earlier DARIA run; the remaining 37 are newly registered inputs. Both receivers use the same five physical-input hashes for all 9,024 cases. No historical-equivalence claim is made for the new 37. Canonical and runtime configuration bytes have different schema versions, retained separately.\n\nThe 789 new saved states were freshly SHA-verified; original remote states rely on the preserved publisher audits and are not claimed freshly rehashed. Each receiver passed its two-case native/optimized full-state check. Scientific kernel hashes and native settings are retained; no cross-platform state equality or speed ranking is claimed. The first bootstrap failure is preserved. H1 N=2048 remained paused during this H2 run.\n\nRaw waveforms, payload arrays and binary solver states remain local, excluded from this Git package. Source/config/control evidence and receipt/marker archives are included. `SHA256.json` seals all ordinary package files.\n\nVerify without Julia or the original run directories:\n\n```sh\npython3.11 -B verify_package.py .\n```\n''')
    import verify_package
    report=verify_package.verify(out,check_inventory=False)
    write_json(out/'validation.json',report)
    verify_package.seal(out)
    print(json.dumps(verify_package.verify(out),sort_keys=True,indent=2),flush=True)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('output',type=Path)
    export(parser.parse_args().output.resolve())
