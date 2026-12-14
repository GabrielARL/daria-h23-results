"""Fixed offline IRIS-R12-H3-001 assignment and command configuration."""
from pathlib import Path
import os
import sys

ROOT = Path(__file__).resolve().parent.parent
QUEUE = ROOT / 'outputs/iris-r12-h3-queue-001'
REPO = Path('C:/Users/Admin/.codex/worktrees/iris-r12-h3-4605/daria-h23-results')
RUNNER = REPO / 'experiments/receiver-compatibility-n1024'
OLD_REPO = ROOT / 'work/daria-h23-results'
PREDECESSOR = ROOT / 'outputs/daria-s2log-h3-r05-canonical-20261212-002/execution-003'
PREDECESSOR_SHA = '633a368d20d1dca8db54e9f6e611f205949339b46f9fc3ae9f5001e486ba30db'
INPUTS = PREDECESSOR.parent / 'incoming/extracted/h3-r05-canonical-inputs-6000-20261213-001/inputs'
OUTPUT = ROOT / 'outputs/iris-r12-h3-execution-001'
RUNTIME = ROOT / 'outputs/daria-windows/runtime'
PYTHON = RUNTIME / 'python/python.exe'
JULIA = RUNTIME / 'julia-1.12.6/bin/julia.exe'
REFERENCE = QUEUE / 'references/h3.toml'
REFERENCE_SHA = '70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d'
SOURCE = '4605e5f283b317c1ab4cb9000f0466257a290995'
DISPATCH = 'fca39f1fd39e02d7d93fbf7be79674b9c5a0abdb'
JOB = 'IRIS-R12-H3-001'
MIN_FREE = 10 * 1024 ** 3
MEMORY_STOP_BYTES = int(3.5 * 1024 ** 3)

def environment():
    env = os.environ.copy()
    env.update({'DARIA_PACKAGE_ROOT': str(ROOT / 'outputs/daria-s2log-h3-scaffold-20261211-001/package'),
        'DARIA_REPO_ROOT': str(REPO), 'DARIA_JULIA_PROJECT': str(RUNNER), 'DARIA_PYTHON': str(PYTHON),
        'JULIA_BIN': str(JULIA), 'JULIA_DEPOT_PATH': str(RUNTIME / 'depot'), 'JULIA_LOAD_PATH': '@;@stdlib',
        'JULIA_PKG_OFFLINE': 'true', 'JULIA_PKG_PRECOMPILE_AUTO': '0', 'JULIA_NUM_THREADS': '1',
        'JULIA_NUM_GC_THREADS': '1', 'JULIA_HEAP_SIZE_HINT': '1000M',
        'OPENBLAS_NUM_THREADS': '1', 'OMP_NUM_THREADS': '1', 'MKL_NUM_THREADS': '1', 'FFTW_NUM_THREADS': '1',
        'IRIS_INPUT_BUNDLE_TEST_ROOT': str(INPUTS), 'TEMP': str(RUNTIME / 'tmp'), 'TMP': str(RUNTIME / 'tmp'),
        'DARIA_IRIS_NUMERICAL_LOCK': str(RUNTIME / 'tmp/jadejcade-r3-exclusive.lock'),
        'GIT_CONFIG_COUNT': '2', 'GIT_CONFIG_KEY_0': 'safe.directory', 'GIT_CONFIG_VALUE_0': REPO.as_posix(),
        'GIT_CONFIG_KEY_1': 'safe.directory', 'GIT_CONFIG_VALUE_1': OLD_REPO.as_posix()})
    return env

def python_script(name, *args):
    bootstrap = "import sys,runpy;sys.path.insert(0,sys.argv[1]);p=sys.argv[2];sys.argv=sys.argv[2:];runpy.run_path(p,run_name='__main__')"
    return [str(PYTHON), '-B', '-c', bootstrap, str(RUNNER), str(RUNNER / name), *map(str, args)]

def python_tests():
    bootstrap = "import sys,runpy;sys.path.insert(0,sys.argv[1]);sys.argv=['unittest','-v','test_iris_controller'];runpy.run_module('unittest',run_name='__main__')"
    return [str(PYTHON), '-B', '-c', bootstrap, str(RUNNER)]

def julia_command(script, *args):
    return [str(JULIA), '--startup-file=no', '--compiled-modules=no', '--threads=1', '--gcthreads=1',
        '--heap-size-hint=1000M', '--project=' + str(RUNNER), '--depwarn=error', str(RUNNER / script), *map(str, args)]

def controller_args(limit):
    return ['--hydrophone', '3', '--output', str(OUTPUT), '--source-commit', SOURCE,
        '--reference-index', str(REFERENCE), '--reference-sha256', REFERENCE_SHA, '--input-bundle', str(INPUTS),
        '--case-start', '1', '--case-end', '6000', '--max-new-cases', str(limit)]

def controller_command(limit):
    return [str(PYTHON), '-B', str(ROOT / 'work/iris_h3_windows_controller.py'), *controller_args(limit)]
