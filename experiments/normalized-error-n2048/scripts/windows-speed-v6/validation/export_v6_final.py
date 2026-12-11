"""Reverify every completed v6 case and stage immutable final result exports."""
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime,timezone
from pathlib import Path
import csv,gzip,hashlib,json,shutil,sys,tomllib
ROOT=Path(__file__).resolve().parents[1]
BUNDLE=ROOT/'outputs/daria-windows'
RUN=BUNDLE/'campaign-results-windows-010'
STAGE=ROOT/'work/v6-final-publication'
sys.path.insert(0,str(BUNDLE))
import runner_fast_frontend as runner

def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def read_json(path):return json.loads(path.read_text(encoding='utf-8'))
def save(path,value):path.write_text(json.dumps(value,indent=2,sort_keys=True)+'\n',encoding='utf-8')

assert read_json(RUN/'job-status.json')['status']=='complete'
configuration=read_json(RUN/'configuration.json')
assert configuration['profile']=='windows-speed-v6'
for name,expected in configuration['sources'].items():assert sha(BUNDLE/name)==expected,name
STAGE.mkdir(exist_ok=True)

def export(h):
    campaign=RUN/f'h{h}/campaign'
    aggregate=Path(read_json(campaign/'latest-complete.json')['path'])
    assert aggregate.resolve().is_relative_to(campaign.resolve())
    completion=read_json(aggregate/'completion.json');summary=read_json(aggregate/'summary.json')
    attempt=f'DARIA-N2048-H{h}-WINDOWS-SPEED-010'
    assert completion['status']=='complete_integrity_passed' and completion['attempt_id']==attempt
    assert summary['atomic_cases']==summary['scored_payloads']==summary['expected_cases']==9024
    assert summary['missing_cases']==summary['invalid_cases']==summary['ineligible_cases']==0
    assert summary['candidate_sha256']==runner.FAST_SHA256
    assert summary['campaign_manifest_sha256']==sha(campaign/'campaign.toml')
    for name,expected in completion['artifact_sha256'].items():assert sha(aggregate/name)==expected,name
    assert all(not values for key,values in read_json(aggregate/'diagnostics.json').items() if key!='schema_version')
    manifest=tomllib.loads((campaign/'campaign.toml').read_text(encoding='utf-8'))
    assert manifest['fast_frontend_sources']=={name:sha(BUNDLE/name) for name in runner.FAST_SOURCE_FILES}
    for name,expected in manifest['fast_frontend_sources'].items():
        assert sha(campaign/'source-snapshot/fast_frontend'/name)==expected
    assert all(runner.core.chunk_done(campaign,index,attempt) for index in range(48))
    rows=list(csv.DictReader((aggregate/'frames.csv').open(encoding='utf-8',newline='')))
    assert len(rows)==9024 and len({r['case_id'] for r in rows})==9024
    indexed={r['case_id']:r for r in rows}
    destination=STAGE/f'h{h}/final'
    destination.mkdir(parents=True,exist_ok=True)
    progress=0
    def verify(spec):
        case=campaign/spec.relative_directory
        before=(case/'completion.toml').read_bytes()
        result=runner.aggregate.verify_case(campaign,spec,attempt)
        assert result['ber_eligible'] is True
        row=indexed[spec.case_id]
        assert int(row['ordinal'])==spec.ordinal and int(row['hydrophone'])==h
        assert int(row['bit_errors'])==result['payload_errors'] and int(row['decoded_bits'])==result['decoded_bits']
        assert row['ber_eligible']=='true' and row['status']==result['status']
        assert row['strict_packet_success']==str(result.get('strict_packet_success') is True).lower()
        assert float(row['solver_seconds'])==float(result['solver_seconds'])
        assert int(row['allocated_bytes'])==result['allocated_bytes']
        assert row['payload_ber']==f"{result['payload_errors']/result['decoded_bits']:.17g}"
        texts={name:(case/name).read_bytes().decode('utf-8') for name in ('input.toml','result.toml','completion.toml')}
        inputs=tomllib.loads(texts['input.toml'])
        assert inputs['candidate_source_sha256']==runner.FAST_SHA256
        assert (case/'completion.toml').read_bytes()==before
        entry={'case_id':spec.case_id,'hydrophone':h,'relative_directory':spec.relative_directory.as_posix(),
               'original_artifacts_verified':True,'records':texts}
        return entry,hashlib.sha256(before).hexdigest()
    digest=hashlib.sha256()
    with (destination/'case-records.jsonl.gz').open('wb') as raw:
        with gzip.GzipFile(filename='',fileobj=raw,mode='wb',compresslevel=6,mtime=0) as compressed:
            with ThreadPoolExecutor(max_workers=4) as pool:
                for entry,receipt_sha in pool.map(verify,runner.aggregate.expected_specs(h)):
                    digest.update(entry['case_id'].encode()+b'\0'+receipt_sha.encode()+b'\n')
                    compressed.write((json.dumps(entry,separators=(',',':'))+'\n').encode())
                    progress+=1
                    if progress%2000==0:print(f'H{h}: {progress}/9024 cases reverified',flush=True)
    assert digest.hexdigest()==summary['case_completion_digest_sha256']
    total_errors=sum(int(r['bit_errors']) for r in rows);total_bits=sum(int(r['decoded_bits']) for r in rows)
    assert total_errors==summary['candidate_total_errors'] and total_bits==summary['decoded_bits']
    assert sum(r['strict_packet_success']=='true' for r in rows)==summary['candidate_strict_successes']
    assert total_errors/total_bits==summary['payload_ber']
    for filename,expected_count in (('cells.csv',192),('ber_vs_snr.csv',48)):
        cells=list(csv.DictReader((aggregate/filename).open(encoding='utf-8',newline='')))
        assert len(cells)==expected_count
        for cell in cells:
            selected=[r for r in rows if r['configuration']==cell['configuration'] and r['snr_db']==cell['snr_db'] and ('capture' not in cell or r['capture']==cell['capture'])]
            assert len(selected)==int(cell['eligible_frames'])==int(cell['expected_frames'])
            errors=sum(int(r['bit_errors']) for r in selected);bits=sum(int(r['decoded_bits']) for r in selected)
            assert errors==int(cell['bit_errors']) and bits==int(cell['decoded_bits'])
            assert cell['payload_ber']==f'{errors/bits:.17g}'
    for name in ('ber_vs_snr.csv','cells.csv','completion.json','diagnostics.json','frames.csv','summary.json'):
        shutil.copyfile(aggregate/name,destination/name)
    shutil.copyfile(campaign/'campaign.toml',destination/'campaign.toml')
    for case_root in campaign.glob('cases/*/*/*/*/*'):
        assert (case_root/'completion.toml').is_file(),f'Incomplete case directory: {case_root}'
    verified=datetime.now(timezone.utc).isoformat()
    save(destination/'publication.json',{
        'schema_version':1,'attempt_id':attempt,'hydrophone':h,'candidate_sha256':runner.FAST_SHA256,
        'aggregate_completion_sha256':sha(destination/'completion.json'),
        'case_records_sha256':sha(destination/'case-records.jsonl.gz'),
        'candidate_total_errors':total_errors,'verified_cases':9024,'all_original_artifact_hashes_reverified':True,
        'source_binary_artifacts_included':False,'original_case_text_receipts_included':True,
        'case_completion_digest_sha256':digest.hexdigest(),'verified_utc':verified,
        'ofdm_nc':2048,'ldpc_rate':'1/4','scope':'Complete standalone normalized-error N=2048 Windows v6 campaign; not updated paper-DARIA S2.'})
    (destination/'SHA256SUMS.txt').write_text(''.join(f'{sha(p)}  {p.name}\n' for p in sorted(destination.iterdir()) if p.is_file() and p.name!='SHA256SUMS.txt'),encoding='utf-8')
    print(f'H{h}: FINAL VERIFIED, {total_errors}/{total_bits} bit errors; BER={total_errors/total_bits:.9f}',flush=True)
    return {'hydrophone':h,'cases':9024,'bit_errors':total_errors,'payload_bits':total_bits,'payload_ber':total_errors/total_bits,
            'finished_utc':completion['finished_utc'],'verified_utc':verified,'aggregate_completion_sha256':sha(destination/'completion.json')}

reports=[export(h) for h in (1,2,3)]
save(STAGE/'verified.json',{'status':'passed','total_cases':sum(r['cases'] for r in reports),'hydrophones':reports,
    'profile':'windows-speed-v6','campaign_status':read_json(RUN/'job-status.json'),
    'source_configuration_sha256':sha(RUN/'configuration.json')})
print('ALL_27072_CASES_REVERIFIED',flush=True)
