#!/usr/bin/env python3.11
"""Save read-only live service, resource-cap and inherited-flock evidence."""
import argparse
import datetime
import json
import os
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('unit')
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    properties = ['MainPID', 'ActiveState', 'SubState', 'Result', 'MemoryHigh',
                  'MemoryMax', 'MemorySwapMax', 'CPUQuotaPerSecUSec', 'Nice']
    command = ['systemctl', '--user', 'show', args.unit]
    for key in properties:
        command += ['-p', key]
    service = dict(line.split('=', 1) for line in subprocess.check_output(command, text=True).splitlines())
    assert service['ActiveState'] == 'active' and service['SubState'] == 'running', service
    assert service['MemorySwapMax'] == '0' and int(service['MemoryMax']) <= 3500 * 1024**2
    assert service['CPUQuotaPerSecUSec'] == '1s' and service['Nice'] == '10'
    owner = int(service['MainPID'])
    route = Path('/tmp/jadejcade-r3-exclusive.lock')
    lock = route.stat()
    assert any(len(x) >= 6 and x[1] == 'FLOCK' and x[3] == 'WRITE' and x[4] == str(owner)
               and x[5].split(':')[-1] == str(lock.st_ino)
               for x in (line.split() for line in Path('/proc/locks').read_text().splitlines()))
    pending = [owner]
    processes = []
    while pending:
        pid = pending.pop()
        proc = Path(f'/proc/{pid}')
        pending.extend(int(p) for p in (proc / f'task/{pid}/children').read_text().split())
        args_raw = (proc / 'cmdline').read_bytes().split(b'\0')
        command_line = [x.decode() for x in args_raw if x]
        env = dict(x.split(b'=', 1) for x in (proc / 'environ').read_bytes().split(b'\0') if b'=' in x)
        descriptors = []
        for fd in (proc / 'fd').iterdir():
            try:
                st = fd.stat()
            except FileNotFoundError:
                continue
            if (st.st_dev, st.st_ino) == (lock.st_dev, lock.st_ino):
                descriptors.append(int(fd.name))
        assert descriptors, (pid, command_line, 'Global numerical lock descriptor missing')
        if pid != owner:
            assert env.get(b'DARIA_IRIS_NUMERICAL_LOCK') == str(route).encode()
        if Path(command_line[0]).name == 'julia':
            for key in (b'JULIA_NUM_THREADS', b'OPENBLAS_NUM_THREADS', b'OMP_NUM_THREADS', b'FFTW_NUM_THREADS', b'MKL_NUM_THREADS'):
                assert env[key] == b'1'
        processes.append(dict(pid=pid, command=command_line, numerical_lock_descriptors=descriptors))
    assert any(Path(p['command'][0]).name == 'julia' for p in processes), 'Julia worker not yet started'
    result = dict(status='passed', verified_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  service=service, numerical_lock=str(route), numerical_lock_device=lock.st_dev,
                  numerical_lock_inode=lock.st_ino, processes=processes)
    with args.output.open('x') as stream:
        json.dump(result, stream, indent=2, sort_keys=True)
        stream.write('\n')
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
