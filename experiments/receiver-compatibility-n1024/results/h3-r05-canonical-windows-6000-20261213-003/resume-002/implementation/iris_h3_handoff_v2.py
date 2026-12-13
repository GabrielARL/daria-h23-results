"""Read durable status snapshots without changing any IRIS execution gates."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_status_journal as J
import h3_windows_status_io as IO
import h3_half_resume002_controller as R
import iris_h3_handoff as H

def main():
    R.check_registration()
    strict_read=H.read_json
    def read_json(path):
        return J.latest(path) if Path(path).name=='status.json' else strict_read(path)
    H.read_json=read_json
    IO.atomic_write=J.routed_write
    H.Q.controller_command=lambda limit:[str(H.Q.PYTHON),'-B',str(H.Q.ROOT/'work/iris_h3_windows_controller_v2.py'),*H.Q.controller_args(limit)]
    H.main()

if __name__=='__main__':main()
