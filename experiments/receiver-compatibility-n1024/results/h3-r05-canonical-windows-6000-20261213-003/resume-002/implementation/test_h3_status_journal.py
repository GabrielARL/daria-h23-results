from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import hashlib,json,subprocess,sys,unittest
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_status_journal as J

class StatusJournalTests(unittest.TestCase):
    def setUp(self):
        self.tmp=TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.path=Path(self.tmp.name)/'status.json';self.path.write_text('{"completed":1}')

    def test_cross_process_reader_blocks_mirror_but_not_progress(self):
        code='import sys; f=open(sys.argv[1],"rb"); print("LOCKED",flush=True); sys.stdin.readline(); f.close()'
        child=subprocess.Popen([sys.executable,'-c',code,str(self.path)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,
            text=True,creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            self.assertEqual(child.stdout.readline().strip(),'LOCKED')
            for done in (2,3):
                self.assertFalse(J.write_status(self.path,json.dumps({'completed':done}),timeout=.03))
                self.assertEqual(J.latest(self.path)['completed'],done)
            self.assertEqual(json.loads(self.path.read_text())['completed'],1)
        finally:
            child.communicate('\n',timeout=10)
        self.assertTrue(J.write_status(self.path,'{"completed":4}'))
        self.assertEqual(json.loads(self.path.read_text())['completed'],4)
        self.assertEqual(len(list(J.folder(self.path).glob('*.json'))),3)

    def test_exclusive_reader_does_not_block_journal_reader(self):
        h=J.IO.kernel.CreateFileW(str(self.path),0x80000000,0,None,3,0x80,None)
        self.assertNotEqual(h,J.IO.INVALID_HANDLE)
        try:
            self.assertFalse(J.write_status(self.path,'{"phase":"target_reached"}',timeout=.03))
            self.assertEqual(J.latest(self.path)['phase'],'target_reached')
        finally:J.IO.kernel.CloseHandle(h)

    def test_restart_reads_latest_completed_snapshot(self):
        J.write_status(self.path,'{"completed":2}')
        (J.folder(self.path)/'99999999999999999999-incomplete.tmp').write_text('{')
        self.assertEqual(J.latest(self.path)['completed'],2)

    def test_corrupt_snapshot_fails_closed(self):
        J.write_status(self.path,'{"completed":2}')
        p=next(J.folder(self.path).glob('*.json'));r=json.loads(p.read_text());r['document']['completed']=6000
        p.write_text(json.dumps(r))
        with self.assertRaises(AssertionError):J.latest(self.path)

    def test_disk_failure_is_not_suppressed(self):
        with patch.object(J,'STRICT_WRITE',side_effect=OSError(28,'disk full')):
            with self.assertRaises(OSError):J.write_status(self.path,'{}')
        self.assertEqual(json.loads(self.path.read_text())['completed'],1)

    def test_checkpoint_failures_remain_strict(self):
        with patch.object(J,'STRICT_WRITE',side_effect=PermissionError('locked checkpoint')):
            with self.assertRaises(PermissionError):J.routed_write(self.path.with_name('checkpoint.json'),'{}')

    def test_malformed_document_is_not_suppressed(self):
        with self.assertRaises(json.JSONDecodeError):J.write_status(self.path,'{')

if __name__=='__main__':unittest.main()
