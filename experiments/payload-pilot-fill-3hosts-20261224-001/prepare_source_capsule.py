#!/usr/bin/env python3.11
"""Build/check source and scalar witnesses only; never run a receiver or campaign."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import stat
import tempfile
import tomllib
import zipfile

HERE = Path(__file__).resolve().parent
PARENT = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/payload-pilot-fill-20261223-002')
REG_SHA = '3b78bca7c315aeeb1a41d01f0e9f112b95d379cf1c12e0a3b1137f932ad703e0'
REF_SHA = 'e8b4f640776888cd2deb7ff1507fc6283397d6c93dab8f95bf169279e65c7e4a'
IMPL_SHA = 'e47a51cc1cc267c45a56615b30445861b2a0c5c2c0663395390b986420858243'
SOURCE_COMMIT = '8a5c37ac8bdaf074098afed2b2981cd6ce61671f'
MANIFEST = 'source_capsule_manifest.json'
ARCHIVE = 'source_capsule.zip'
INTERNAL_MANIFEST = 'CAPSULE_MANIFEST.json'
LDPC = 'project/sources/runtime/cache/sonique/research/jade/JadeCore/tools/ldpc/'
BINARY_ALLOW = {
    LDPC+'make-gen': ('5af29a291985b334ac312a2b3314d02d3538e2de438b077ccf26858da4c78fa8',43968),
    LDPC+'make-ldpc': ('fa8b613a7297977858bdeaf44cc9c3fa9f49d90ed7c294b23330b36041716a23',49392),
    LDPC+'print-pchk': ('1f573dab0d4de11ca77054700b32943ec389806929305836b223457620919d53',44984),
    LDPC+'src/randfile': ('8d79aab59051e2a26fd8c042418d83cd00fdf5a0356f440e654de6bac94888fb',100000),
}
FORBIDDEN = {'.mat','.wav','.jls','.flac','.mp3','.mp4','.npy','.npz','.h5','.hdf5','.bin'}
RECEIVERS = ('standard_ofdm','partial_fft')
HASH_FIELDS = ('payload_sha256','transmitted_sha256','replayed_sha256',
               'noise_sha256','received_sha256','corrected_sha256')
SCORE_FIELDS = ('payload_errors','payload_bits','syndrome','crc_valid','known_bits_valid',
                'strict_accepted','word_sha256','decoded_payload_sha256','decoder_iterations')
GATE_CHECKS = ('input_hashes_equal','acquisition_samples_equal','acquisition_diagnostics_equal',
               'decoded_states_equal','payload_scores_equal','native_public_sources_unchanged',
               'source_function_asts_unmodified','scored_only_after_durable_readback')


def need(value, message):
    if not value:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(value):
    return (json.dumps(value,sort_keys=True,indent=2,allow_nan=False)+'\n').encode()


def toml(data):
    return tomllib.loads(data.decode('utf-8'))


def safe_name(name):
    p = PurePosixPath(name)
    need(not p.is_absolute() and p.parts and all(x not in ('..','.') for x in p.parts)
         and '\\' not in name and ':' not in name and all(ord(c)>=32 for c in name)
         and str(p)==name, 'Unsafe archive path: '+name)
    need(p.suffix.lower() not in FORBIDDEN, 'Physical/state file forbidden: '+name)
    return name


def read_regular(path):
    path = Path(path)
    need(not any(p.is_symlink() for p in (path,*path.parents)), 'Symlink source: '+str(path))
    before = path.stat()
    need(stat.S_ISREG(before.st_mode), 'Not a regular file: '+str(path))
    data = path.read_bytes()
    after = path.stat()
    need((before.st_size,before.st_mtime_ns,before.st_ino)==
         (after.st_size,after.st_mtime_ns,after.st_ino), 'Source changed during read: '+str(path))
    return data


def audited_source(relative, data):
    safe_name(relative)
    if relative in BINARY_ALLOW:
        need((sha(data),len(data))==BINARY_ALLOW[relative], 'LDPC binary pin mismatch: '+relative)
        if not relative.endswith('randfile'):
            need(data.startswith(b'\x7fELF'), 'Expected Linux ELF LDPC tool')
    else:
        need(b'\0' not in data, 'Unapproved binary source: '+relative)
        data.decode('utf-8')


def inventory_check(files, rows, root, prefix):
    mapped=[]
    for row in rows:
        rel = Path(row['path']).relative_to(root).as_posix()
        name = safe_name(prefix+'/'+rel)
        need(name in files, 'Missing registered source: '+name)
        data=files[name]
        need(sha(data)==row['sha256'] and len(data)==row['bytes'], 'Registered source mismatch: '+name)
        audited_source(rel,data)
        mapped.append(dict(original_path=row['path'],path=name,sha256=sha(data),bytes=len(data)))
    return mapped


def validate_witnesses(files, reg):
    def j(name): return json.loads(files['witness/'+name])
    gate=toml(files['witness/gate/result.toml'])
    report=j('gate/report.json'); terminal=j('gate/terminal.json'); started=j('gate/started.json')
    need(gate['status']=='passed' and all(gate[k] is True for k in GATE_CHECKS), 'Gate not passed')
    need(gate['registration_sha256']==REG_SHA and gate['reference_registration_sha256']==REF_SHA,
         'Gate registration mismatch')
    for key in ('acquisition_sha256','gate_script_sha256','original_grid_source_sha256'):
        need(gate[key]==reg[key], 'Gate source pin mismatch: '+key)
    for key in ('historical_sample_identity_verified','archived_grid_sample_identity_verified'):
        need(gate[key] is False, 'Gate cannot promote historical sample identity')
    need(report['result_sha256']==sha(files['witness/gate/result.toml']), 'Gate TOML/report link')
    need({k:v for k,v in report.items() if k not in ('result_sha256','started_sha256')}==gate,
         'Gate JSON and TOML contents differ')
    need(report['started_sha256']==sha(files['witness/gate/started.json']), 'Gate start/report link')
    need(terminal['status']=='passed' and terminal['exit_code']==0 and
         terminal['report_sha256']==sha(files['witness/gate/report.json']) and
         terminal['started_sha256']==report['started_sha256'], 'Gate terminal binding')
    cases=toml(files['witness/gate/cases.toml'])['cases']
    ids=[c['case_id'] for c in cases]
    need(len(ids)==len(set(ids))==14 and gate['comparison_case_ids']==ids and
         gate['comparison_cases']==14, 'Gate case set mismatch')
    need(gate['case_list_sha256']==sha(files['witness/gate/cases.toml'])==started['case_list_sha256'],
         'Gate case list binding')
    need(started['registration_sha256']==REG_SHA and started['gate_script_sha256']==reg['gate_script_sha256'],
         'Gate start source binding')
    exact=[line for line in files['witness/gate/worker.log'].decode().splitlines()
           if line.startswith('GENERALIZED_GATE_EXACT ')]
    need(exact==['GENERALIZED_GATE_EXACT '+i+' receivers=2' for i in ids], 'Gate exact-case log mismatch')
    proof=j('preflight.json'); budget=j('preflight-disk-budget.json')
    need(proof['status']=='passed' and proof['registration_sha256']==REG_SHA and proof['case_count']==14
         and proof['completed_case_ids']==ids and proof['saved_states_reused_in_campaign'] is True,
         'Preflight proof invalid')
    need(proof['gate_report_sha256']==sha(files['witness/gate/report.json']) and
         proof['disk_budget_sha256']==sha(files['witness/preflight-disk-budget.json']) and
         budget['sufficient'] is True and budget['minimum_free_disk_bytes']==10*1024**3,
         'Preflight gate/disk proof binding')
    ast=j('preflight-attempt/started.json'); aft=j('preflight-attempt/finished.json')
    need(ast['phase']=='preflight' and ast['run_sha256']==REG_SHA and ast['case_ids']==ids and
         ast['case_list_sha256']==sha(files['witness/preflight-attempt/cases.toml']) and
         files['witness/preflight-attempt/cases.toml']==files['witness/gate/cases.toml'],
         'Preflight attempt case binding')
    need(aft['status']=='passed' and aft['exit_code']==0 and aft['completed_cases']==14 and
         aft['started_sha256']==sha(files['witness/preflight-attempt/started.json']), 'Preflight terminal binding')
    gate_rows={c['case_id']:c for c in gate['cases']}
    plan={c['case_id']:c for c in toml(files['provenance/parent_case_plan.toml'])['cases']}
    configs={c['configuration']:c for c in reg['configurations']}
    for spec in cases:
        cid=spec['case_id']; row=gate_rows[cid]; base='witness/cases/'+cid+'/'
        need(spec==plan[cid], 'Witness not an exact original scientific plan row')
        inp=toml(files[base+'input.toml']); marker=toml(files[base+'complete.toml'])
        need(marker['status']=='complete' and marker['run_sha256']==REG_SHA and marker['case_id']==cid,
             'Witness completion identity invalid')
        need(set(marker['artifacts'])=={'input.toml','state.jls','standard_ofdm.toml','partial_fft.toml'},
             'Unexpected completion artifact set')
        for field in spec:
            need(inp[field]==spec[field], 'Witness scientific coordinate mismatch: '+field)
        need(inp['run_sha256']==REG_SHA and inp['configuration_sha256']==configs[spec['configuration']]['configuration_sha256']
             and inp['capture_sha256']==reg['capture_files'][spec['red']-1]['sha256'], 'Witness source/capture binding')
        for field in HASH_FIELDS:
            need(inp[field]==row['input_hashes'][field], 'Canonical input witness mismatch: '+field)
        for field in ('N','rate','pilot','configuration','configuration_sha256','graph_sha256','capture_sha256',
                      'frame','hydrophone','red','snr_db','snapshot','payload_seed','noise_seed','noise_power','reference_power'):
            need(inp[field]==row[field], 'Gate/preflight coordinate or input diagnostic mismatch: '+field)
        for name in ('input.toml','standard_ofdm.toml','partial_fft.toml'):
            need(marker['artifacts'][name]==sha(files[base+name]), 'Witness artifact hash mismatch')
        for receiver in RECEIVERS:
            score=toml(files[base+receiver+'.toml'])
            need(score['run_sha256']==REG_SHA and score['case_id']==cid and score['status']=='complete'
                 and score['numerical_status']=='passed' and score['saved_state_readback_exact'] is True,
                 'Receiver witness not complete/readback verified')
            need(score['input_sha256']==sha(files[base+'input.toml']) and
                 score['state_sha256']==marker['artifacts']['state.jls'], 'Receiver witness input/state links')
            for field in SCORE_FIELDS:
                need(score[field]==row['receiver_scores'][receiver][field], 'Canonical score mismatch: '+field)
    return dict(case_count=14,input_hash_equalities=84,receiver_score_equalities=252,
                compact_case_receipts=56,full_state_arrays_included=False,
                gate_and_preflight_state_bytes_reverified=False,
                limitation='Original state hashes/readback attestations are preserved; JLS bytes are excluded and not rechecked here.')


def assemble(run, output):
    reg_data=read_regular(run/'registration.toml'); need(sha(reg_data)==REG_SHA,'Wrong parent registration')
    reg=toml(reg_data); files={}; roles={}; origins={}
    def add(name,path,role):
        safe_name(name); need(name not in files,'Duplicate member '+name)
        files[name]=read_regular(path); roles[name]=role; origins[name]=str(path)
    for row in reg['source_files']:
        rel=Path(row['path']).relative_to(run/'frozen').as_posix()
        add('frozen/'+rel,Path(row['path']),'parent_frozen_source')
    current=inventory_check(files,reg['source_files'],run/'frozen','frozen')
    need(len(current)==460 and sum(x['bytes'] for x in current)==22777660,'Parent source count/size drift')
    ref_data=files['frozen/provenance/reference_registration.toml']; need(sha(ref_data)==REF_SHA,'Wrong native reference')
    ref=toml(ref_data); reference=[]
    for row in ref['source_files']:
        rel=Path(row['path']).relative_to(Path(ref['output_root'])/'frozen').as_posix()
        alias='frozen/'+rel
        if alias not in files or sha(files[alias])!=row['sha256']:
            alias='reference_source/'+rel; add(alias,Path(row['path']),'native_reference_only_source')
        need(sha(files[alias])==row['sha256'] and len(files[alias])==row['bytes'],'Reference source mismatch')
        audited_source(rel,files[alias])
        reference.append(dict(original_path=row['path'],path=alias,sha256=row['sha256'],bytes=row['bytes']))
    need(len(reference)==449 and sum(x['path'].startswith('reference_source/') for x in reference)==14,
         'Reference closure cardinality drift')
    for source,name in [('registration.toml','parent_registration.toml'),('preparation.json','parent_preparation.json'),
                        ('authorization.json','parent_authorization.json'),('case-plan.toml','parent_case_plan.toml')]:
        add('provenance/'+name,run/source,'historical_parent_provenance')
    for name in ('result.toml','report.json','started.json','terminal.json','cases.toml','worker.log'):
        add('witness/gate/'+name,run/'gate'/name,'canonical_parent_gate_witness')
    for name in ('preflight.json','preflight-disk-budget.json'):
        add('witness/'+name,run/name,'canonical_parent_preflight_witness')
    for name in ('cases.toml','started.json','finished.json'):
        add('witness/preflight-attempt/'+name,run/'attempts/000001-preflight'/name,'canonical_parent_preflight_attempt')
    for cid in json.loads(files['witness/preflight.json'])['completed_case_ids']:
        for name in ('input.toml','standard_ofdm.toml','partial_fft.toml','complete.toml'):
            add('witness/cases/'+cid+'/'+name,run/'cases'/cid/name,'canonical_parent_scalar_receipt')
    # Root owns the checkpoint. Copy exact bytes as an immutable capsule binding, not new authority.
    for name in ('checkpoint.json','checkpoint_cases.json'):
        add('provenance/'+name,output/'evidence'/name,'historical_parent_drain_checkpoint')
    witness=validate_witnesses(files,reg)
    implementation=[dict(path=x['path'].removeprefix('frozen/implementation/'),sha256=x['sha256'],bytes=x['bytes'])
                    for x in current if x['path'].startswith('frozen/implementation/')]
    need(sha(json.dumps(implementation,sort_keys=True).encode())==IMPL_SHA,'Local implementation tree pin mismatch')
    manifest=dict(schema_version=1,status='source_capsule_verified_not_executable',
        capsule_id=output.name,parent_run_id=reg['run_id'],parent_run_path_reference=str(run),
        parent_registration_sha256=REG_SHA,parent_source_commit=SOURCE_COMMIT,
        source_commit_claim=reg['source_commit_claim'],implementation_origin=reg['implementation_origin'],
        local_implementation_sha256=IMPL_SHA,source_files=460,source_bytes=22777660,
        reference_source_files=449,reference_aliased_files=435,reference_additional_files=14,
        reference_additional_bytes=sum(len(v) for k,v in files.items() if k.startswith('reference_source/')),
        parent_source_map=current,reference_source_map=reference,configurations=reg['configurations'],
        captures=[dict(**x,included=False,path_is_original_host_reference_only=True) for x in reg['capture_files']],
        binary_configuration_and_tool_whitelist=[dict(path='frozen/'+k,sha256=v[0],bytes=v[1],
            role='static_ldpc_configuration_table' if k.endswith('randfile') else 'linux_elf_ldpc_generator_tool')
            for k,v in BINARY_ALLOW.items()],
        witness_validation=witness,checkpoint_sha256=sha(files['provenance/checkpoint.json']),
        checkpoint_cases_sha256=sha(files['provenance/checkpoint_cases.json']),
        historical_sample_identity_verified=False,archived_grid_sample_identity_verified=False,
        historical_sample_identity_basis=reg['historical_sample_identity_basis'],
        portable_consumer_implemented=False,numerical_launch_authorized=False,automatic_launch_authorized=False,
        publication_scope='queue_and_source_and_compact_scalar_witnesses_only',
        original_parent_authorization_is_historical_only=True,full_receiver_states_included=False,
        physical_recordings_included=False,julia_runtime_included=False,julia_depot_artifacts_included=False,
        original_julia_path_reference=reg['julia'],original_julia_sha256=reg['julia_sha256'],
        missing_registered_source_files=[],
        pending_host_requirements=['Separately frozen host/shard consumer and exact assignment guard',
            'Host-specific absolute-path, existing numerical-lock and durable-write rebinding',
            'Julia 1.12.6 and compatible dependency/JLL artifacts; no runtime/depot bundled',
            'Four separately authorized physical captures matching registered hashes',
            'Windows replacement/build of Linux-only LDPC ELF tools with graph-identity gate',
            'Actual-host native-versus-speed01 gate and canonical input/score witness comparison',
            'Actual-host resource/storage preflight, owner acknowledgement and explicit launch authorization'],
        files=[dict(path=k,original_path=origins[k],sha256=sha(v),bytes=len(v),role=roles[k])
               for k,v in sorted(files.items())])
    manifest['inventory_files']=len(files);manifest['inventory_bytes']=sum(map(len,files.values()))
    return manifest,files


def archive_bytes(manifest, files):
    content=dict(files);content[INTERNAL_MANIFEST]=json_bytes(manifest)
    out=io.BytesIO()
    with zipfile.ZipFile(out,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for name,data in sorted(content.items()):
            info=zipfile.ZipInfo(safe_name(name),(1980,1,1,0,0,0));info.create_system=3
            info.external_attr=(stat.S_IFREG|0o644)<<16;info.compress_type=zipfile.ZIP_DEFLATED
            z.writestr(info,data,compress_type=zipfile.ZIP_DEFLATED,compresslevel=9)
    return out.getvalue()


def verify(output):
    manifest_data=read_regular(output/MANIFEST); m=json.loads(manifest_data)
    archive=read_regular(output/ARCHIVE)
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        names=z.namelist();need(len(names)==len(set(names)),'Duplicate ZIP member')
        for info in z.infolist():
            safe_name(info.filename)
            need(info.create_system==3 and stat.S_ISREG(info.external_attr>>16)
                 and info.file_size<=32*1024**2,'Unsafe/nonregular or oversized ZIP member')
        expected={r['path'] for r in m['files']}|{INTERNAL_MANIFEST}
        need(set(names)==expected,'ZIP inventory mismatch')
        need(z.read(INTERNAL_MANIFEST)==manifest_data,'External/internal manifest mismatch')
        files={r['path']:z.read(r['path']) for r in m['files']}
        for row in m['files']:
            need((sha(files[row['path']]),len(files[row['path']]))==(row['sha256'],row['bytes']),
                 'ZIP file pin mismatch: '+row['path'])
        # Real offline extraction/readback; no member is executed.
        with tempfile.TemporaryDirectory(prefix='capsule-offline-',dir=output) as target:
            z.extractall(target)
            for row in m['files']:
                need(read_regular(Path(target)/row['path'])==files[row['path']],'Extracted bytes mismatch')
    reg_data=files['provenance/parent_registration.toml'];reg=toml(reg_data)
    need(sha(reg_data)==REG_SHA==m['parent_registration_sha256'],'Parent registration pin')
    need(reg['source_commit']==SOURCE_COMMIT==m['parent_source_commit'] and
         reg['local_implementation_sha256']==IMPL_SHA==m['local_implementation_sha256'],'Source ancestry/implementation pins')
    need(sha(files['provenance/parent_case_plan.toml'])==reg['case_plan_sha256'],'Parent plan pin')
    need(sha(files['provenance/parent_authorization.json'])==reg['authorization_sha256'],'Parent historical authorization pin')
    prep=json.loads(files['provenance/parent_preparation.json'])
    need(prep['registration_sha256']==REG_SHA and prep['case_plan_sha256']==reg['case_plan_sha256'], 'Preparation binding')
    root=Path(reg['output_root'])/'frozen'
    need(inventory_check(files,reg['source_files'],root,'frozen')==m['parent_source_map'],'Parent source map mismatch')
    refdata=files['frozen/provenance/reference_registration.toml'];need(sha(refdata)==REF_SHA,'Reference registration pin')
    ref=toml(refdata); refmap=m['reference_source_map']
    need(len(refmap)==len(ref['source_files'])==449,'Reference map count')
    for original,mapped in zip(ref['source_files'],refmap,strict=True):
        need(original['path']==mapped['original_path'] and original['sha256']==mapped['sha256'] and
             original['bytes']==mapped['bytes'],'Reference mapping altered')
        data=files[mapped['path']]
        need(sha(data)==original['sha256'] and len(data)==original['bytes'],'Reference mapped bytes mismatch')
        audited_source(Path(original['path']).relative_to(Path(ref['output_root'])/'frozen').as_posix(),data)
    for cfg in reg['configurations']:
        name='frozen/configs/'+cfg['configuration']+'.toml'
        need(name in files and sha(files[name])==cfg['configuration_sha256'],'Configuration mapping mismatch: '+name)
    need(validate_witnesses(files,reg)==m['witness_validation'],'Witness validation summary mismatch')
    need(sha(files['provenance/checkpoint.json'])==m['checkpoint_sha256'] and
         sha(files['provenance/checkpoint_cases.json'])==m['checkpoint_cases_sha256'],'Checkpoint pins')
    checkpoint=json.loads(files['provenance/checkpoint.json'])
    ckcases=json.loads(files['provenance/checkpoint_cases.json'])
    need(checkpoint['parent_registration_sha256']==REG_SHA and
         checkpoint['parent_case_plan_sha256']==reg['case_plan_sha256'] and
         checkpoint['checkpoint_cases_sha256']==m['checkpoint_cases_sha256'] and
         checkpoint['historical_sample_identity_verified'] is False and
         checkpoint['archived_grid_sample_identity_verified'] is False and
         checkpoint['remote_launch_authorized'] is False and
         len(ckcases['cases'])==checkpoint['complete_input_cases']==10160,
         'Drain checkpoint binding/count/scope mismatch')
    checkpoint_map={c['case_id']:c for c in ckcases['cases']}
    for cid in json.loads(files['witness/preflight.json'])['completed_case_ids']:
        need(checkpoint_map[cid]['complete_sha256']==sha(files['witness/cases/'+cid+'/complete.toml']) and
             checkpoint_map[cid]['artifacts']==toml(files['witness/cases/'+cid+'/complete.toml'])['artifacts'],
             'Canonical witness/checkpoint artifact binding mismatch')
    need(m['source_files']==len(reg['source_files'])==460 and m['source_bytes']==22777660 and
         sum(row['bytes'] for row in reg['source_files'])==m['source_bytes'] and
         m['inventory_files']==len(files)==len(m['files'])==547 and
         m['inventory_bytes']==sum(map(len,files.values())) and
         m['reference_additional_files']==sum(k.startswith('reference_source/') for k in files)==14 and
         m['reference_additional_bytes']==sum(len(v) for k,v in files.items() if k.startswith('reference_source/'))==151938,
         'Capsule source/inventory counts drift')
    need(m['configurations']==reg['configurations'] and
         m['captures']==[dict(**x,included=False,path_is_original_host_reference_only=True) for x in reg['capture_files']]
         and m['missing_registered_source_files']==[], 'Source/capture mapping metadata mismatch')
    need(m['portable_consumer_implemented'] is False and m['numerical_launch_authorized'] is False and
         m['automatic_launch_authorized'] is False and m['historical_sample_identity_verified'] is False and
         m['archived_grid_sample_identity_verified'] is False and m['full_receiver_states_included'] is False and
         m['physical_recordings_included'] is False and m['julia_runtime_included'] is False and
         m['julia_depot_artifacts_included'] is False and
         m['original_parent_authorization_is_historical_only'] is True,
         'Capsule readiness/scope promoted')
    need(archive==archive_bytes(m,files),'Archive is not canonical/reproducible')
    return dict(status='passed_source_and_scalar_witnesses_only',source_files=m['source_files'],
        reference_additional_files=m['reference_additional_files'],inventory_files=len(files),
        inventory_bytes=sum(map(len,files.values())),archive_bytes=len(archive),archive_sha256=sha(archive),
        manifest_sha256=sha(manifest_data),witness_validation=m['witness_validation'],
        recordings_states_or_runtime_executed=False,portable_consumer_implemented=False)


def write_identical_or_new(path,data):
    if path.exists():
        need(read_regular(path)==data,'Refusing to overwrite different artifact: '+str(path))
    else:
        with path.open('xb') as f: f.write(data)


def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('command',choices=('build','verify'))
    ap.add_argument('--source-run',type=Path,default=PARENT);ap.add_argument('--output',type=Path,default=HERE)
    args=ap.parse_args();output=args.output.absolute()
    need(output.is_dir(),'Output directory must already exist')
    if args.command=='build':
        manifest,files=assemble(args.source_run.absolute(),output)
        write_identical_or_new(output/MANIFEST,json_bytes(manifest))
        write_identical_or_new(output/ARCHIVE,archive_bytes(manifest,files))
    print(json.dumps(verify(output),sort_keys=True,indent=2))


if __name__=='__main__':
    main()
