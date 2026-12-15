#!/usr/bin/env python3.11
"""Record live service and inherited lock-descriptor evidence without mutation."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from datetime import datetime, timezone

HERE = Path(__file__).resolve().parent
UNIT = 'iris-bp-r12-h3-final752-20261215-002.service'
ROUTE = Path('/tmp/jadejcade-r3-exclusive.lock')
CONFIG = '34f0532e450efce10b57364f2de89613bc015ca86f19f0da838da8f3897a5519'


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    destination = Path(sys.argv[1])
    assert not destination.exists(), 'Preserve earlier launch snapshots'
    assert digest(HERE / 'config.json') == CONFIG
    properties = ['ActiveState', 'SubState', 'MainPID', 'MemoryHigh', 'MemoryMax',
                  'MemorySwapMax', 'Restart', 'CPUQuotaPerSecUSec']
    args = ['systemctl', '--user', 'show', UNIT]
    for name in properties:
        args += ['-p', name]
    service = dict(line.split('=', 1) for line in subprocess.check_output(args, text=True).splitlines())
    assert service['ActiveState'] == 'active' and service['SubState'] == 'running'
    controller = int(service['MainPID'])
    parents = {}
    for proc in Path('/proc').iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            status = (proc / 'status').read_text()
            parents[int(proc.name)] = int(next(line for line in status.splitlines()
                                             if line.startswith('PPid:')).split()[1])
        except (OSError, StopIteration, ValueError):
            pass
    selected = {controller}
    for _ in range(8):
        selected |= {pid for pid, parent in parents.items() if parent in selected}
    target = ROUTE.stat()
    records = []
    for pid in sorted(selected):
        proc = Path('/proc') / str(pid)
        try:
            command = (proc / 'cmdline').read_bytes().replace(b'\0', b' ').decode()
            if not any(name in command for name in ('controller_final752.py', 'run_final752.jl')):
                continue
            descriptors = []
            for fd in (proc / 'fd').iterdir():
                try:
                    actual = fd.stat()
                    if (actual.st_dev, actual.st_ino) == (target.st_dev, target.st_ino):
                        descriptors.append(int(fd.name))
                except OSError:
                    pass
            records.append(dict(pid=pid, executable=command.split()[0],
                                global_lock_descriptors=descriptors))
        except OSError:
            pass
    assert len(records) >= 3 and all(record['global_lock_descriptors'] for record in records)
    locked = subprocess.run(['flock', '--nonblock', str(ROUTE), 'true'], check=False).returncode
    assert locked == 1, 'Global numerical lock must be held by the running route'
    phase = 'production' if (HERE / 'control/production-launch.json').exists() else 'preflight'
    document = dict(schema_version=1, observed_utc=datetime.now(timezone.utc).isoformat(),
                    phase=phase, service=service, config_sha256=CONFIG,
                    lock_path=str(ROUTE), lock_device=target.st_dev, lock_inode=target.st_ino,
                    controller_time_and_julia_inherited_same_lock=True, lock_contention_probe_blocked=True,
                    processes=records, prior_iris_cases_preserved=8272, target_new_cases=752,
                    prospective_new_inputs=True, historical_reference_equivalence_claimed=False)
    for name in ('launch.json', 'preflight-passed.json', 'production-launch.json'):
        path = HERE / 'control' / name
        if path.exists():
            document[name] = {'sha256': digest(path), 'record': json.loads(path.read_text())}
    with destination.open('x') as stream:
        json.dump(document, stream, indent=2, sort_keys=True)
        stream.write('\n')
        stream.flush()
        os.fsync(stream.fileno())
    print(json.dumps({'phase': phase, 'global_lock_verified': True, 'processes': len(records),
                      'record_sha256': digest(destination)}))


if __name__ == '__main__':
    main()
