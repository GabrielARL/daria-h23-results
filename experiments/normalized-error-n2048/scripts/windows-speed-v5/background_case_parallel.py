"""Start the validated offline case-parallel campaign without a console window."""
from pathlib import Path
import os
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import runner_case_parallel as runner


def main():
    cfg = runner.settings(runner.argparse.Namespace(data=None, workers=None, hydrophones=None))
    with runner.exclusive_lock(cfg['results']):
        logs = runner.ROOT / 'logs'
        logs.mkdir(exist_ok=True)
        label = f'launcher-case-parallel-{time.strftime("%Y%m%d-%H%M%S")}-{os.getpid()}'
        stdout, stderr = logs / f'{label}.stdout.log', logs / f'{label}.stderr.log'
    with stdout.open('wb') as out, stderr.open('wb') as err:
        process = subprocess.Popen(
            [sys.executable, '-B', str(runner.ROOT / 'runner_case_parallel.py'), 'run'],
            cwd=runner.ROOT, stdin=subprocess.DEVNULL, stdout=out, stderr=err,
            creationflags=subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP)
    runner.atomic_json(runner.ROOT / 'launcher.json',
                       {'pid': process.pid, 'stdout': str(stdout), 'stderr': str(stderr)})
    print(f'DARIA launcher PID: {process.pid}\nProgress log: {stdout}\nErrors: {stderr}')


if __name__ == '__main__':
    main()
