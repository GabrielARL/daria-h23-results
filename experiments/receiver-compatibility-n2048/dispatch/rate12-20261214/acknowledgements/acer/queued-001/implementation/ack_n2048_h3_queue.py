"""Publish Acer's queue-only N2048 acknowledgement; never start a receiver."""
from pathlib import Path
import datetime as dt,json,os,shutil,socket,subprocess,sys,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
import h3_windows_status_io as IO
from h3_half_resources import memory
from iris_h3_handoff_gate import lock_existing
import finalize_iris_publication003 as F
OUT=Q.ROOT/'outputs/n2048-r12-h3-queue-001'
P=F.W.P;P.OUT=OUT;P.STAGE=OUT/'publication'
P.PREFIX='experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/acer/queued-001'
DISPATCH='fd34cf2a44be2c9f0ad696ffc7201aefd28da754'

def prepare():
    queue=json.loads((OUT/'dispatch/queue.json').read_text())
    owner=socket.gethostname();assert owner=='DESKTOP-S3CP09N'
    jobs=[j for j in queue['jobs'] if j['owner']==owner]
    assert [j['job_id'] for j in jobs]==['DARIA-S2LOG-R12-N2048-H3-001','IRIS-BP-R12-N2048-H3-001']
    assert all(j['source_commit'] is None and not j['execution_confirmed'] for j in jobs)
    assert not queue['automatic_launch_authorized']
    for name in ('queue-validation','queue-tests'):
        assert json.loads((OUT/'validation'/(name+'.result.json')).read_text())['exit_code']==0
    configproof=json.loads((OUT/'configuration-verification.json').read_text());assert configproof['status']=='passed'
    for r in configproof['files']:assert Q.sha(r['local_path'])==r['sha256']
    for item in queue['configs']:
        c=tomllib.loads((OUT/'runtime_configs'/('n2048-r05-'+item['pilot']+'.toml')).read_text())
        assert c['receiver_schema_version']==2
        for k in ('nc','ldpc_k','ldpc_n','frame_ofdm_symbols'):assert c['modem'][k]==item['geometry'][k]
        assert c['campaign']['payload_bits']==item['geometry']['payload_bits']
    completion=Q.ROOT/'outputs/iris-r12-h3-tail-completion-001'
    proof=json.loads((completion/'completion-verification.json').read_text())
    assert proof['status']=='passed' and proof['combined_completed_cases']==8272
    tail=J.latest(Q.OUTPUT/'status.json');prefix=J.latest(Q.PREDECESSOR/'status.json')
    assert tail['state']==prefix['state']=='complete' and tail['worker_exit_code']==prefix['worker_exit_code']==0
    s2=json.loads((Q.BASE.PREDECESSOR/'completion.json').read_text())
    assert s2['status']=='target_reached' and s2['completed_cases']==6000 and s2['state_readback_audits']==6000
    lanes=[IO.read_status(p) for p in sorted((Q.BASE.PREDECESSOR/'workers').glob('lane-*/status.toml'))]
    assert len(lanes)==8 and all(w['state']=='stopped' for w in lanes)
    locks=[Q.QUEUE/'watcher.lock',Q.OUTPUT/'controller.lock',Q.PREDECESSOR_QUEUE/'watcher.lock',
        Q.PREDECESSOR/'controller.lock',Q.BASE.PREDECESSOR/'controller.lock',
        Q.BASE.PREDECESSOR/'resume-controller.lock',Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock']
    with lock_existing(locks):
        resources={'logical_cpus':os.cpu_count(),'disk_free_bytes':shutil.disk_usage(Q.ROOT).free,**memory()}
        assert resources['disk_free_bytes']>queue['min_free_disk_bytes']
        version=subprocess.check_output([str(Q.JULIA),'--startup-file=no','--version'],text=True).strip()
        assert version=='julia version 1.12.6'
        outputs={j['job_id']:str(Q.ROOT/'outputs'/('n2048-r12-h3-daria-s2log-001' if j['receiver']=='DARIA s2-log' else 'n2048-r12-h3-iris-bp-001')) for j in jobs}
        assert all(not Path(p).exists() for p in outputs.values())
        ack={'schema_version':1,'campaign_id':queue['campaign_id'],'dispatch_commit':DISPATCH,
            'queue_sha256':Q.sha(OUT/'dispatch/queue.json'),'hostname':owner,'host_alias':'Acer',
            'acknowledged_utc':dt.datetime.now(dt.timezone.utc).isoformat(),'assigned_job_ids':[j['job_id'] for j in jobs],
            'state':'queued_pending_n2048_implementation_inputs_preflight','N':2048,'rate':'1/2','hydrophone':3,
            'planned_cases_per_job':9024,'planned_cases_this_host':18048,'receiver_order':['DARIA s2-log','IRIS-BP'],
            'execution_confirmed':False,'automatic_launch_authorized':False,'automatic_consumer_installed':False,
            'implementation_source_commit':None,'implementation_ready':False,'canonical_input_manifest_sha256':None,
            'canonical_input_bundle_sha256':None,'canonical_inputs_ready':False,'preflight_passed':False,
            'peak_rss_measured':False,'state_storage_measured':False,'proposed_unique_output_paths':outputs,
            'workers':1,'numerical_threads':1,'minimum_free_disk_bytes':queue['min_free_disk_bytes'],
            'resources_at_ack':resources,'julia_version':version,'julia_executable':str(Q.JULIA),
            'offline_runtime_available':True,'offline_campaign_ready':False,'queue_validation_tests_passed':21,
            'configuration_sha256_verified':{r['group']+'/'+r['pilot']:r['sha256'] for r in configproof['files']},
            'prior_registered_daria_cases_complete':6000,'prior_iris_cases_complete':8272,
            'prior_iris_final_752_status':'pending_independent_references','n1024_outputs_modified':False,
            'prior_daria_workers_stopped':8,'prior_controller_and_numerical_locks_released':True,
            'locks_checked':[str(p) for p in locks],
            'prior_iris_completion_proof_sha256':Q.sha(completion/'completion-verification.json'),
            'prior_iris_publication_commit':'e896e40ca9873e5b5ec217c9c50bc8e785a14c6f',
            'launch_hold_reasons':['Test and register a new N2048-aware fixture/controller/worker implementation',
                'Deliver a separately pinned receiver-independent H3 N2048 canonical manifest and arrays for all 9024 cases',
                'Pass all pilot mappings, N1024 rejection and complete native/optimized IRIS equivalence',
                'Authenticate two preflight cases and measure peak RSS and retained-state storage',
                'Record launch authorization separately; the current dispatch authorizes queue preparation only']}
        assert not (OUT/'host-ack.json').exists()
        (OUT/'host-ack.json').write_text(json.dumps(ack,indent=2)+'\n')
    readme=('# Acer acknowledged N2048 H3 queue\n\n'
        'DARIA s2-log followed by IRIS-BP; N=2048, rate 1/2, H3, 9024 cases each. '
        'This ACK records queued work only. No receiver or preflight was launched.\n\n'
        'The 21 dispatch tests and queue validator passed. All three historical geometry files '
        'and all three schema-2 runtime configurations were fetched at their pinned revisions '
        'and verified byte-for-byte. Runtime geometry is n=12240, k=6120, three OFDM symbols; '
        'payloads are 5804/5492/4268 bits. Old working-copy configuration bytes were not used '
        'as substitutes for the pinned Git blobs.\n\n'
        'Registered prior DARIA work reached 6000 cases, with all eight lane workers stopped. '
        'IRIS reached 8272 verified and published cases. Prior locks are released. '
        'The unavailable N1024 final 752 stay pending and do not block preparation of this '
        'separate experiment. Completed sources, inputs and results remain unchanged.\n\n'
        'Needed next: a tested N2048 campaign implementation and a shared receiver-independent '
        'canonical H3 input bundle covering all 9024 cases. Deliver exact configuration, '
        'capture, graph, payload/transmitted/replayed/noise/received hashes, actual dimensions, '
        'source/runtime provenance and archive checksums. These are new experiment inputs, '
        'not archived N2048 equivalence. Transfer the arrays to Acer; do not certify a Windows '
        'reconstruction from its own hashes. Both receivers must consume the same pinned arrays.\n\n'
        'Before any launch, test every pilot mapping, reject N1024 artifacts, pass complete '
        'native/optimized IRIS equivalence, authenticate two cases, and measure N2048 peak RSS '
        'and retained-state storage. Use one worker/thread and an explicit budget leaving '
        '10 GiB free. Implementation/input hashes stay null until independently registered. '
        'The dispatch is queue-only and has no automatic launch authorization.\n')
    (OUT/'README.md').write_text(readme,encoding='utf-8')
    files={n:(OUT/n).read_bytes() for n in ('README.md','host-ack.json','configuration-verification.json')}
    for folder in ('configs','runtime_configs','validation'):
        for p in (OUT/folder).iterdir():
            if p.is_file():files[folder+'/'+p.name]=p.read_bytes()
    files['implementation/ack_n2048_h3_queue.py']=Path(__file__).read_bytes()
    files['manifest.json']=json.dumps({'files':{n:{'bytes':len(b),'sha256':P.sha(b)} for n,b in files.items()}},indent=2).encode()
    P.STAGE.mkdir()
    for n,b in files.items():
        p=P.STAGE/n;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b)
    message=('Acknowledge Acer H3 N2048 rate-1/2 DARIA then IRIS queue\n\n'
        'DESKTOP-S3CP09N accepts DARIA-S2LOG-R12-N2048-H3-001 followed by '
        'IRIS-BP-R12-N2048-H3-001, 9024 cases each. Queue-only ACK; no preflight or '
        'numerical worker launched and no automatic launch authorized. Dispatch fd34cf2a44be2c9f0ad696ffc7201aefd28da754.\n\n'
        'All 21 queue tests pass. Exact historical and schema-2 runtime Git-blob configuration '
        'pins verify for p025/p05/p15, with n12240/k6120 and three symbols. Julia 1.12.6 is '
        'available locally. Prior registered DARIA 6000-case work and IRIS 8272-case interval '
        'are complete; eight DARIA lanes are stopped and previous controller/numerical locks '
        'are free. Keep the unavailable N1024 752 pending and all prior artifacts unchanged.\n\n'
        'NEEDED: tested N2048 fixture/controller/worker source registration; receiver-independent '
        'H3 canonical manifest and physical arrays for all 9024 cases, transferred to Acer '
        'with exact source/runtime/config/capture/graph and five-field hashes and archive '
        'checksums. Both receivers must use that same bundle. These are newly registered '
        'experiment inputs, not absent archived equivalence. Then pass every pilot mapping, '
        'N1024-artifact rejection, full native/optimized IRIS equivalence, and two-case '
        'lossless-state preflight with measured RSS/storage leaving 10 GiB. Implementation '
        'and input pins remain null until readiness is verified; do not launch N1024 scripts '
        'with changed labels or self-certify Windows-generated canonical inputs.\n')
    (OUT/'commit-message.txt').write_text(message,encoding='utf-8')
    print(json.dumps({'status':'queue_ack_prepared','jobs':ack['assigned_job_ids'],'workers_launched':0,'files':len(files)}),flush=True)

if __name__=='__main__':
    if not P.STAGE.exists():prepare()
    F.main()
