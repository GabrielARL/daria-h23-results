from pathlib import Path
from tempfile import TemporaryDirectory
import threading
import time
import tomllib
import unittest
import sys
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parent))
import h3_windows_status_io as io

class WindowsStatusTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name) / 'status.toml'
        self.path.write_text('state = "running"\ndone = 7\n')

    def test_reader_allows_julia_delete_then_rename_while_open(self):
        replacement = self.path.with_name('next.toml')
        replacement.write_text('state = "running"\ndone = 8\n')
        with io.open_shared(self.path):
            self.path.unlink()
            replacement.rename(self.path)
        self.assertEqual(io.read_status(self.path)['done'], 8)

    def test_atomic_replace_recovers_after_real_reader_closes(self):
        ready = threading.Event()
        def hold_reader():
            with io.open_shared(self.path):
                ready.set()
                time.sleep(0.12)
        thread = threading.Thread(target=hold_reader)
        thread.start(); ready.wait()
        events = []
        io.atomic_write(self.path, 'done=11', timeout=1, event=events.append)
        thread.join()
        self.assertEqual(io.read_status(self.path)['done'], 11)
        self.assertTrue(events[-1]['recovered'])

    def test_real_windows_exclusive_lock_recovers(self):
        handle = io.kernel.CreateFileW(str(self.path), 0x80000000, 0, None, 3, 0x80, None)
        self.assertNotEqual(handle, io.INVALID_HANDLE)
        def release():
            time.sleep(0.12)
            io.kernel.CloseHandle(handle)
        thread = threading.Thread(target=release)
        thread.start()
        events = []
        result = io.read_status(self.path, timeout=1, event=events.append)
        thread.join()
        self.assertEqual(result['done'], 7)
        self.assertTrue(events[-1]['recovered'])
        self.assertGreater(events[-1]['retries'], 0)

    def test_permission_error_is_retried_but_not_hidden_forever(self):
        with patch.object(io, 'read_shared_bytes', side_effect=PermissionError('locked')):
            with self.assertRaises(PermissionError):
                io.read_status(self.path, timeout=0.03)

    def test_replacement_gap_recovers(self):
        with patch.object(io, 'read_shared_bytes', side_effect=[FileNotFoundError(), b'done=9']):
            self.assertEqual(io.read_status(self.path)['done'], 9)

    def test_missing_startup_status_remains_missing(self):
        self.path.unlink()
        self.assertEqual(io.read_status(self.path, timeout=0.02), {})

    def test_bad_toml_is_not_suppressed(self):
        self.path.write_text('state = [')
        with self.assertRaises(tomllib.TOMLDecodeError):
            io.read_status(self.path)

    def test_worker_failure_is_returned_unchanged(self):
        self.path.write_text('state="failed"\nerror="numerical gate"')
        self.assertEqual(io.read_status(self.path), {'state': 'failed', 'error': 'numerical gate'})

    def test_atomic_replace_retries_without_rewriting_payload(self):
        real_replace = io.os.replace
        calls = []
        def blocked_once(source, target):
            calls.append(Path(source).read_text())
            if len(calls) == 1:
                raise PermissionError('sharing violation')
            real_replace(source, target)
        with patch.object(io.os, 'replace', side_effect=blocked_once):
            io.atomic_write(self.path, 'done=10')
        self.assertEqual(calls, ['done=10', 'done=10'])
        self.assertEqual(io.read_status(self.path)['done'], 10)

if __name__ == '__main__':
    unittest.main()
