"""Read resources for child workers owned by this controller on Windows."""
import ctypes,os
from ctypes import wintypes
class MemoryStatus(ctypes.Structure):
    _fields_=[('length',wintypes.DWORD),('load',wintypes.DWORD)]+[(name,ctypes.c_ulonglong) for name in
        ('total_physical','available_physical','total_pagefile','available_pagefile','total_virtual','available_virtual','extended_virtual')]
class ProcessMemory(ctypes.Structure):
    _fields_=[('cb',wintypes.DWORD),('faults',wintypes.DWORD)]+[(name,ctypes.c_size_t) for name in
        ('peak_working_set','working_set','peak_paged_pool','paged_pool','peak_nonpaged_pool','nonpaged_pool','pagefile','peak_pagefile')]
kernel=ctypes.WinDLL('kernel32',use_last_error=True)
psapi=ctypes.WinDLL('psapi',use_last_error=True)
kernel.GetProcessTimes.argtypes=[wintypes.HANDLE]+[ctypes.POINTER(wintypes.FILETIME)]*4
kernel.GetProcessTimes.restype=wintypes.BOOL
kernel.SetProcessAffinityMask.argtypes=[wintypes.HANDLE,ctypes.c_size_t]
kernel.SetProcessAffinityMask.restype=wintypes.BOOL
psapi.GetProcessMemoryInfo.argtypes=[wintypes.HANDLE,ctypes.POINTER(ProcessMemory),wintypes.DWORD]
psapi.GetProcessMemoryInfo.restype=wintypes.BOOL
def memory():
    m=MemoryStatus();m.length=ctypes.sizeof(m)
    if not kernel.GlobalMemoryStatusEx(ctypes.byref(m)):raise ctypes.WinError(ctypes.get_last_error())
    return {'total_physical_bytes':m.total_physical,'available_physical_bytes':m.available_physical}
def pin(process,lane):
    if not kernel.SetProcessAffinityMask(int(process._handle),1<<(lane-1)):raise ctypes.WinError(ctypes.get_last_error())
def sample(process):
    times=[wintypes.FILETIME() for _ in range(4)]
    if not kernel.GetProcessTimes(int(process._handle),*[ctypes.byref(t) for t in times]):raise ctypes.WinError(ctypes.get_last_error())
    seconds=sum((t.dwHighDateTime<<32)|t.dwLowDateTime for t in times[2:])/1e7
    m=ProcessMemory();m.cb=ctypes.sizeof(m)
    if not psapi.GetProcessMemoryInfo(int(process._handle),ctypes.byref(m),m.cb):raise ctypes.WinError(ctypes.get_last_error())
    return {'pid':process.pid,'cpu_seconds':seconds,'working_set_bytes':m.working_set,'peak_working_set_bytes':m.peak_working_set}
