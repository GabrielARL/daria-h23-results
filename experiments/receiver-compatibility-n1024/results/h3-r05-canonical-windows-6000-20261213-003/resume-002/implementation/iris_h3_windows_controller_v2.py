"""Keep the frozen IRIS supervisor, with durable progress publication only."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_status_journal as J
import h3_windows_status_io as IO
import h3_half_resume002_controller as R
import iris_h3_windows_controller as original

if __name__=='__main__':
    R.check_registration()
    IO.atomic_write=J.routed_write
    original.main()
