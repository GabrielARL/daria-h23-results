"""Run the N2048 DARIA adapter tests offline in an isolated attempt root."""
from pathlib import Path
import json,os,subprocess,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import test_n2048_geometry as G

def main():
    out=G.Q.ROOT/'outputs/n2048-h3-daria-tests-002'
    assert not out.exists();out.mkdir()
    env=G.Q.BASE.environment();env.update(DARIA_REPO_ROOT=str(G.REPO),DARIA_JULIA_PROJECT=str(G.BASE),
        GIT_CONFIG_COUNT='3',GIT_CONFIG_KEY_2='safe.directory',GIT_CONFIG_VALUE_2=G.REPO.as_posix(),
        N2048_DARIA_TEST_OUTPUT=str(out/'states'),PYTHONDONTWRITEBYTECODE='1')
    cmd=[str(G.Q.JULIA),'--startup-file=no','--compiled-modules=no','--threads=1','--gcthreads=1',
        '--heap-size-hint=1000M','--project='+str(G.BASE),'--depwarn=error',str(G.RUNNER/'test_daria.jl')]
    (out/'command.json').write_text(json.dumps({'command':cmd,'cwd':str(G.RUNNER),'offline':True},indent=2)+'\n')
    with (out/'stdout.log').open('xb') as log,(out/'stderr.log').open('xb') as err:
        result=subprocess.run(cmd,cwd=G.RUNNER,env=env,stdout=log,stderr=err,creationflags=subprocess.CREATE_NO_WINDOW)
    record={'exit_code':result.returncode,'production_cases':0,'canonical_input_preflight':False}
    (out/'result.json').write_text(json.dumps(record)+'\n');print(json.dumps(record),flush=True)
    return result.returncode

if __name__=='__main__':raise SystemExit(main())
