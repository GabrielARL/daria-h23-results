#!/usr/bin/env python3.11
"""Authenticate and launch one pre-registered H1 physical-input generation; never retry."""
import argparse,fcntl,gzip,hashlib,json,os,shutil,subprocess,sys,tomllib
from pathlib import Path
ROOT=Path(__file__).resolve().parent
ROUTE=Path("/tmp/jadejcade-r3-exclusive.lock")
def require(ok,msg):
 if not ok:raise ValueError(msg)
def sha(p):
 p=Path(p);require(p.is_file() and not p.is_symlink(),f"Unsafe file: {p}")
 with p.open("rb")as f:return hashlib.file_digest(f,"sha256").hexdigest()
def jread(path):return json.loads(Path(path).read_text())
def write(path,value):
 with Path(path).open("x")as f:json.dump(value,f,indent=2,sort_keys=True);f.write("\n")
def source_guard(config):
 require(config["schema_version"]==1 and config["N"]==2048 and config["rate"]=="1/2" and config["hydrophone"]==1,"Wrong producer scope")
 require(config["source_commit"]=="1d5abcf759b5430f0bd65b0c09a4b2d918403ad5" and config["receiver_solves"]==0,"Wrong scientific registration")
 require(config["environment"].get("DARIA_IRIS_NUMERICAL_LOCK")==str(ROUTE),"Explicit global lock required")
 for path,digest in config["source_pins"].items():require(sha(path)==digest,"Pinned source changed")
 closure=jread(ROOT/"receiver-source-closure.json")
 require(closure["source_commit"]==config["source_commit"],"Source closure commit differs")
 for x in closure["files"]:require(sha(x["path"])==x["sha256"],"Scientific source closure changed")
 dependencies=jread(ROOT/"input-runtime-libraries.json")
 for path,digest in dependencies["files"].items():require(sha(path)==digest,"Registered producer library changed")
 prep=jread(ROOT/"runtime-preparation.json")
 require(prep["status"]=="passed" and prep["receiver_runs"]==prep["physical_inputs_generated"]==0,"Runtime preparation is not zero-solve")
 require(sha(ROOT/"receiver-source-closure.json")==prep["receiver_source_closure_sha256"],"Runtime source closure binding differs")
 require(subprocess.check_output(["git","-C",str(ROOT/"frozen-source"),"rev-parse","HEAD"],text=True).strip()==config["source_commit"],"Frozen HEAD changed")
 subprocess.run(["git","-C",str(ROOT/"frozen-source"),"diff","--quiet",config["source_commit"],"--"],check=True)
 return prep
def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("--config",type=Path,required=True);parser.add_argument("--config-sha256",required=True);parser.add_argument("--check-only",action="store_true");args=parser.parse_args()
 require(sha(args.config)==args.config_sha256,"Input configuration SHA differs")
 cfg=jread(args.config);prep=source_guard(cfg)
 if args.check_only:
  print(json.dumps(dict(status="passed",receiver_runs=0,physical_inputs_generated=0,cases=9024,hydrophone=1,N=2048,rate="1/2")));return
 out=ROOT/"inputs";require(not out.exists(),"Prior input-generation attempt retained; no automatic retry")
 require(not (ROOT/"input-failure.json").exists(),"Prior producer failure preserved")
 require(shutil.disk_usage(ROOT).free>=cfg["minimum_free_before_generation_bytes"],"Insufficient input-generation disk budget")
 for path,x in prep["captures"].items():require(sha(path)==x["sha256"],"Measured capture changed")
 with ROUTE.open("a+b")as lock:
  fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
  env=dict(os.environ,**cfg["environment"]);env["DARIA_PRODUCER_LOCK_FD"]=str(lock.fileno())
  command=["/usr/bin/time","-v","-o",str(ROOT/"input-time.txt"),cfg["python_numpy"],"-B",str(ROOT/"input_compat.py"),
   "generate","--package",prep["package"],"--output",str(out),"--hydrophone","1","--julia",cfg["julia"],"--depot",cfg["julia_depot"]]
  write(ROOT/"input-launch.json",dict(status="registered_before_generation",config_sha256=args.config_sha256,
   producer_pid=os.getpid(),numerical_lock=str(ROUTE),numerical_lock_device=os.fstat(lock.fileno()).st_dev,
   numerical_lock_inode=os.fstat(lock.fileno()).st_ino,command=command,receiver_solves=0,
   classification="new receiver-independent N2048 H1 physical arrays; no archived-equivalence claim"))
  try:
   with (ROOT/"input-wrapper.log").open("x")as log:
    result=subprocess.run(command,env=env,stdout=log,stderr=subprocess.STDOUT,pass_fds=(lock.fileno(),))
   require(result.returncode==0,"Input producer failed; inspect preserved logs, no automatic retry")
   source_guard(cfg)
   for path,x in prep["captures"].items():require(sha(path)==x["sha256"],"Measured capture changed during generation")
   pins=jread(out/"pins.json");verification=jread(out/"verification.json")
   require(verification["status"]=="passed" and verification["cases"]==9024 and verification["N"]==2048 and verification["hydrophone"]==1 and verification["receiver_solves"]==0,"Independent physical-input verification failed")
   for name in ("completion","provenance","reference","verification"):
    ext=".toml"if name in ("completion","reference")else".json"
    require(sha(out/(name+ext))==pins[name+"_sha256"],"Input verification metadata pin changed")
   published=ROOT/"frozen-source/experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/h2/inputs-001/reference.toml.gz"
   reference_bytes=gzip.decompress(published.read_bytes())
   require(hashlib.sha256(reference_bytes).hexdigest()=="0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea","Published H2 transmitter reference differs")
   h2=tomllib.loads(reference_bytes.decode());h1=tomllib.loads((out/"reference.toml").read_text())
   require(h2["metadata"]["N"]==2048 and h2["metadata"]["hydrophone"]==2 and len(h2["cases"])==9024,"Foreign transmitter reference")
   for id,identity in h1["cases"].items():
    other=h2["cases"][id.replace("-h1-","-h2-")]
    require(all(identity[k]==other[k]for k in ("payload_sha256","transmitted_sha256","payload_bits","payload_seed")),"Hydrophone-independent transmitter hash differs")
   write(ROOT/"transmitter-crosscheck.json",dict(status="passed",cases=9024,reference_hydrophone=2,
      payload_and_transmitted_hashes_exact=True,replayed_noise_received_comparison_required=False,
      h2_reference_sha256=hashlib.sha256(reference_bytes).hexdigest(),h1_reference_sha256=pins["reference_sha256"]))
   write(ROOT/"input-terminal.json",dict(status="complete",cases=9024,N=2048,rate="1/2",hydrophone=1,
      receiver_solves=0,pins=pins,input_launch_sha256=sha(ROOT/"input-launch.json"),
      newly_registered=True,historical_reference_equivalence_claimed=False,
      transmitter_crosscheck_sha256=sha(ROOT/"transmitter-crosscheck.json")))
  except BaseException as error:
   write(ROOT/"input-failure.json",dict(status="failed",error=repr(error),retry_automatic=False,preserved_outputs=True));raise
if __name__=="__main__":main()

