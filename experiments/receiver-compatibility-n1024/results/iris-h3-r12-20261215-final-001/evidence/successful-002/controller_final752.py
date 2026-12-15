#!/usr/bin/env python3.11
"""Bounded H3 IRIS continuation using an unchanged frozen scientific campaign."""
from __future__ import annotations
import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import time
import tomllib

HERE = Path(__file__).resolve().parent
FROZEN = Path("/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-h3-final752-20261215-001/frozen-source-003")
RUNNER = FROZEN / "experiments/receiver-compatibility-n1024"
INPUT_SOURCE = Path("/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001")
INPUTS = INPUT_SOURCE / "inputs"
OUTPUT, CONTROL = HERE / "output", HERE / "control"
COMMIT = "4605e5f283b317c1ab4cb9000f0466257a290995"
AUTHORIZATION = "H3-R12-IRIS-FINAL752-20261215-002"
FIRST, LAST, TOTAL = 8273, 9024, 752
RESERVE, HEADROOM = 10 * 1024**3, 256 * 1024**2
ROUTE = Path("/tmp/jadejcade-r3-exclusive.lock")
CORE_SHA = {
 "iris_campaign.jl":"90c20bf88cf936c3ff9168ace902746749b3cb2a3512fe36489a37a853d2b583",
 "iris_controller.py":"cf4f9d3e18792c9258a872f8e335ef2ba43c0571b42d0503e50f76eaf9acdc33",
}
def need(ok, message):
    if not ok: raise ValueError(message)
def sha(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), f"Missing or unsafe file: {path}")
    with path.open("rb") as stream: return hashlib.file_digest(stream,"sha256").hexdigest()
def jread(path):
    return json.loads(Path(path).read_text())
def tread(path):
    with Path(path).open("rb") as stream: return tomllib.load(stream)
def ids():
    return [f"p15-snr{s:02d}-red4-h3-f{f:02d}" for s in range(0,31,2) for f in range(1,48)]
def save(path, document, *, replace=False):
    path=Path(path); need(replace or not path.exists(),f"Existing immutable artifact: {path}")
    path.parent.mkdir(parents=True,exist_ok=True)
    temporary=path.with_name(path.name+".tmp")
    need(not temporary.exists(),f"Incomplete artifact retained: {temporary}")
    with temporary.open("x") as stream:
        json.dump(document,stream,indent=2,sort_keys=True,allow_nan=False);stream.write("\n")
        stream.flush();os.fsync(stream.fileno())
    os.replace(temporary,path)
def source_guard(config):
    need(config["environment"].get("DARIA_IRIS_NUMERICAL_LOCK") == str(ROUTE), "Explicit configured global lock is required")
    need(config["schema_version"]==1 and config["authorization"]==AUTHORIZATION,"Wrong authorization")
    need(config["N"]==1024 and config["rate"]=="1/2" and config["hydrophone"]==3 and
         config["case_start"]==FIRST and config["case_end"]==LAST,"Wrong assigned interval")
    need(sha(config["_path"])==config["_sha"],"Frozen configuration changed")
    for path,digest in config["source_pins"].items():
        need(sha(path)==digest,f"Pinned source or proof changed: {path}")
    for name,digest in CORE_SHA.items(): need(sha(RUNNER/name)==digest,"Frozen scientific source differs")
    head=subprocess.check_output(["git","-c","index.threads=1","-C",str(FROZEN),"rev-parse","HEAD"],text=True).strip()
    need(head==COMMIT,"Frozen source HEAD differs")
    subprocess.run(["git","-c","index.threads=1","-C",str(FROZEN),"diff","--quiet",COMMIT,"--"],check=True)
    pins=tread(HERE/"runtime-pins.toml")
    need(pins["authorization"]==AUTHORIZATION and pins["source_commit"]==COMMIT,"Runtime registration differs")
    for name,key in (("completion.toml","completion_sha256"),("canonical-input-request.toml","request_sha256"),
                     ("source-provenance.toml","provenance_sha256"),("reference.toml","reference_sha256")):
        need(sha(INPUTS/name)==pins[key],"Registered physical input changed")
    validation=jread(INPUT_SOURCE/"input-validation.json")
    expected=dict(status="passed",N=1024,rate="1/2",hydrophone=3,case_start=FIRST,case_end=LAST,
                  cases=TOTAL,production_receiver_solves=0,newly_registered=True,
                  historical_reference_equivalence_claimed=False,
                  all_case_metadata_and_object_hashes_verified=True,received_addition_exact=True,
                  h1_payload_transmitted_hashes_verified=True,historical_h3_overlap_cases_verified=8,
                  hash_identity_tolerance=0)
    need(all(validation.get(k)==v for k,v in expected.items()),"Independent input validation absent")
    need(validation["validator_sha256"]==sha(INPUT_SOURCE/"verify_inputs.py"),"Independent validator changed")
    ref=tread(INPUTS/"reference.toml")
    need(set(ref["cases"])==set(ids()),"Reference population differs")
    for key in ("reference_sha256","completion_sha256","request_sha256","provenance_sha256"):
        need(validation[key]==pins[key],"Validation manifest binding differs")
    prefix=jread(HERE/"prefix-preservation.json")
    need(prefix["status"]=="verified_published_8272_prefix" and prefix["completed_cases"]==8272 and
         prefix["receiver"]=="IRIS-BP" and prefix["N"]==1024 and prefix["rate"]=="1/2" and
         prefix["hydrophone"]==3 and prefix["new_case_start"]==FIRST and prefix["new_case_end"]==LAST,
         "Preserved IRIS prefix scope differs")
    for path,digest in prefix["bound_artifacts"].items():
        need(sha(path)==digest,"Published IRIS prefix audit changed")
    verified = next(Path(path) for path in prefix["bound_artifacts"] if path.endswith("/completion-verification.json"))
    record = jread(verified)
    need(record["status"]=="passed" and record["combined_completed_cases"]==8272 and
         record["authenticated_preserved_prefix_cases"]==6000 and record["authenticated_tail_cases"]==2272 and
         record["all_state_receipt_marker_triples_authenticated"] and record["worker_exit_code"]==0,
         "Published prefix audit is not terminally authenticated")
    need(record["prefix_audit_sha256"] == next(d for p,d in prefix["bound_artifacts"].items() if p.endswith("/prefix-audit.json")) and
         record["tail_audit_sha256"] == next(d for p,d in prefix["bound_artifacts"].items() if p.endswith("/tail-audit.json")),
         "Published predecessor audit bindings differ")
    review = jread(HERE/"prior-attempt-review.json")
    need(review["status"]=="reviewed_paused_before_any_completed_case" and review["completed_cases"]==0 and
         review["new_attempt_authorized_by_parent_review"] is True and review["automatic_retry"] is False,
         "Explicit prior-attempt review is required")
    for path,digest in review["bound_artifacts"].items():
        need(sha(path)==digest,"Preserved failed-attempt evidence changed")
    prior = Path(review["prior_run_root"])/"output"
    progress = tread(prior/"progress.toml")
    need(progress["status"]=="paused" and progress["completed_cases"]==0 and
         progress["new_cases_this_execution"]==0,"Failed prior attempt has scientific results")
    for folder in ("cases","states","case_completion","validation"):
        path=prior/folder
        need(not path.exists() or not any(path.iterdir()),"Prior attempt has an unreviewed scientific artifact")
    return pins
def load_native(config):
    need(os.environ.get("DARIA_IRIS_NUMERICAL_LOCK") == str(ROUTE), "Actual native numerical lock differs")
    sys.path.insert(0,str(RUNNER))
    spec=importlib.util.spec_from_file_location("frozen_iris_controller",RUNNER/"iris_controller.py")
    native=importlib.util.module_from_spec(spec);spec.loader.exec_module(native)
    pins=tread(HERE/"runtime-pins.toml")
    # Admission only: replace the legacy export registry in this private module,
    # never alter its frozen file or the scientific receiver.
    native.EXPORT_SHA256=dict(native.EXPORT_SHA256)
    native.EXPORT_SHA256[3]=pins["reference_sha256"]
    native_identity=native.identity
    def bounded_identity(args):
        source_guard(config)
        need(args.hydrophone==3 and args.case_start==FIRST and args.case_end==LAST and
             args.output==OUTPUT and args.input_bundle==INPUTS,"Assignment exceeds final752")
        plan=native_identity(args)
        plan["orchestration_authorization"]=AUTHORIZATION
        plan["prospective_new_inputs"]=True
        plan["historical_reference_equivalence_claimed"]=False
        return plan
    native.identity=bounded_identity
    def worker_command(args):
        phase="preflight" if args.max_new_cases==2 else "production"
        tail=["--hydrophone","3","--rate","1/2","--output",str(OUTPUT),
              "--source-commit",COMMIT,"--reference-index",str(INPUTS/"reference.toml"),
              "--reference-sha256",pins["reference_sha256"],"--input-bundle",str(INPUTS),
              "--case-start",str(FIRST),"--case-end",str(LAST),"--max-new-cases",str(args.max_new_cases)]
        return ["/usr/bin/time","-v","-o",str(CONTROL/f"time-{phase}.txt"),
                os.environ["JULIA_BIN"],"--startup-file=no","--threads=1","--gcthreads=1",
                f"--project={RUNNER}","--depwarn=error",str(HERE/"run_final752.jl"),*tail]
    native.worker_command=worker_command
    native_run = native.run
    def checked_run(args):
        need(os.environ.get("DARIA_IRIS_NUMERICAL_LOCK") == str(ROUTE), "Native lock drifted before execution")
        return native_run(args)
    native.run = checked_run
    return native
def native_args(max_new):
    pins=tread(HERE/"runtime-pins.toml")
    return argparse.Namespace(hydrophone=3,output=OUTPUT,source_commit=COMMIT,
        reference_index=INPUTS/"reference.toml",reference_sha256=pins["reference_sha256"],
        input_bundle=INPUTS,case_start=FIRST,case_end=LAST,max_new_cases=max_new)
def route_free():
    ROUTE.touch(exist_ok=True)
    with ROUTE.open("a+b") as stream:
        try: fcntl.flock(stream,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError: return False
        fcntl.flock(stream,fcntl.LOCK_UN);return True
def rss_kib(path):
    text=Path(path).read_text()
    found=re.findall(r"Maximum resident set size \(kbytes\):\s*(\d+)",text)
    need(len(found)==1,"Missing measured peak RSS")
    need(re.search(r"Exit status:\s*0\s*$",text),"GNU time lacks successful worker exit")
    return int(found[0])
def extra_audit(native,args,expected,complete):
    plan=native.identity(args)
    count=native.verify_artifacts(args,plan,complete)
    need(count==expected,"Authenticated count differs")
    run=tread(OUTPUT/"run.toml")
    need(run["orchestration_attempt_id"]==AUTHORIZATION and run["prospective_new_inputs"] and
         run["historical_reference_equivalence_claimed"] is False and
         run["existing_iris_prefix_cases"]==8272 and run["old_results_modified"] is False,
         "Immutable prospective registration absent")
    gate=tread(OUTPUT/"validation/p15.toml")
    need(gate["status"]=="passed" and gate["full_raw_exact"] and gate["bp_scratch_exact"] and
         gate["input_unchanged"] and gate["payload_scoring_calls"]==0,
         "Full native/optimized gate absent")
    need(sha(OUTPUT/gate["state_path"])==gate["state_sha256"],"Native gate state changed")
    rows=[tread(OUTPUT/"cases"/f"{id}.toml") for id in ids()[:count]]
    for row in rows:
        identity=row["input_identity"]
        need(row["canonical_five_hashes_agree"] and row["state_persisted_before_payload_scoring"] and
             row["state_lossless_readback_verified"] and row["numerical_status"]=="passed",
             "Case lacks state or numerical proof")
        need(identity["prospective_new_inputs"] and identity["historical_reference_equivalence_claimed"] is False,
             "Case prospectivity differs")
    return dict(status="passed",completed_cases=count,total_cases=TOTAL,N=1024,rate="1/2",hydrophone=3,
                case_start=FIRST,case_end=LAST,run_sha256=sha(OUTPUT/"run.toml"),
                receipt_state_hashes_verified=True,native_full_raw_and_bp_scratch_exact=True,
                state_readback_before_scoring=True,prospective_new_inputs=True,
                historical_reference_equivalence_claimed=False,
                largest_retained_state_bytes=max((r["state_bytes"] for r in rows),default=0))
def guard_disk(remaining,per_case):
    available=shutil.disk_usage(HERE).free
    required=RESERVE+HEADROOM+remaining*per_case
    need(available>=required,"Disk budget cannot retain all states and 10GiB reserve")
    return dict(available_bytes=available,required_bytes=required,remaining_cases=remaining,
                per_case_budget_bytes=per_case,reserve_bytes=RESERVE)
def run(config):
    CONTROL.mkdir(exist_ok=True)
    with (CONTROL/"queue.lock").open("a+b") as queue:
        fcntl.flock(queue,fcntl.LOCK_EX|fcntl.LOCK_NB)
        source_guard(config)
        need(not (CONTROL/"failure.json").exists(),"Prior failure preserved; explicit review required")
        need(not OUTPUT.exists(),"Fresh IRIS final752 output required; do not silently reopen a failed attempt")
        need(route_free(),"Numerical lock still held")
        for path in (HERE/"registration.json",HERE/"prefix-preservation.json"): sha(path)
        os.environ.update(config["environment"])
        native=load_native(config)
        initial=guard_disk(2,5_000_000)
        save(CONTROL/"launch.json",dict(state="preflight",authorization=AUTHORIZATION,hostname=socket.gethostname(),
             controller_pid=os.getpid(),config_sha256=config["_sha"],initial_disk=initial,
             preserved_iris_prefix_cases=8272,existing_cases_rerun=0))
        try:
            native.run(native_args(2))
            audit=extra_audit(native,native_args(2),2,False)
            measured=rss_kib(CONTROL/"time-preflight.txt")
            need(measured*1024<=2800*1024**2,"Preflight peak RSS exceeds reviewed 2800MiB budget")
            per_case=max(5_000_000,int(audit["largest_retained_state_bytes"]*1.5)+65536)
            budget=guard_disk(TOTAL-2,per_case)
            save(CONTROL/"preflight-passed.json",dict(audit,peak_rss_kib=measured,production_budget=budget))
            source_guard(config)
            save(CONTROL/"production-launch.json",dict(state="production",authenticated_preflight_cases=2,
                 remaining_new_cases=750,worker_count=1,numerical_threads=1,existing_cases_rerun=0))
            native.run(native_args(0))
            final=extra_audit(native,native_args(0),TOTAL,True)
            final["peak_rss_kib"]=rss_kib(CONTROL/"time-production.txt")
            source_guard(config)
            save(CONTROL/"final-audit.json",final)
            save(CONTROL/"terminal.json",dict(state="complete",authorization=AUTHORIZATION,receiver="IRIS-BP",
                 N=1024,rate="1/2",hydrophone=3,case_start=FIRST,case_end=LAST,completed_cases=TOTAL,
                 preserved_prefix_cases=8272,combined_h3_cases=9024,pending_cases=0,
                 input_registration="prospective; no archived-equivalence claim",worker_exit_code=0,
                 final_audit_sha256=sha(CONTROL/"final-audit.json"),config_sha256=config["_sha"]))
        except BaseException as error:
            save(CONTROL/"failure.json",dict(state="failed",error=repr(error),retry_automatic=False,
                 preserved_outputs=True),replace=False)
            raise
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config",type=Path,required=True)
    parser.add_argument("--config-sha256",required=True)
    parser.add_argument("--check-only",action="store_true")
    args=parser.parse_args()
    need(sha(args.config)==args.config_sha256,"Config SHA differs")
    config=jread(args.config);config.update(_path=str(args.config.resolve()),_sha=args.config_sha256)
    source_guard(config)
    if args.check_only:
        os.environ.update(config["environment"])
        native=load_native(config);plan=native.identity(native_args(2))
        print(json.dumps(dict(status="passed",receiver_runs=0,cases=len(plan["case_ids"]),
              route_free=route_free(),source_commit=COMMIT,input_mode="registered prospective physical arrays")))
    else: run(config)
if __name__=="__main__": main()

