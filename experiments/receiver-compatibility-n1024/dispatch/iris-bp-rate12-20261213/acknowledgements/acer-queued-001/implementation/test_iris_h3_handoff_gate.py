from pathlib import Path
import copy,msvcrt,subprocess,sys,tempfile,unittest
sys.path.insert(0,str(Path(__file__).resolve().parent))
from iris_h3_handoff_gate import completion_ready,lock_existing

class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.status={'phase':'target_reached','completed_cases':6000}
        self.complete={'status':'target_reached','completed_cases':6000,'state_readback_audits':6000,
            'run_sha256':'a'*64,'full_population_complete':False}
        self.workers=[{'lane':i,'state':'stopped'} for i in range(1,9)]
    def ready(self):return completion_ready(self.status,self.complete,self.workers,'a'*64)
    def test_complete_assignment_admitted(self):self.assertTrue(self.ready())
    def test_live_or_failed_campaign_blocked(self):
        self.status['phase']='campaign_running';self.assertFalse(self.ready())
        self.status['phase']='target_reached';self.status['status']='failed';self.assertFalse(self.ready())
    def test_receipt_count_is_not_sufficient(self):
        self.complete['state_readback_audits']=5999;self.assertFalse(self.ready())
        self.complete['state_readback_audits']=6000;self.status['completed_cases']=5999;self.assertFalse(self.ready())
    def test_other_source_or_missing_completion_blocked(self):
        self.complete['run_sha256']='b'*64;self.assertFalse(self.ready())
        self.complete={};self.assertFalse(self.ready())
    def test_any_live_or_missing_worker_blocks(self):
        self.workers[3]['state']='running';self.assertFalse(self.ready())
        self.workers.pop(3);self.assertFalse(self.ready())
    def test_controller_lock_excludes_overlap(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'controller.lock';path.write_bytes(b'1')
            with path.open('r+b') as held:
                msvcrt.locking(held.fileno(),msvcrt.LK_NBLCK,1)
                with self.assertRaises(OSError):
                    with lock_existing([path]):pass
            with lock_existing([path]):pass
    def test_windows_lock_blocks_independent_process_until_release(self):
        code="""import msvcrt,sys
with open(sys.argv[1],'r+b') as stream:
    try:
        msvcrt.locking(stream.fileno(),msvcrt.LK_NBLCK,1)
    except OSError:
        sys.exit(73)
"""
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'controller.lock';path.write_bytes(b'1')
            def contender():
                return subprocess.run([sys.executable,'-c',code,str(path)],capture_output=True,timeout=30,
                    creationflags=subprocess.CREATE_NO_WINDOW).returncode
            with lock_existing([path]):self.assertEqual(contender(),73)
            self.assertEqual(contender(),0)
if __name__=='__main__':unittest.main()
