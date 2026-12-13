"""Windows-only supervision adapter; the pinned IRIS receiver stays unchanged."""
from pathlib import Path
import argparse,json,subprocess,sys,time,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_queue_config as Q
import h3_windows_status_io as IO
from h3_half_resources import sample,memory
sys.path.insert(0,str(Q.RUNNER))
import iris_controller as C

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--hydrophone',type=int,required=True)
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--source-commit',required=True)
    parser.add_argument('--reference-index',type=Path,required=True)
    parser.add_argument('--reference-sha256',required=True)
    parser.add_argument('--input-bundle',type=Path,required=True)
    parser.add_argument('--case-start',type=int,required=True)
    parser.add_argument('--case-end',type=int,required=True)
    parser.add_argument('--max-new-cases',type=int,choices=(0,2),required=True)
    args=parser.parse_args()
    assert args.hydrophone==3 and args.source_commit==Q.SOURCE and args.case_start==1 and args.case_end==6000
    assert args.output==Q.OUTPUT and args.reference_index==Q.REFERENCE and args.reference_sha256==Q.REFERENCE_SHA
    assert args.input_bundle==Q.INPUTS
    real_popen=C.subprocess.Popen
    real_command=C.worker_command
    worker=None
    def event(record):
        record['utc']=C.utc()
        with (Q.QUEUE/'iris-io-events.jsonl').open('a',encoding='utf-8') as stream:stream.write(json.dumps(record)+'\n')
    def popen(*a,**kw):
        nonlocal worker
        kw['creationflags']=kw.get('creationflags',0)|subprocess.CREATE_NO_WINDOW
        worker=real_popen(*a,**kw)
        return worker
    def command(options):
        result=real_command(options)
        return [result[0],'--compiled-modules=no','--gcthreads=1','--heap-size-hint=1000M',*result[1:]]
    def read_progress(path):
        if worker is not None and worker.poll() is None:
            try:resources=sample(worker)
            except OSError:
                if worker.poll() is None:raise
                resources=None
            if resources is not None:
                available=memory()['available_physical_bytes']
                if resources['working_set_bytes']>Q.MEMORY_STOP_BYTES or available<1024**3:
                    stop=Q.OUTPUT/'STOP'
                    if not stop.exists():
                        IO.atomic_write(stop,'Memory threshold reached; finish the current case and preserve results.\n')
                        IO.atomic_write(Q.QUEUE/'memory-stop.json',json.dumps({'utc':C.utc(),**resources,
                            'available_physical_bytes':available,'threshold_bytes':Q.MEMORY_STOP_BYTES},indent=2)+'\n')
        for attempt in range(8):
            try:return IO.read_status(path,event=event) or None
            except tomllib.TOMLDecodeError:
                if attempt==7:raise
                time.sleep(.01)
    C.subprocess.Popen=popen
    C.worker_command=command
    C.read_progress=read_progress
    C.atomic_json=lambda path,document: IO.atomic_write(path,json.dumps(document,indent=2,sort_keys=True,allow_nan=False)+'\n',event=event)
    C.run(args)
if __name__=='__main__':main()
