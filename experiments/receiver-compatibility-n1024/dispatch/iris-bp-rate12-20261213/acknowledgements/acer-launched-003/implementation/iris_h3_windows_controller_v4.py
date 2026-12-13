"""Eager module startup plus the existing Windows supervision safeguards."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R2
R2.configure()
import h3_status_journal as J
import h3_windows_status_io as IO
import h3_half_resume002_controller as R
import iris_h3_windows_controller as W

if __name__=='__main__':
    R.check_registration()
    IO.atomic_write=J.routed_write
    original_command=W.C.worker_command
    def command(args):
        result=original_command(args)
        position=result.index(str(W.Q.RUNNER/'iris_campaign.jl'))
        result[position]=str(R2.BOOTSTRAP)
        return result
    W.C.worker_command=command
    W.main()
