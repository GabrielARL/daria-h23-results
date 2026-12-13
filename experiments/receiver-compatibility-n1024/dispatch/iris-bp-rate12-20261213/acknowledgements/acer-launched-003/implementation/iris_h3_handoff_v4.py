"""Reviewed fresh IRIS attempt; retain every original handoff/numerical gate."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R2
R2.configure()
import h3_status_journal as J
import h3_windows_status_io as IO
import h3_half_resume002_controller as R
import iris_h3_handoff as H

if __name__=='__main__':
    R.check_registration()
    strict_read=H.read_json
    H.read_json=lambda path:J.latest(path) if Path(path).name=='status.json' else strict_read(path)
    IO.atomic_write=J.routed_write
    H.main()
