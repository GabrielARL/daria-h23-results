"""Launch the validated v6 offline campaign detached from the chat session."""
from pathlib import Path
import os,subprocess,sys,time
sys.path.insert(0,str(Path(__file__).resolve().parent))
import runner_fast_frontend as runner

def main():
    cfg=runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=None))
    with runner.exclusive_lock(cfg['results']):
        if (cfg['results']/'STOP').exists():
            raise RuntimeError('Campaign STOP marker exists')
        runner.check(cfg,load_packages=False)
        logs=runner.ROOT/'logs'
        logs.mkdir(exist_ok=True)
        label=f'launcher-fast-frontend-{time.strftime("%Y%m%d-%H%M%S")}-{os.getpid()}'
        stdout=logs/(label+'.stdout.log');stderr=logs/(label+'.stderr.log')
    with stdout.open('wb') as out,stderr.open('wb') as err:
        process=subprocess.Popen([sys.executable,'-X','utf8','-B',str(runner.ROOT/'runner_fast_frontend.py'),'run'],
            cwd=runner.ROOT,stdin=subprocess.DEVNULL,stdout=out,stderr=err,
            creationflags=subprocess.DETACHED_PROCESS|subprocess.CREATE_NEW_PROCESS_GROUP)
    record={'pid':process.pid,'profile':runner.NATIVE_PROFILE,'results':str(cfg['results']),
            'stdout':str(stdout),'stderr':str(stderr),'launched_utc':runner.core.utc_now()}
    runner.atomic_json(runner.ROOT/'launcher-fast-frontend.json',record)
    runner.atomic_json(runner.ROOT/'launcher.json',record)
    print(f'DARIA v6 background launcher PID: {process.pid}\nProgress: {stdout}\nErrors: {stderr}',flush=True)

if __name__=='__main__':main()
