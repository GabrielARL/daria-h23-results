"""Run N2048 source preparation and synthetic native equivalence offline."""
from pathlib import Path
import json,os,subprocess,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
REPO=Path('C:/Users/Admin/.codex/worktrees/n2048-h3-20261214/daria-h23-results')
BASE=REPO/'experiments/receiver-compatibility-n1024'
RUNNER=REPO/'experiments/receiver-compatibility-n2048'
OUT=Q.ROOT/'outputs/n2048-h3-geometry-tests-001'

def main():
    assert not OUT.exists();OUT.mkdir()
    env=Q.BASE.environment();env.update(DARIA_REPO_ROOT=str(REPO),DARIA_JULIA_PROJECT=str(BASE),
        GIT_CONFIG_COUNT='3',GIT_CONFIG_KEY_2='safe.directory',GIT_CONFIG_VALUE_2=REPO.as_posix(),
        N2048_GEOMETRY_TEST_RECEIPT=str(OUT/'geometry-and-iris.toml'),PYTHONDONTWRITEBYTECODE='1')
    commands=[('offline-sources',[str(Q.PYTHON),'-B',str(BASE/'prepare_sources.py'),'--repo',str(REPO)]),
        ('geometry-iris',[str(Q.JULIA),'--startup-file=no','--compiled-modules=no','--threads=1','--gcthreads=1',
            '--heap-size-hint=1000M','--project='+str(BASE),'--depwarn=error',str(RUNNER/'test_geometry_and_iris.jl')])]
    for name,command in commands:
        folder=OUT/name;folder.mkdir()
        (folder/'command.json').write_text(json.dumps({'command':command,'cwd':str(RUNNER),'offline':True},indent=2)+'\n')
        with (folder/'stdout.log').open('xb') as out,(folder/'stderr.log').open('xb') as err:
            r=subprocess.run(command,cwd=RUNNER,env=env,stdout=out,stderr=err,creationflags=subprocess.CREATE_NO_WINDOW)
        (folder/'result.json').write_text(json.dumps({'exit_code':r.returncode})+'\n')
        print(name,r.returncode,flush=True);assert r.returncode==0,name
    (OUT/'result.json').write_text(json.dumps({'status':'passed','production_cases':0,'canonical_input_preflight':False})+'\n')

if __name__=='__main__':main()
