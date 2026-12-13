"""Durable progress snapshots; a Windows reader cannot abort numerical work.

Only status.json is telemetry. All checkpoints, commands, failures and receipts
retain the original strict atomic-write semantics.
"""
from pathlib import Path
import hashlib,json,os,time,uuid
import h3_windows_status_io as IO

STRICT_WRITE=IO.atomic_write

def folder(path):
    return Path(path).with_name(Path(path).name+'.journal')

def encoded(value):
    return json.dumps(value,sort_keys=True,allow_nan=False,separators=(',',':')).encode()

def latest(path):
    entries=sorted(folder(path).glob('*.json'))
    if entries:
        record=json.loads(IO.retry(lambda:IO.read_shared_bytes(entries[-1])))
        assert record['schema']==1 and record['target']==str(Path(path).resolve())
        assert hashlib.sha256(encoded(record['document'])).hexdigest()==record['sha256']
        return record['document']
    try:return json.loads(IO.retry(lambda:IO.read_shared_bytes(path)))
    except FileNotFoundError:return {}

def write_status(path,data,*,event=None,timeout=.2):
    path=Path(path).resolve()
    assert path.name=='status.json','Journal is restricted to progress telemetry'
    document=json.loads(data)
    journal=folder(path);journal.mkdir(parents=True,exist_ok=True)
    previous=sorted(journal.glob('*.json'))
    stamp=max(time.time_ns(),int(previous[-1].name.split('-')[0])+1 if previous else 0)
    record={'schema':1,'target':str(path),'document':document,'sha256':hashlib.sha256(encoded(document)).hexdigest()}
    snapshot=journal/(str(stamp).zfill(20)+'-'+uuid.uuid4().hex+'.json')
    STRICT_WRITE(snapshot,json.dumps(record,allow_nan=False)+'\n',event=event)
    # The immutable, fsynced snapshot is authoritative before mirroring the
    # conventional filename. A reader may deny replacement indefinitely.
    temp=path.with_name(path.name+'.mirror-'+uuid.uuid4().hex)
    with temp.open('x',encoding='utf-8',newline='') as stream:
        stream.write(data);stream.flush();os.fsync(stream.fileno())
    try:
        IO.retry(lambda:os.replace(temp,path),timeout=timeout,event=event,label='status mirror '+str(path))
    except OSError as error:
        if not (isinstance(error,PermissionError) or getattr(error,'winerror',None) in (5,32,33)):
            raise
        if event:event({'operation':'status_mirror_deferred','snapshot':str(snapshot),'error':str(error),'durable':True})
        return False
    finally:
        if temp.exists():temp.unlink()
    return True

def routed_write(path,data,**kwargs):
    if Path(path).name=='status.json':
        return write_status(path,data,event=kwargs.get('event'))
    return STRICT_WRITE(path,data,**kwargs)
