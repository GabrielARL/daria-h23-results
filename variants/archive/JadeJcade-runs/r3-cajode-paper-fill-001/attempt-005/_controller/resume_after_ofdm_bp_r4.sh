#!/usr/bin/env bash
set -euo pipefail
unset BASH_ENV ENV CDPATH GLOBIGNORE
umask 077

upstream_service=ofdm-bp-feedback-x12p5-opt-r4-terminal-recovery-001.service
upstream_root=/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/campaign-n1024-x12-p5-001-r4
repair_source=/home/gabiel/Documents/GitHub/JunaV2-worktrees/ofdm-bp-feedback-20261123/experiments/ofdm_bp_feedback_campaign_r4_terminal_repair/recover_terminal.py
speed_launcher=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-paper-fill-speed-s3-005-20261121/scripts/launch_paper_curve_completion_s3.sh
lock_path=/tmp/jadejcade-r3-exclusive.lock
lock_identity=2051:5268617
plan_file_sha256=07710ed1b2058ab4333f2b286c2bc0e5de5a3bb5abecc2167f9c7ae88c9e8e1e
preflight_file_sha256=3413e928d06c9c367cbd771eb7aae1ee6a96caa2208d15ed405812ae7e824004
repair_source_sha256=381e1fba4e2df52abcae5ea18c541e0c5bf51745798d9e5110780c29a72d8f7f
receipt_set_sha256=c12b169bf01a09eb9525afb57243e04b849609c1cae1f6f7e894310fb46db829
job_checksum_set_sha256=26e22db00b200362a5c94930d999a9f9c921e277a75c290353a1f34ee65b5955
speed_launcher_sha256=bc4c38aefb4de91e031ec05d11917cd6b4d8eba75f4ebdb7e69dc474f88d1071

[[ -f "$lock_path" && ! -L "$lock_path" ]]
[[ "$(/usr/bin/stat -Lc '%d:%i' "$lock_path")" == "$lock_identity" ]]

# The campaign must acquire the shared lock and publish live R4 state before
# this process opens the lock. This prevents the handoff watcher from winning
# the startup race against the campaign it is meant to follow.
observed_live_controller=false
for _ in $(/usr/bin/seq 1 600); do
    load=$(/usr/bin/systemctl --user show "$upstream_service" --property=LoadState --value 2>/dev/null || true)
    active=$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value 2>/dev/null || true)
    main_pid=$(/usr/bin/systemctl --user show "$upstream_service" --property=MainPID --value 2>/dev/null || true)
    if [[ "$load" == loaded && "$active" == active && "$main_pid" =~ ^[1-9][0-9]*$ && \
          -f "$upstream_root/state.json" && -f "$upstream_root/status.json" ]]; then
        if /usr/bin/python3 - "$upstream_root" "$main_pid" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
pid = int(sys.argv[2])
try:
    state = json.loads((root / "state.json").read_text())
    status = json.loads((root / "status.json").read_text())
except (OSError, json.JSONDecodeError):
    raise SystemExit(1)
identity = ("CTRL-OFDM-BP-CE-001-X12P5-001", "CTRL-OFDM-BP-CE-001-X12P5-001-R4")
ok = all(
    (item.get("campaign_id"), item.get("continuation_id")) == identity
    for item in (state, status)
)
ok = ok and state.get("controller_pid") == pid and state.get("status") == "running"
raise SystemExit(0 if ok else 1)
PY
        then
            observed_live_controller=true
            break
        fi
    fi
    /usr/bin/sleep 1
done

[[ "$observed_live_controller" == true ]]
load=$(/usr/bin/systemctl --user show "$upstream_service" --property=LoadState --value 2>/dev/null || true)
active=$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value 2>/dev/null || true)
main_pid=$(/usr/bin/systemctl --user show "$upstream_service" --property=MainPID --value 2>/dev/null || true)
[[ "$load" == loaded && "$active" == active && "$main_pid" =~ ^[1-9][0-9]*$ ]]

exec 9<>"$lock_path"
[[ "$(/usr/bin/stat -Lc '%d:%i' /proc/self/fd/9)" == "$lock_identity" ]]
/usr/bin/printf 'Queued behind %s at %s\n' "$upstream_service" "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --exclusive 9
/usr/bin/printf 'Acquired Route-3 handoff lock at %s\n' "$(/usr/bin/date --iso-8601=seconds)"

for _ in $(/usr/bin/seq 1 120); do
    active=$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value 2>/dev/null || true)
    case "$active" in
        active|activating|deactivating|reloading) /usr/bin/sleep 1 ;;
        *) break ;;
    esac
done
load=$(/usr/bin/systemctl --user show "$upstream_service" --property=LoadState --value 2>/dev/null || true)
case "$load" in
    loaded)
        [[ "$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value)" == inactive ]]
        [[ "$(/usr/bin/systemctl --user show "$upstream_service" --property=Result --value)" == success ]]
        [[ "$(/usr/bin/systemctl --user show "$upstream_service" --property=ExecMainStatus --value)" == 0 ]]
        ;;
    not-found)
        # Transient units may be garbage-collected immediately after a clean
        # exit. The live PID/identity gate above proves this unit existed; the
        # pinned terminal artifacts below remain authoritative in this case.
        ;;
    *)
        /usr/bin/printf 'Unexpected terminal LoadState for %s: %s\n' \
            "$upstream_service" "$load" >&2
        exit 1
        ;;
esac

/usr/bin/python3 - "$upstream_root" "$plan_file_sha256" "$preflight_file_sha256" \
    "$repair_source" "$repair_source_sha256" "$receipt_set_sha256" \
    "$job_checksum_set_sha256" <<'PY'
import csv
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
plan_file_sha256 = sys.argv[2]
preflight_file_sha256 = sys.argv[3]
repair_source = Path(sys.argv[4])
repair_source_sha256 = sys.argv[5]
receipt_set_sha256 = sys.argv[6]
job_checksum_set_sha256 = sys.argv[7]
campaign_id = "CTRL-OFDM-BP-CE-001-X12P5-001"
continuation_id = campaign_id + "-R4"
semantic_plan_sha256 = "2e35bc14815e1e6ad26e667ef143e403366cec3cf621e8639bc0cb6122741060"

def need(ok, message):
    if not ok:
        raise SystemExit(message)

def ordinary(name):
    path = root / name
    need(path.is_file() and not path.is_symlink(), f"missing/nonordinary file: {path}")
    return path

def read(name):
    return json.loads(ordinary(name).read_text())

def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

need(sha(ordinary("plan.json")) == plan_file_sha256, "plan file digest mismatch")
need(sha(ordinary("preflight.json")) == preflight_file_sha256,
     "preflight file digest mismatch")
plan = read("plan.json")
need(plan.get("plan_sha256") == semantic_plan_sha256, "semantic plan digest mismatch")

completion = read("completion.json")
validation = read("validation.json")
status = read("status.json")
state = read("state.json")
manifest = read("manifest.json")
recovery = read("terminal-recovery.json")
for label, record in (("completion", completion), ("validation", validation),
                      ("status", status), ("state", state), ("manifest", manifest),
                      ("recovery", recovery)):
    need(record.get("campaign_id") == campaign_id and
         record.get("continuation_id") == continuation_id,
         f"{label} identity mismatch")

need(completion.get("status") == "complete" and completion.get("jobs") == 60,
     "completion status/job count mismatch")
expected_completion = {
    "fresh_contexts": 45073,
    "legacy_predecessor_import_via_r3_contexts": 3760,
    "r3_optimized_import_contexts": 3760,
    "r4_new_contexts": 37553,
    "anchor_contexts": 47,
    "contexts": 45120,
    "frame_rows": 135360,
    "paired_rows": 45120,
    "aggregate_rows": 2880,
}
for field, expected in expected_completion.items():
    need(completion.get(field) == expected, f"completion {field} mismatch")
need(completion.get("common_acquisition_failures") == 5,
     "completion acquisition-failure count mismatch")

counts = validation.get("counts", {})
need(validation.get("status") == "pass" and validation.get("errors") == [],
     "validation did not pass")
for field, expected in {
    "jobs": 60, "fresh_contexts": 45073,
    "legacy_predecessor_import_via_r3_contexts": 3760,
    "r3_optimized_import_contexts": 3760, "r4_new_contexts": 37553,
    "anchor_contexts": 47, "contexts": 45120, "arm_rows": 135360,
    "aggregate_rows": 2880,
}.items():
    need(counts.get(field) == expected, f"validation count {field} mismatch")
need(counts.get("common_acquisition_failures") ==
     completion.get("common_acquisition_failures"),
     "validation acquisition count mismatch")

need(recovery.get("recovery_id") == "TERM-CSV-001" and
     recovery.get("status") == "complete",
     "terminal-recovery identity/status mismatch")
need(recovery.get("classification") ==
     "terminal CSV schema repair; receiver and curve outputs unchanged" and
     recovery.get("scientific_jobs_invoked") == 0 and
     recovery.get("receiver_outputs_modified") is False,
     "terminal-recovery scientific boundary mismatch")
need(recovery.get("plan_file_sha256") == plan_file_sha256 and
     recovery.get("preflight_file_sha256") == preflight_file_sha256 and
     recovery.get("semantic_plan_sha256") == semantic_plan_sha256,
     "terminal-recovery plan boundary mismatch")
need(repair_source.is_file() and not repair_source.is_symlink() and
     sha(repair_source) == repair_source_sha256,
     "repair source digest mismatch")
need(recovery.get("repair_source") == {
         "path": str(repair_source), "sha256": repair_source_sha256,
     }, "terminal-recovery repair-source identity mismatch")
authenticated = recovery.get("authenticated_inputs", {})
need(authenticated.get("controller_receipts") == 60 and
     authenticated.get("controller_receipt_set_sha256") == receipt_set_sha256 and
     authenticated.get("job_checksum_manifests") == 60 and
     authenticated.get("job_checksum_set_sha256") == job_checksum_set_sha256,
     "terminal-recovery authenticated-input set mismatch")
recovery_outputs = recovery.get("terminal_outputs", {})
for field, expected in {
    "jobs": 60, "contexts": 45120, "frame_rows": 135360,
    "paired_rows": 45120, "aggregate_rows": 2880,
    "common_acquisition_failures": 5,
}.items():
    need(recovery_outputs.get(field) == expected,
         f"terminal-recovery output count {field} mismatch")
need(recovery_outputs.get("paired_optional_field") ==
     "historical_standard_matches" and
     recovery_outputs.get("paired_optional_field_rows") == {
         "rows": 45120, "populated": 47, "blank": 45073,
     }, "terminal-recovery optional-field evidence mismatch")
for field in ("frames_sha256", "paired_sha256", "aggregate_sha256"):
    need(recovery_outputs.get(field) == completion.get(field),
         f"terminal-recovery digest mismatch: {field}")

failure_hashes = {
    "state.json": "5a22ee16862d92178a7b5dcbe7d58e2b1b6d6e637ec19d2eba3d4b18ec990fa3",
    "status.json": "7ce15517da75d7e280c1c2e18d902c04170a13314bab99a07cd682314b21b777",
    "validation.json": "a4c9a28a1be3815e46f643d42d7418dd5a3e503dc983f6fd87b0d6ff7755d9aa",
    "frames.csv": "56002488813ec395c3ccedd314231ad44c73821ee6f6b22454c3f28f64d3fddf",
    "paired.csv.tmp": "c94923d91cff0b4b08694ce51bb0de58c1750d2239e9ef131c02985ea2183592",
    "logs/finalize.log": "677c3b31a5075a38d71453c855e0e6fd90d3b4457054ee001294297ea8325754",
}
need(set(recovery.get("failure_evidence", {})) == set(failure_hashes),
     "terminal-recovery failure-evidence set mismatch")
for relative, expected in failure_hashes.items():
    item = recovery["failure_evidence"][relative]
    saved = root / "_terminal_recovery" / "001" / "failure_evidence" / relative
    need(item.get("sha256") == expected and isinstance(item.get("bytes"), int) and
         item["bytes"] > 0 and ordinary(saved.relative_to(root)).stat().st_size == item["bytes"] and
         sha(saved) == expected,
         f"preserved failure evidence mismatch: {relative}")

reference = {
    "id": "TERM-CSV-001",
    "path": "terminal-recovery.json",
    "sha256": sha(ordinary("terminal-recovery.json")),
    "scientific_jobs_invoked": 0,
    "receiver_outputs_modified": False,
}
for label, record in (("completion", completion), ("validation", validation),
                      ("manifest", manifest), ("status", status), ("state", state)):
    need(record.get("terminal_recovery") == reference,
         f"{label} terminal-recovery reference mismatch")
need(completion.get("scientific_jobs_invoked") == 0 and
     completion.get("receiver_outputs_modified") is False,
     "completion scientific boundary mismatch")

need(status.get("status") == "complete" and status.get("errors") == [] and
     status.get("terminal_outputs_ready") is True,
     "terminal status is not complete")
jobs = status.get("jobs", {})
need(jobs.get("authenticated") == 60 and jobs.get("receipts_present") == 60 and
     jobs.get("expected") == 60 and
     jobs.get("legacy_predecessor_import_via_r3") == 5 and
     jobs.get("r3_optimized_import") == 5 and jobs.get("r4_new") == 50,
     "terminal job provenance mismatch")
contexts = status.get("contexts", {})
need(contexts.get("fresh_authenticated") == 45073 and
     contexts.get("anchor_authenticated") == 47 and
     contexts.get("legacy_predecessor_import_via_r3_authenticated") == 3760 and
     contexts.get("r3_optimized_import_authenticated") == 3760 and
     contexts.get("r4_new_authenticated") == 37553 and
     contexts.get("logical_authenticated") == 45120 and
     contexts.get("common_acquisition_failures") ==
         completion.get("common_acquisition_failures"),
     "terminal context provenance mismatch")
need(status.get("cells", {}).get("authenticated") == 960 and
     status.get("cells", {}).get("expected") == 960 and
     status.get("cells", {}).get("pending") == [],
     "terminal cell coverage mismatch")
need(status.get("controller", {}).get("status") == "complete" and
     status.get("controller", {}).get("completed_jobs") == 60,
     "terminal controller record mismatch")

need(state.get("status") == "complete" and
     state.get("plan_sha256") == semantic_plan_sha256,
     "state status/plan mismatch")
need(state.get("jobs", {}).get("complete") == 60 and
     state.get("jobs", {}).get("pending") == 0 and
     state.get("jobs", {}).get("current") is None and
     state.get("contexts", {}).get("logical_complete") == 45120,
     "state coverage mismatch")
job_ids = state.get("completed_job_ids", [])
need(len(job_ids) == 60 and len(set(job_ids)) == 60,
     "completed job set malformed")

for name, field in (("manifest.json", "manifest_sha256"),
                    ("frames.csv", "frames_sha256"),
                    ("paired.csv", "paired_sha256"),
                    ("aggregate.csv", "aggregate_sha256")):
    need(sha(ordinary(name)) == completion.get(field), f"terminal digest mismatch: {name}")

import_record = read("imports/r3-completed-jobs.json")
expected_imports = [
    "n1024-p025-red1-h1", "n1024-p025-red1-h2", "n1024-p025-red1-h3",
    "n1024-p025-red2-h1", "n1024-p025-red2-h2", "n1024-p025-red2-h3",
    "n1024-p025-red3-h1", "n1024-p025-red3-h2", "n1024-p025-red3-h3",
    "n1024-p025-red4-h1",
]
need(import_record.get("job_ids") == expected_imports, "R3 import boundary mismatch")
excluded = import_record.get("excluded_partial_job", {})
need(excluded.get("job_id") == "n1024-p025-red4-h2" and
     excluded.get("controller_receipt_present") is False and
     excluded.get("imported") is False,
     "R3 partial-job exclusion mismatch")

with ordinary("frames.csv").open(newline="", encoding="utf-8") as stream:
    frame_rows = [row for row in csv.DictReader(stream)
                  if row["pilot_id"] == "p025" and row["capture"] == "4" and
                  row["hydrophone"] == "2" and float(row["snr_db"]) == 0.0 and
                  row["frame"] == "35"]
need(len(frame_rows) == 3 and {row["receiver"] for row in frame_rows} ==
     {"standard", "standard_bp32", "ofdm_bp_feedback"},
     "frame35 acquisition-failure arm set mismatch")
for row in frame_rows:
    need(row["provenance"] == "r4_new" and row["acquired"] == "false" and
         row["evaluated"] == "false" and row["status"] == "acquisition_failed" and
         row["decoded_bits"] == "0" and row["bit_errors"] == "" and
         row["frame_success"] == "false" and row["corrected_sha256"] == "" and
         row["receiver_trace"] == "" and row["receiver_trace_sha256"] == "",
         "frame35 acquisition-failure row mismatch")

with ordinary("paired.csv").open(newline="", encoding="utf-8") as stream:
    reader = csv.DictReader(stream)
    need(reader.fieldnames is not None and
         reader.fieldnames.count("historical_standard_matches") == 1,
         "paired optional field missing or duplicated")
    all_paired_rows = list(reader)
paired_rows = [row for row in all_paired_rows
               if row["pilot_id"] == "p025" and row["capture"] == "4" and
               row["hydrophone"] == "2" and float(row["snr_db"]) == 0.0 and
               row["frame"] == "35"]
need(len(paired_rows) == 1, "frame35 paired-row count mismatch")
pair = paired_rows[0]
for field in ("standard_decoder_calls", "standard_decoder_iterations",
              "standard_bp32_decoder_calls", "standard_bp32_decoder_iterations",
              "feedback_decoder_calls", "feedback_decoder_iterations",
              "feedback_updates_executed", "feedback_active_updates"):
    need(pair[field] == "0", f"frame35 receiver work claimed in {field}")
for field in ("standard_bit_errors", "standard_bp32_bit_errors",
              "ofdm_bp_feedback_bit_errors", "feedback_round0_bit_errors",
              "corrected_sha256"):
    need(pair[field] == "", f"frame35 invented value in {field}")
for field in ("standard_exact", "standard_strict",
              "standard_bp32_exact", "standard_bp32_strict",
              "feedback_round0_exact", "feedback_round0_strict",
              "feedback_raw_exact", "feedback_raw_strict",
              "feedback_guarded_strict", "ofdm_bp_feedback_exact"):
    need(pair[field] == "false", f"frame35 invented success in {field}")

populated = [row for row in all_paired_rows
             if row["historical_standard_matches"] != ""]
need(len(all_paired_rows) == 45120 and len(populated) == 47,
     "paired optional-field population mismatch")
for row in populated:
    need(row["historical_standard_matches"] == "true" and
         row["provenance"] == "anchor_import" and row["pilot_id"] == "p05" and
         row["capture"] == "1" and row["hydrophone"] == "2" and
         float(row["snr_db"]) == 16.0,
         "paired optional field escaped the authenticated anchor")
PY

[[ -f "$speed_launcher" && ! -L "$speed_launcher" && -x "$speed_launcher" ]]
[[ "$(/usr/bin/sha256sum "$speed_launcher" | /usr/bin/cut -d' ' -f1)" == "$speed_launcher_sha256" ]]
/usr/bin/printf 'OFDM R4 terminal authenticated; releasing handoff lock at %s\n' "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --unlock 9
exec 9>&-
exec "$speed_launcher"
