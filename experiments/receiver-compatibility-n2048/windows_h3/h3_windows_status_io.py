"""Windows status-file I/O that tolerates atomic replacement and brief locks."""
from contextlib import contextmanager
from pathlib import Path
import ctypes
from ctypes import wintypes
import os
import time
import tomllib
import uuid

kernel = ctypes.WinDLL('kernel32', use_last_error=True)
kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD,
    ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
kernel.CreateFileW.restype = wintypes.HANDLE
kernel.ReadFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD,
    ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p]
kernel.ReadFile.restype = wintypes.BOOL
kernel.CloseHandle.argtypes = [wintypes.HANDLE]
kernel.CloseHandle.restype = wintypes.BOOL
INVALID_HANDLE = ctypes.c_void_p(-1).value

@contextmanager
def open_shared(path):
    # FILE_SHARE_DELETE is essential: Julia replaces worker status files.
    handle = kernel.CreateFileW(str(Path(path).resolve()), 0x80000000, 1 | 2 | 4,
        None, 3, 0x80, None)
    if handle == INVALID_HANDLE:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        yield handle
    finally:
        if not kernel.CloseHandle(handle):
            raise ctypes.WinError(ctypes.get_last_error())

def read_shared_bytes(path):
    parts = []
    with open_shared(path) as handle:
        buffer = ctypes.create_string_buffer(65536)
        while True:
            count = wintypes.DWORD()
            if not kernel.ReadFile(handle, buffer, len(buffer), ctypes.byref(count), None):
                raise ctypes.WinError(ctypes.get_last_error())
            if count.value == 0:
                break
            parts.append(buffer.raw[:count.value])
    return b''.join(parts)

def transient(exc):
    return isinstance(exc, (PermissionError, FileNotFoundError)) or getattr(exc, 'winerror', None) in (2, 3, 5, 32, 33)

def retry(operation, *, timeout=5.0, event=None, label='file I/O'):
    started = time.monotonic()
    attempts = 0
    while True:
        try:
            result = operation()
            if attempts and event:
                event({'operation': label, 'retries': attempts, 'recovered': True,
                    'seconds': time.monotonic() - started})
            return result
        except OSError as exc:
            if not transient(exc) or time.monotonic() - started >= timeout:
                if attempts and event:
                    event({'operation': label, 'retries': attempts, 'recovered': False,
                        'seconds': time.monotonic() - started, 'error': str(exc)})
                raise
            attempts += 1
            time.sleep(min(0.02 * 2 ** min(attempts - 1, 4), 0.25,
                max(0, timeout - (time.monotonic() - started))))

def read_status(path, *, timeout=5.0, event=None):
    try:
        data = retry(lambda: read_shared_bytes(path), timeout=timeout, event=event,
            label='read ' + str(path))
    except FileNotFoundError:
        return {}
    # Parsing failures and explicit worker failures must never be hidden by retries.
    return tomllib.loads(data.decode('utf-8'))

def atomic_write(path, data, *, timeout=5.0, event=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + '.tmp-resume-' + uuid.uuid4().hex)
    with temp.open('x', encoding='utf-8', newline='') as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    retry(lambda: os.replace(temp, path), timeout=timeout, event=event,
        label='replace ' + str(path))
