#!/usr/bin/env python3.11
"""Export verified input metadata only; refuse unfinished generation and all raw arrays."""
import argparse,gzip,hashlib,io,json,os,re,shutil,tarfile,tomllib
from pathlib import Path
ROOT=Path(__file__).resolve().parent
COMMIT="1d5abcf759b5430f0bd65b0c09a4b2d918403ad5"
ID=re.compile(r"^(p025|p05|p15)-snr(00|02|04|06|08|10|12|14|16|18|20|22|24|26|28|30)-red[1-4]-h1-f(0[1-9]|[1-3][0-9]|4[0-7])$")
FIVE=("payload","transmitted","replayed","noise","received")
def need(ok,msg):
 if not ok:raise ValueError(msg)
def regular(path):
 path=Path(path);need(path.is_file() and not path.is_symlink(),f"Missing or unsafe metadata: {path}");return path
def sha(path):
 with regular(path).open("rb")as stream:return hashlib.file_digest(stream,"sha256").hexdigest()
def read_json(path):return json.loads(regular(path).read_text())
def read_toml(path):return tomllib.loads(regular(path).read_text())
def write_json(path,value):
 with Path(path).open("x")as stream:json.dump(value,stream,indent=2,sort_keys=True);stream.write("\n")
def population():
 return [f"{p}-snr{s:02d}-red{c}-h1-f{f:02d}"for p in ("p025","p05","p15")for c in range(1,5)for s in range(0,31,2)for f in range(1,48)]
def gzip_exact(source,target):
 data=regular(source).read_bytes()
 with Path(target).open("xb")as raw:
  with gzip.GzipFile(filename="",mode="wb",fileobj=raw,compresslevel=6,mtime=0)as stream:stream.write(data)
 need(gzip.decompress(Path(target).read_bytes())==data,"Gzip metadata round-trip differs")
 return dict(sha256=sha(target),bytes=Path(target).stat().st_size,uncompressed_sha256=hashlib.sha256(data).hexdigest(),uncompressed_bytes=len(data))
def admit(root):
 inputs=root/"inputs";term=read_json(root/"input-terminal.json")
 need(term["status"]=="complete" and term["N"]==2048 and term["rate"]=="1/2" and term["hydrophone"]==1 and
      term["cases"]==9024 and term["receiver_solves"]==0 and term["newly_registered"] and not term["historical_reference_equivalence_claimed"],"Input producer is not verified complete")
 pins=read_json(inputs/"pins.json");need(term["pins"]==pins,"Terminal input pins differ")
 for name in ("completion","provenance","reference","verification"):
  extension=".toml"if name in ("completion","reference")else".json"
  need(sha(inputs/(name+extension))==pins[name+"_sha256"],"Pinned input metadata differs")
 need(sha(root/"input-launch.json")==term["input_launch_sha256"],"Input launch binding differs")
 cross=read_json(root/"transmitter-crosscheck.json")
 need(sha(root/"transmitter-crosscheck.json")==term["transmitter_crosscheck_sha256"] and
      cross["status"]=="passed" and cross["cases"]==9024 and cross["payload_and_transmitted_hashes_exact"] and
      cross["replayed_noise_received_comparison_required"] is False and cross["h1_reference_sha256"]==pins["reference_sha256"],"Transmitter cross-check differs")
 cfg=read_json(root/"input-config.json");launch=read_json(root/"input-launch.json")
 need(sha(root/"input-config.json")==launch["config_sha256"] and cfg["source_commit"]==COMMIT,"Frozen input configuration differs")
 for path,digest in cfg["source_pins"].items():need(sha(path)==digest,"Producer/validation source changed")
 done=read_toml(inputs/"completion.toml");reference=read_toml(inputs/"reference.toml");meta=done["metadata"]
 ids=population()
 need(done["status"]=="complete" and done["production_receiver_solves"]==0 and
      meta["population_complete"] and meta["case_indices"]==list(range(1,9025)) and
      meta["case_ids"]==ids and set(done["cases"])==set(ids) and meta==reference["metadata"] and
      set(reference["cases"])==set(ids),"Incomplete canonical metadata population")
 verify=read_json(inputs/"verification.json")
 need(verify["status"]=="passed" and verify["cases"]==9024 and verify["receiver_solves"]==0,"Independent array verification absent")
 return inputs,term,pins,done,reference,ids
def archive_cases(inputs,target,done,reference,ids):
 with Path(target).open("xb")as raw:
  with gzip.GzipFile(filename="",mode="wb",fileobj=raw,compresslevel=6,mtime=0)as compressed:
   with tarfile.open(fileobj=compressed,mode="w|",format=tarfile.PAX_FORMAT)as archive:
    for index,id in enumerate(ids,1):
     need(ID.fullmatch(id),"Unsafe case ID")
     source=inputs/"cases"/(id+".toml");data=regular(source).read_bytes()
     need(hashlib.sha256(data).hexdigest()==done["cases"][id],"Case receipt hash differs")
     row=tomllib.loads(data.decode())
     need(row["case_id"]==id and row["population_case_index"]==index and row["N"]==2048 and
          row["rate"]=="1/2" and row["hydrophone"]==1 and row["no_receiver_solve"] and
          row["canonical_identity"]==reference["cases"][id],"Case metadata identity differs")
     for name in FIVE:
      need(row["arrays"][name]["sha256"]==row["canonical_identity"][name+"_sha256"] and
           row["arrays"][name]["path"]=="objects/"+row["arrays"][name]["sha256"]+".bin","Array hash references differ")
     item=tarfile.TarInfo("cases/"+id+".toml");item.size=len(data);item.mode=0o644;item.mtime=0;item.uid=item.gid=0;item.uname=item.gname=""
     archive.addfile(item,io.BytesIO(data))
 # Independent archive readback: only regular TOML members, no stored signals.
 observed=[]
 with tarfile.open(target,"r:gz")as archive:
  for member in archive:
   need(member.isfile() and member.name.startswith("cases/") and member.name.endswith(".toml") and
        "/"not in member.name[6:] and ID.fullmatch(member.name[6:-5]),"Non-TOML or unsafe archive member")
   id=member.name[6:-5];stream=archive.extractfile(member);data=stream.read()
   need(hashlib.sha256(data).hexdigest()==done["cases"][id],"Archived case metadata changed")
   observed.append(id)
 need(observed==ids,"Case metadata archive order/coverage differs")
 return dict(sha256=sha(target),bytes=Path(target).stat().st_size,members=len(observed),content="only 9024 regular TOML input receipts; no physical arrays")
def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("--root",type=Path,default=ROOT);parser.add_argument("--output",type=Path,required=True);args=parser.parse_args()
 root=args.root.resolve();output=args.output.resolve()
 inputs,term,pins,done,reference,ids=admit(root)
 need(not output.exists(),"Use a fresh metadata publication output; never overwrite an earlier export")
 need(output.is_relative_to(root),"Metadata publication output must remain in this dedicated run root")
 need(shutil.disk_usage(root).free>10*1024**3+256*1024**2,"Metadata export would endanger 10GiB reserve")
 output.mkdir();files={}
 def copy(source,relative):
  source=regular(source);need(source.suffix not in (".bin",".mat",".so",".jls",".xz"),"Raw array/state/library export forbidden")
  target=output/relative;target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(source,target)
  need(sha(target)==sha(source),"Copied metadata bytes changed");files[relative]=dict(sha256=sha(target),bytes=target.stat().st_size,source=str(source))
 for name in ("prepare_runtime.py","input_compat.py","input_guard.py","test_input_preparation.py","export_input_metadata.py"):
  copy(root/name,"implementation/"+name)
 for name in ("input-config.json","runtime-preparation.json","input-runtime-libraries.json","receiver-source-closure.json","input-launch.json","input-terminal.json","transmitter-crosscheck.json","input-time.txt"):
  copy(root/name,name)
 for name in ("provenance.json","verification.json","pins.json"):copy(inputs/name,name)
 original=root/"frozen-source/experiments/receiver-compatibility-n2048"
 for name in ("inputs/export_inputs.jl","inputs/bundle.py","fixtures.jl"):
  copy(original/name,"frozen-producer/"+name)
 for pilot in ("p025","p05","p15"):copy(original/"configs"/f"n2048-r05-{pilot}.toml","frozen-producer/configs/"+f"n2048-r05-{pilot}.toml")
 files["completion.toml.gz"]=gzip_exact(inputs/"completion.toml",output/"completion.toml.gz")
 files["reference.toml.gz"]=gzip_exact(inputs/"reference.toml",output/"reference.toml.gz")
 files["case-metadata.tar.gz"]=archive_cases(inputs,output/"case-metadata.tar.gz",done,reference,ids)
 manifest=dict(schema_version=1,status="verified_input_metadata_export",N=2048,rate="1/2",hydrophone=1,
    input_cases=9024,production_receiver_solves=0,classification="new receiver-independent physical inputs; no archived-equivalence claim",
    source_commit=COMMIT,input_pins=pins,receiver_results_included=False,raw_arrays_included=False,
    raw_capture_recordings_included=False,full_physical_input_bundle_local_only=str(inputs),
    files=files,total_export_bytes=sum(x["bytes"]for x in files.values()))
 write_json(output/"manifest.json",manifest)
 actual={str(p.relative_to(output))for p in output.rglob("*")if p.is_file()}
 need(actual==set(files)|{"manifest.json"},"Unexpected metadata export member")
 for relative,record in files.items():need(sha(output/relative)==record["sha256"],"Export manifest hash differs")
 write_json(output/"package-verification.json",dict(status="passed",N=2048,rate="1/2",hydrophone=1,
    input_cases=9024,production_receiver_solves=0,manifest_sha256=sha(output/"manifest.json"),
    files_checked=len(files),toml_receipt_archive_members=9024,all_metadata_hashes_verified=True,
    raw_arrays_or_captures_exported=0,receiver_results_included=False))
 print(json.dumps(dict(status="passed",output=str(output),files=len(files)+2,bytes=manifest["total_export_bytes"],
    metadata_cases=9024,receiver_solves=0,arrays_exported=0,manifest_sha256=sha(output/"manifest.json"))))
if __name__=="__main__":main()

