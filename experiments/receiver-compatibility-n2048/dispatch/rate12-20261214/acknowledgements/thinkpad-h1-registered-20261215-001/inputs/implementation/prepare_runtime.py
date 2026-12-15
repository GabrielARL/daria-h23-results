#!/usr/bin/env python3.11
"""Materialize exact offline source assets; never generate a physical input or solve."""
import hashlib,json,os,shutil,subprocess,tomllib
from pathlib import Path
ROOT=Path(__file__).resolve().parent
SOURCE=ROOT/"frozen-source"
COMMIT="1d5abcf759b5430f0bd65b0c09a4b2d918403ad5"
BASE=SOURCE/"experiments/receiver-compatibility-n1024"
N2048=SOURCE/"experiments/receiver-compatibility-n2048"
OLD=Path("/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-h3-final752-20261215-001/frozen-source-003/experiments/receiver-compatibility-n1024")
SCAFFOLD=Path("/home/gabiel/Documents/GitHub/daria-h23-results-ofdm-runners/code/app/scaffolds/h2")
CAPTURES=Path("/home/gabiel/Documents/GitHub/JadeJcade/usb_transfer/DARIA_H23_WINDOWS_4CORE_001/inputs/data")
PACKAGE=ROOT/"runtime-package"
EXPECTED_CAPTURES=["09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45","0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb","e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179","115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa"]
def require(ok,msg):
 if not ok:raise ValueError(msg)
def sha(p):
 with Path(p).open("rb")as f:return hashlib.file_digest(f,"sha256").hexdigest()
def put_json(path,value):
 with Path(path).open("x")as f:json.dump(value,f,indent=2,sort_keys=True);f.write("\n")
def exact_copy(src,dst,digest=None):
 require(src.is_file() and not src.is_symlink(),f"Missing source asset: {src}")
 wanted=digest or sha(src);require(sha(src)==wanted,f"Source asset changed: {src}")
 if dst.exists():require(sha(dst)==wanted,f"Existing source differs: {dst}")
 else:dst.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(src,dst);shutil.copymode(src,dst)
 require(sha(dst)==wanted,"Copied asset hash differs")
 return wanted
def main():
 require(not PACKAGE.exists(),"Runtime preparation already attempted; preserve and inspect it")
 require(subprocess.check_output(["git","-C",str(SOURCE),"rev-parse","HEAD"],text=True).strip()==COMMIT,"Frozen HEAD differs")
 subprocess.run(["git","-C",str(SOURCE),"diff","--quiet",COMMIT,"--"],check=True)
 copied=[]
 for family,name in (("daria","manifest.toml"),("decoder","manifest.json"),("rebecca","source_manifest.json"),("runtime","manifest.json"),("iris","manifest.json")):
  folder=BASE/"sources"/family;manifest=tomllib.loads((folder/name).read_text()) if name.endswith(".toml") else json.loads((folder/name).read_text())
  for item in manifest.get("sources",manifest.get("files",[])):
   rel=item.get("file",item.get("path"));target=(folder/rel).resolve()
   require(target.is_relative_to(folder.resolve()),"Source cache path escapes family")
   exact_copy(OLD/"sources"/family/rel,target,item["sha256"]);copied.append(target)
 manifest=json.loads((BASE/"sources/runtime/manifest.json").read_text())
 require(manifest["revision"]=="d6f9d89390480658a077822fb8cd6b2b34f8322c","Wrong runtime revision")
 runtime=[]
 for item in manifest["files"]:
  rel=Path(item["path"]).relative_to("cache")
  target=PACKAGE/"app/scaffolds/h2/frozen"/rel
  exact_copy(BASE/"sources/runtime"/item["path"],target,item["sha256"]);runtime.append(target)
 for name in ("Project.toml","Manifest.toml"):
  exact_copy(SCAFFOLD/"frozen/environment"/name,PACKAGE/"app/scaffolds/h2/frozen/environment"/name)
 exact_copy(SCAFFOLD/"campaign.toml",PACKAGE/"app/scaffolds/h2/campaign.toml")
 captures={}
 for number,digest in enumerate(EXPECTED_CAPTURES,1):
  original=CAPTURES/f"red_{number}.mat";require(sha(original)==digest,"Capture hash differs")
  target=PACKAGE/"inputs/data"/original.name;target.parent.mkdir(parents=True,exist_ok=True)
  os.link(original,target);require(sha(target)==digest,"Hardlinked capture changed");captures[str(target)]=dict(sha256=digest,bytes=target.stat().st_size,source=str(original),hardlink=True)
 files={}
 # Explicit code-only closure. Receiver input arrays and raw captures are separately pinned.
 for directory in (BASE,N2048):
  for p in directory.iterdir():
   if p.is_file() and p.suffix in (".jl",".py",".toml",".sh",".json"):files[str(p)]=sha(p)
 for p in (BASE/"sources").rglob("*"):
  if p.is_file() and "__pycache__" not in p.parts:files[str(p)]=sha(p)
 for p in (N2048/"configs").glob("*.toml"):files[str(p)]=sha(p)
 for p in (N2048/"inputs").iterdir():
  if p.is_file() and p.suffix in (".jl",".py",".md"):files[str(p)]=sha(p)
 for name in ("reference.toml.gz","pins.json"):
  p=N2048/"dispatch/rate12-20261214/acknowledgements/h2/inputs-001"/name
  require(p.is_file(),"Published H2 transmitter reference unavailable");files[str(p)]=sha(p)
 inventory=BASE/"results/paper-speed-007/plan.toml";require(inventory.is_file(),"Frozen DARIA inventory missing");files[str(inventory)]=sha(inventory)
 for p in (PACKAGE/"app/scaffolds/h2").rglob("*"):
  if p.is_file():files[str(p)]=sha(p)
 for name in ("prepare_runtime.py","input_compat.py","input_guard.py","test_input_preparation.py"):
  p=ROOT/name;files[str(p)]=sha(p)
 closure=dict(schema_version=1,source_commit=COMMIT,files=[dict(path=p,sha256=d)for p,d in sorted(files.items())])
 put_json(ROOT/"receiver-source-closure.json",closure)
 put_json(ROOT/"runtime-preparation.json",dict(schema_version=1,status="passed",source_commit=COMMIT,
   receiver_runs=0,physical_inputs_generated=0,prepared_source_files=len(copied),runtime_source_files=len(runtime),
   package=str(PACKAGE),project=str(PACKAGE/"app/scaffolds/h2/frozen/environment"),
   captures=captures,receiver_source_closure_sha256=sha(ROOT/"receiver-source-closure.json"),
   source_files=len(files),source_bytes=sum(Path(p).stat().st_size for p in files)))
 print(json.dumps(dict(status="passed",prepared_source_files=len(copied),runtime_source_files=len(runtime),source_files=len(files),receiver_runs=0,physical_inputs_generated=0)))
if __name__=="__main__":main()

