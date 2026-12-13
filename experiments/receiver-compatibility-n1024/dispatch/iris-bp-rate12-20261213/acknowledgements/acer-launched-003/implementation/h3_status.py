"""Read live status without retaining a Windows file handle while printing."""
from pathlib import Path
import json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_status_journal as J
import h3_half_resume002_audit as A
import iris_h3_queue_config as Q

active=Q.ROOT/'outputs/iris-active-assignment.json'
if active.exists():
    assignment=json.loads(active.read_text(encoding='utf-8'))
    Q.QUEUE=Path(assignment['queue'])
    Q.OUTPUT=Path(assignment['output'])

for name,path in [('S2',A.RUN/'status.json'),('IRIS_queue',Q.QUEUE/'status.json'),('IRIS',Q.OUTPUT/'status.json')]:
    status=J.latest(path)
    if not status:continue
    keys=('phase','state','updated_utc','completed_cases','cpu_active_workers_since_poll','logical_cpu_equivalents',
        'serial_smoke','parallel_validation','resume_id','predecessor_completed_cases','predecessor_phase','iris_launched')
    out={k:status[k] for k in keys if k in status}
    out['failure_record_present']=(path.parent/'failure.json').exists()
    if 'worker_status' in status:
        out['workers']=[{k:r.get(k) for k in ('lane','pid','state','kind','done','current_case')} for r in status['worker_status']]
    print(name,json.dumps(out,indent=2),flush=True)
