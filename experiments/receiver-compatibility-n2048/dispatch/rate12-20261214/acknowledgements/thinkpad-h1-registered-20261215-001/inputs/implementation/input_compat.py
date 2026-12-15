#!/usr/bin/env python3
"""Run the unchanged producer with installed Python3.10 NumPy/tomli; no downloads."""
import hashlib,os,runpy,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parent
BUNDLE=ROOT/"frozen-source/experiments/receiver-compatibility-n2048/inputs/bundle.py"
def file_digest(stream,digest):
 result=hashlib.new(digest)
 while True:
  block=stream.read(262144)
  if not block:break
  result.update(block)
 return result
def install_compatibility():
 import tomli
 sys.modules.setdefault("tomllib",tomli)
 if not hasattr(hashlib,"file_digest"):hashlib.file_digest=file_digest
def guard_route():
 expected="/tmp/jadejcade-r3-exclusive.lock"
 if os.environ.get("DARIA_IRIS_NUMERICAL_LOCK")!=expected:raise ValueError("Explicit global numerical route required")
 fd=int(os.environ["DARIA_PRODUCER_LOCK_FD"])
 a=os.fstat(fd);b=os.stat(expected)
 if (a.st_dev,a.st_ino)!=(b.st_dev,b.st_ino):raise ValueError("Inherited numerical lock inode differs")
 return fd
def inherited_subprocess_run(fd,original_run):
 def inherited_run(*args,**kwargs):
  existing=tuple(kwargs.get("pass_fds",()))
  kwargs["pass_fds"]=tuple(sorted(set((*existing,fd))))
  return original_run(*args,**kwargs)
 return inherited_run
def main():
 install_compatibility()
 fd=guard_route()
 # The frozen producer uses subprocess.run to start Julia. Preserve the held
 # numerical FD across that process boundary as well as across this launcher.
 subprocess.run=inherited_subprocess_run(fd,subprocess.run)
 sys.argv=[str(BUNDLE),*sys.argv[1:]]
 runpy.run_path(str(BUNDLE),run_name="__main__")
if __name__=="__main__":main()

