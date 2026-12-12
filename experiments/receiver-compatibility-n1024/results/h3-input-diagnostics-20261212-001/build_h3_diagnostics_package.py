"""Package H3-only diagnostics after independent readback and repeat checks."""
from pathlib import Path
import hashlib, json, shutil, sys, tomllib, zipfile
ROOT=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT/'work'))
from compare_h3_arrays import verify,compare
OUT=ROOT/'outputs/h3-input-diagnostics-20261212-001'
PAYLOAD=OUT/'repo_payload';PAYLOAD.mkdir(exist_ok=True)
def sha(p):
    with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def record(p,name):return {'path':name,'bytes':p.stat().st_size,'sha256':sha(p)}
def save(name,obj):
    text=json.dumps(obj,indent=2,allow_nan=False)+'\n'
    (OUT/name).write_text(text,encoding='utf-8');(PAYLOAD/name).write_text(text,encoding='utf-8')
cases=verify(OUT/'acer');assert len(cases)==20
repeat=compare(OUT/'acer',OUT/'acer-repeat',['p05-snr00-red4-h3-f20','p05-snr00-red4-h3-f21'])
assert repeat['exact_all_arrays'] and repeat['compared_cases']==2
save('repeat-comparison.json',repeat)
population=json.loads((OUT/'population-audit.json').read_text())
assert population['receipt_marker_run_bindings_checked']==9024
assert not population['external_thinkpad_waveform_identity_verified']
save('cross-host-comparison.json',{'status':'blocked_missing_thinkpad_raw_arrays',
    'exact_recorded_waveform_identity':False,'max_absolute_difference':None,'relative_l2_norm':None,
    'first_differing_recorded_stage':'transmitted','first_differing_recorded_stage_scope':'All 9024 recorded reference pairs; no cross-host arrays compared.',
    'cross_host_array_cases_compared':0,'approximate_equivalence_criterion_accepted':False,
    'cause':'unresolved; recorded hashes alone cannot distinguish roundoff from substantive input changes',
    'required_counterpart':'Matching ThinkPad transmitted/replayed/noise/received/corrected arrays and saved initial_b0/initial_C0 for the same exported case IDs, with receipt/state bindings.'})
for name in ('population-audit.json','population-hash-comparison.csv','population-receipt-bindings.csv',
             'repair-diagnosis.json','evidence-provenance.json','remote-release-inventory.json'):
    shutil.copyfile(OUT/name,PAYLOAD/name)
scripts=('export_h3_diagnostics.jl','run_h3_diagnostics.ps1','prepare_h3_diagnostics.py','audit_h3_population.py',
         'compare_h3_arrays.py','test_h3_array_comparator.py','verify_h3_diagnostics.py','build_h3_diagnostics_package.py')
for name in scripts:shutil.copyfile(ROOT/'work'/name,PAYLOAD/name)
for label in ('acer','acer-repeat'):
    runtime=tomllib.loads((OUT/label/'runtime.toml').read_text())
    assert runtime['exporter_sha256']==sha(PAYLOAD/'export_h3_diagnostics.jl')
archives=[]
for name,folders in [('h3-input-arrays.zip',['acer','acer-repeat']),('h3-reference-evidence.zip',['evidence'])]:
    members=[];path=PAYLOAD/name
    with zipfile.ZipFile(path,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
        for folder in folders:
            for p in sorted((OUT/folder).rglob('*')):
                if p.is_file():
                    relative=p.relative_to(OUT).as_posix();z.write(p,relative);members.append(record(p,relative))
    archives.append({'name':name,'bytes':path.stat().st_size,'sha256':sha(path),'members':members})
save('verification.json',{'status':'passed','primary_export_cases':20,'primary_export_arrays':140,
    'independent_process_repeat_cases':2,'independent_process_repeat_arrays':14,
    'all_repeat_arrays_exact':True,'all_stage_bytes_match_executed_receipt_hashes':True,
    'saved_initial_b0_C0_exactly_regenerated':True,'selected_saved_states_rehashed_and_deserialized':22,
    'population_receipt_marker_run_bindings_checked':9024,'production_receiver_reruns':0,
    'external_thinkpad_waveform_identity_verified':False,'cross_host_arrays_compared':0})
readme=(ROOT/'work/h3_diagnostics_README.md').read_text(encoding='utf-8')
(PAYLOAD/'README.md').write_text(readme,encoding='utf-8')
sidecars=[record(p,p.name) for p in sorted(PAYLOAD.iterdir()) if p.is_file() and p.suffix!='.zip' and p.name!='export-manifest.json']
save('export-manifest.json',{'schema_version':1,'source_main_commit':'dd71a8b177950b57f9d435515a5985f089423de1',
    'frozen_execution_commit':'4306aedf00411711f4ca651c4e34071bb1176308','archives':archives,'sidecar_files':sidecars})
print(json.dumps({'cases':len(cases),'arrays':140,'repeat_exact':True,'archives':[{k:v for k,v in a.items() if k!='members'} for a in archives]},indent=2))
