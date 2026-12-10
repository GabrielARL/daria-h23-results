from pathlib import Path
import subprocess
import sys

bundle=Path(__file__).resolve().parents[1]/'outputs/daria-windows'
sys.path.insert(0,str(bundle))
import runner_optimized as runner
cfg=runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=None))
env=runner.environment(cfg)
env.update(JULIA_NUM_THREADS='8',JULIA_HEAP_SIZE_HINT='6000M',DARIA_KERNEL_THREADS='1')
project=bundle/'campaign-results-windows-008/scaffolds/h1/frozen/environment'
command=[str(cfg['julia']),'--startup-file=no','--history-file=no',
         '--compiled-modules=existing','--threads=8,0','--gcthreads=1,0',
         '--heap-size-hint=6000M',f'--project={project}',str(Path(__file__).with_name('bench_case_parallel.jl'))]
with Path(__file__).with_name('case-parallel-benchmark.log').open('w',encoding='utf-8') as log:
    raise SystemExit(subprocess.call(command,env=env,cwd=bundle,stdout=log,stderr=subprocess.STDOUT))
