"""Isolated 188-case validation only; never launch the full campaign."""
from pathlib import Path
import sys

workspace=Path(__file__).resolve().parents[1]
bundle=workspace/'outputs/daria-windows'
sys.path.insert(0,str(bundle))
import runner_fast_frontend as runner

cfg=runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=[1]))
cfg['results']=bundle/'validation-fast-frontend/smoke-run'
with runner.exclusive_lock(cfg['results']):
    workers=runner.check(cfg,load_packages=False,require_smoke=False)
    runner.prepare(cfg,workers)
    runner.execute(cfg,workers,smoke_only=True)
print('ISOLATED_V6_SMOKE_PASSED',flush=True)
