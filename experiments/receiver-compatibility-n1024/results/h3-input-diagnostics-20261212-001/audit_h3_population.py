"""Population-wide hash reconciliation; never equates unequal waveform hashes."""
from pathlib import Path
from collections import Counter
import csv, hashlib, json, tarfile, tomllib
ROOT=Path(__file__).resolve().parent.parent
OUT=ROOT/'outputs/h3-input-diagnostics-20261212-001'
E=OUT/'evidence'
sha=lambda b:hashlib.sha256(b).hexdigest()
def rows(name):
    data=list(csv.DictReader((E/name).open(newline='')))
    result={r['case_id']:r for r in data};assert len(data)==len(result)==9024
    return result
old=rows('acer-original-reference.csv');new=rows('acer-corrected-reference.csv');tp=rows('thinkpad-reference.csv')
ids=[f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}' for p in ('p025','p05','p15') for c in range(1,5) for s in range(0,31,2) for f in range(1,48)]
assert set(old)==set(new)==set(tp)==set(ids)
stage_keys=[x+'_sha256' for x in ('transmitted','replayed','noise','received','corrected')]
fields=list(next(iter(new.values())))
def differences(a,b):return [k for k in fields if a[k]!=b[k]]
def identity_matches(actual,expected):
    return all(float(actual[k])==float(v) if k=='snr_db' else str(actual[k])==v for k,v in expected.items())
counts=Counter(); first=Counter(); comparisons=[]; repairs=[]
for pos,id in enumerate(ids,1):
    diff=differences(new[id],tp[id]);counts.update(diff)
    fst=next((k for k in stage_keys if k in diff),'none');first[fst]+=1
    comparisons.append({'position':pos,'case_id':id,'executing_host':'Acer' if pos<=6000 else 'ThinkPad',
        'reference_fields_equal':not diff,'first_waveform_difference':fst,
        **{k+'_equal':new[id][k]==tp[id][k] for k in fields if k!='case_id'}})
    changed=differences(old[id],new[id])
    if changed:repairs.append({'case_id':id,'first_differing_stage':next(k for k in stage_keys if k in changed),
        'differences':{k:{'original':old[id][k],'corrected':new[id][k]} for k in changed}})
assert {r['case_id'] for r in repairs}=={f'p05-snr{s:02d}-red4-h3-f21' for s in range(0,31,2)}
receipt_index=[]
for attempt in ('daria-s2log-h3-campaign-20261211-001','daria-s2log-h3-reference-repair-20261212-001'):
    folder=ROOT/'outputs'/attempt; run_sha=sha((folder/'run.toml').read_bytes())
    for p in sorted((folder/'cases').glob('*.toml')):
        data=p.read_bytes();r=tomllib.loads(data.decode());id=r['case_id']
        marker_bytes=(folder/'case_completion'/p.name).read_bytes();marker=tomllib.loads(marker_bytes.decode())
        assert sha(data)==marker['receipt_sha256'] and r['state_sha256']==marker['state_sha256']
        assert r['run_sha256']==marker['run_sha256']==run_sha
        assert identity_matches(r['input_identity'],new[id]),id
        receipt_index.append({'case_id':id,'host':'Acer','receipt_sha256':sha(data),
            'marker_sha256':sha(marker_bytes),'state_sha256':r['state_sha256'],'run_sha256':run_sha,
            'matches_host_reference':True,'matches_thinkpad_reference':identity_matches(r['input_identity'],tp[id]),
            'raw_state_rehashed_in_this_audit':False})
assert len(receipt_index)==6000 and {r['case_id'] for r in receipt_index}==set(ids[:6000])
with tarfile.open(E/'thinkpad-tail-receipts.tar.gz') as t:
    members={m.name:m for m in t.getmembers() if m.isfile()}
    run_sha=sha((E/'thinkpad-tail-run.toml').read_bytes())
    for name,member in members.items():
        if not name.startswith('cases/'):continue
        data=t.extractfile(member).read();r=tomllib.loads(data.decode());id=r['case_id']
        marker_bytes=t.extractfile('case_completion/'+id+'.toml').read();marker=tomllib.loads(marker_bytes.decode())
        assert sha(data)==marker['receipt_sha256'] and r['state_sha256']==marker['state_sha256']
        assert r['run_sha256']==marker['run_sha256']==run_sha
        assert identity_matches(r['input_identity'],tp[id]),id
        receipt_index.append({'case_id':id,'host':'ThinkPad','receipt_sha256':sha(data),
            'marker_sha256':sha(marker_bytes),'state_sha256':r['state_sha256'],'run_sha256':run_sha,
            'matches_host_reference':True,'matches_thinkpad_reference':True,
            'raw_state_rehashed_in_this_audit':False})
assert len(receipt_index)==9024 and {r['case_id'] for r in receipt_index}==set(ids)
assert {r['case_id'] for r in receipt_index if r['host']=='ThinkPad'}==set(ids[6000:])
for name,records in [('population-hash-comparison.csv',comparisons),('population-receipt-bindings.csv',receipt_index)]:
    with (OUT/name).open('w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(records[0]));w.writeheader();w.writerows(records)
summary={'schema_version':1,'canonical_cases':9024,'acer_executed_cases':6000,'thinkpad_executed_tail_cases':3024,
    'unique_executed_case_ids':9024,'missing_ids':0,'overlapping_ids':0,
    'receipt_marker_run_bindings_checked':9024,'receipts_equal_respective_host_reference':9024,
    'recorded_reference_rows_compared':9024,'reference_field_mismatch_counts':dict(counts),
    'first_waveform_difference_counts':dict(first),'exact_full_reference_matches':sum(not differences(new[id],tp[id]) for id in ids),
    'acer_executed_cases_equal_thinkpad_reference':sum(r['host']=='Acer' and r['matches_thinkpad_reference'] for r in receipt_index),
    'external_thinkpad_waveform_identity_verified':False,'scientific_union_authenticated':False,
    'population_hash_audit_complete':True,'population_numerical_reconciliation_complete':False,
    'numerical_equivalence_criterion':'No approximate criterion accepted; exact byte identity remains required.',
    'raw_states_rehashed_in_this_audit':0,'raw_state_scope':'Existing Acer 6000-state audit remains separate; this audit checks receipt/marker/run bindings only.',
    'scope':'Compare all 9024 recorded reference rows; this does not regenerate the unexecuted Acer tail or provide ThinkPad raw-array differences.',
    'no_production_receiver_reruns':True}
(OUT/'population-audit.json').write_text(json.dumps(summary,indent=2)+'\n')
repair={'changed_rows':16,'first_differing_stage':'replayed','unchanged_fields':[k for k in fields if all(k not in r['differences'] for r in repairs)],
    'cause':'unresolved','original_pre_repair_waveform_arrays_available':False,
    'interpretation':'Identical transmitted hashes and seeds localize the first recorded discrepancy to capture replay/resampling, before noise scaling. Hashes alone cannot identify the operation, magnitude, or cause.',
    'changes':repairs}
(OUT/'repair-diagnosis.json').write_text(json.dumps(repair,indent=2)+'\n')
print(json.dumps(summary,indent=2))
