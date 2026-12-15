#!/usr/bin/env python3.11
"""Verify complete H2 package offline; does not require Julia or saved states."""
import argparse
from pathlib import Path
from publication_common import *

def inventory(root):
    result={}
    for path in sorted(Path(root).rglob('*')):
        need(not path.is_symlink(),'Linked package artifact')
        if path.is_file() and path.name!='SHA256.json' and '__pycache__' not in path.parts:
            result[str(path.relative_to(root))]=dict(sha256=hash_file(path),bytes=path.stat().st_size)
    return result
def seal(root):
    need(not (root/'SHA256.json').exists(),'Package already sealed; preserve it unchanged')
    write_json(root/'SHA256.json',inventory(root))
def verify(root,check_inventory=True):
    root=Path(root);actual=inventory(root)
    if check_inventory:need(actual==document(root/'SHA256.json'),'Sealed package hash/size inventory differs')
    need(max(x['bytes'] for x in actual.values())<50*1024**2,'An ordinary Git artifact exceeds50MiB')
    need(not any(scientific_binary(name) for name in actual),'Binary array/state/platform file included directly')
    for name,entry in document(root/'published-files.json').items():
        data=(root/name).read_bytes();oid=hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
        need(entry['commit']==COMMIT and oid==entry['git_blob_oid'] and sha(data)==entry['sha256'] and
             len(data)==entry['bytes'],'Exact published Git blob authentication differs')
    rows,maps=reconstruct(root)
    expected_errors={'daria':5389652,'iris':7660749}
    completion=document(root/'completion.json')
    need((completion['status'],completion['N'],completion['rate'],completion['hydrophone'])==('complete',1024,'1/2',2) and
         completion['fresh_local_receiver_cases']==789 and completion['common_five_physical_hashes_verified_cases']==9024 and
         completion['new_physical_input_cases']==37 and completion['recovered_physical_input_cases']==715 and
         completion['historical_equivalence_claimed_for_new37'] is False,'Completion scope/physical input classification')
    fresh=document(root/'fresh-state-audit.json')
    need(fresh['status']=='passed' and fresh['fresh_cases']==789 and fresh['old_remote_state_bytes_rehashed'] is False and
         fresh['binary_states_uploaded'] is False,'Fresh versus publisher state audit boundary')
    pairs=archive((root/'receipts-and-markers.tar.gz').read_bytes())
    for receiver,records in rows.items():
        csvdata=csv_rows((root/receiver/'frames.csv').read_bytes())
        need(len(csvdata)==9024 and all(dict((k,str(v)) for k,v in row.items())==raw for row,raw in zip(records,csvdata)),
             'Full frame CSV differs from raw authenticated records')
        t=totals(records);summary=document(root/receiver/'summary.json')
        need(t['payload_bits']==38989696 and t['payload_errors']==expected_errors[receiver] and
             summary['totals']==t and summary['status']=='complete' and summary['completed_cases']==9024 and
             summary['all_decodes_in_denominator'] is True and summary==completion['receivers'][receiver],'Complete count-weighted totals')
        for name,cell,count in [('cells.csv',True,192),('ber_vs_snr.csv',False,48)]:
            generated=aggregate(records,cell);table=csv_rows((root/receiver/name).read_bytes())
            need(len(table)==count and [dict((k,str(v)) for k,v in x.items()) for x in generated]==table,
                 'Complete aggregation must use every raw case and summed denominator')
        audit=fresh['receivers'][receiver]
        need(audit['cases']==len(audit['inventory'])==9025-START[receiver] and
             audit['bytes']==sum(x['bytes'] for x in audit['inventory']),'Fresh state inventory count/bytes')
        for row,inv in zip(records[START[receiver]-1:],audit['inventory']):
            need((row['case_id'],row['population_case_index'],row['state_sha256'],row['state_bytes'])==
                 (inv['case_id'],inv['case_index'],inv['sha256'],inv['bytes']),'Fresh state SHA/receipt inventory binding')
        base=root/f'evidence/current/control/{receiver}'
        run_data=(base/'run.toml').read_bytes();run=toml(run_data);reg=document(base/'registration.json')
        need(reg['run_sha256']==sha(run_data),'Current source registration binding')
        native=document(base/'preflight-passed.json');end=document(base/'terminal.json')
        need(native['status']=='passed' and native['run_sha256']==sha(run_data) and
             native['case_indices']==[START[receiver],START[receiver]+1] and
             native['native_optimized_full_state_exact'] and native['state_readback_before_scoring'] and
             end['state']=='complete' and end['completed_new_cases']==9025-START[receiver] and
             end['combined_completed_cases']==9024 and end['run_sha256']==sha(run_data),'Native preflight/completion proof')
        need(end['summary_sha256']==hash_file(root/f'evidence/current/output/{receiver}/summary.json'),'Native summary binding')
    archived=archive((root/'frozen-source-snapshots.tar.gz').read_bytes())
    omitted=document(root/'excluded-local-binary-sources.json');sources=document(root/'source-inventory.json')
    want=set()
    for receiver,items in sources.items():
        run=load(root/f'evidence/current/control/{receiver}/run.toml');need(items==run['files'],'Source inventory/run binding')
        original=maps[receiver+'-local-scientific'];indexed={x['path']:x['sha256'] for x in items}
        for rec in original.values():need(indexed.get(rec['path'])==rec['sha256'],'Original scientific source omitted')
        for row in items:
            digest=row['sha256'];name='source_snapshot/'+digest
            if digest in omitted:need(name not in archived,'Excluded binary source uploaded')
            else:
                need(name in archived and sha(archived[name])==digest and not scientific_binary(row['path']) and
                     not archived[name].startswith(b'\x7fELF'),'Source bytes or binary policy differ');want.add(name)
    need(set(archived)==want,'Source archive has unregistered content')
    compatibility=document(root/'scientific-kernel-compatibility.json')
    need(compatibility['status']=='passed' and compatibility['scientific_kernels_equal'] and
         compatibility['wrapper_runtime_byte_identity_claimed'] is False and
         compatibility['cross_platform_full_state_equality_claimed'] is False,'Scientific compatibility boundary')
    for label,comparison in compatibility['comparisons'].items():
        old={k.replace('\\','/'):v for k,v in maps[label].items()}
        new={k.replace('\\','/'):v for k,v in maps[comparison['receiver']+'-local-scientific'].items()}
        need(comparison['kernel_count']==len(comparison['matches'])>=(40 if comparison['receiver']=='daria' else 11),
             'Scientific kernel inventory count')
        for key,digest in comparison['matches'].items():need(old[key]['sha256']==new[key]['sha256']==digest,'Scientific kernel mismatch')
    inputs=archive((root/'input-case-metadata.tar.gz').read_bytes());ids=population()
    done=load(root/'evidence/inputs/completion.toml');reference=load(root/'evidence/inputs/reference.toml')
    validation=document(root/'evidence/inputs/input-validation.json')
    need(validation['status']=='passed' and validation['cases']==752 and validation['recovered_preexisting_cases_exact']==715 and
         validation['newly_registered_cases']==37 and validation['historical_equivalence_claimed_for_new37'] is False and
         validation['completion_sha256']==hash_file(root/'evidence/inputs/completion.toml') and
         validation['validator_sha256']==hash_file(root/'evidence/inputs/h2_verify_inputs.py'),'Input independent validation binding')
    need(set(inputs)=={f'cases/{case}.toml' for case in ids[8272:]} and reference['metadata']['all_cases_new'] is False,
         'Input metadata scope')
    for case in ids[8272:]:
        data=inputs[f'cases/{case}.toml'];need(sha(data)==done['cases'][case],'Input case metadata hash')
        metadata=toml(data);expected=reference['cases'][case]
        for key in MATCH:need(metadata['canonical_identity'][key]==expected[key],'Input case metadata identity')
        rec=toml(pairs[f'iris/cases/{case}.toml'])
        need(rec['input_identity']['canonical_case_metadata_sha256']==sha(data),'Receiver/input case metadata binding')
    prior=document(root/'evidence/prior-attempt-001/control/failure.json')
    repair=document(root/'evidence/current/manual-bootstrap-repair.json')
    need(prior['automatic_retry'] is False and repair['old_completed_receiver_cases_recomputed']==0 and
         repair['failed_attempt_case_attempts']==0 and repair['failed_attempt_saved_states']==0 and
         repair['workers_or_mathematics_changed'] is False,'Failed bootstrap provenance')
    return dict(status='passed',receiver_populations=2,metric_cases_per_receiver=9024,
        raw_receipt_marker_pairs=18048,fresh_local_saved_states_sha_verified=789,
        preserved_remote_states_publisher_audit_only=17259,complete_cells_per_receiver=192,
        complete_snr_aggregates_per_receiver=48,common_five_physical_hashes_verified_cases=9024,
        newly_registered_physical_input_cases=37,recovered_preexisting_physical_input_cases=715,
        payload_bits_per_receiver=38989696,payload_errors=expected_errors,
        binary_solver_states_waveforms_or_platform_binaries_uploaded=False)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('root',type=Path,nargs='?',default=Path(__file__).resolve().parent)
    print(json.dumps(verify(parser.parse_args().root),indent=2,sort_keys=True))
