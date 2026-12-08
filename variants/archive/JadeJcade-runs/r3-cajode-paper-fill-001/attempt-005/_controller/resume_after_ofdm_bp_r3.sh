#!/usr/bin/env bash
set -euo pipefail
unset BASH_ENV ENV CDPATH GLOBIGNORE
umask 077

upstream_service=ofdm-bp-feedback-x12p5-opt-r3.service
upstream_root=/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/campaign-n1024-x12-p5-001-r3
speed_launcher=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-paper-fill-speed-s3-005-20261121/scripts/launch_paper_curve_completion_s3.sh
lock_path=/tmp/jadejcade-r3-exclusive.lock
lock_identity=2051:5268617

[[ -f "$lock_path" && ! -L "$lock_path" ]]
[[ "$(/usr/bin/stat -Lc '%d:%i' "$lock_path")" == "$lock_identity" ]]
exec 9<>"$lock_path"
[[ "$(/usr/bin/stat -Lc '%d:%i' /proc/self/fd/9)" == "$lock_identity" ]]
/usr/bin/printf 'Queued behind %s at %s\n' "$upstream_service" "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --exclusive 9
/usr/bin/printf 'Acquired Route-3 handoff lock at %s\n' "$(/usr/bin/date --iso-8601=seconds)"

for _ in $(/usr/bin/seq 1 30); do
    active=$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value 2>/dev/null || true)
    case "$active" in
        active|activating|deactivating|reloading) /usr/bin/sleep 1 ;;
        *) break ;;
    esac
done
load=$(/usr/bin/systemctl --user show "$upstream_service" --property=LoadState --value 2>/dev/null || true)
active=$(/usr/bin/systemctl --user show "$upstream_service" --property=ActiveState --value 2>/dev/null || true)
if [[ "$load" == loaded ]]; then
    [[ "$active" == inactive ]]
    [[ "$(/usr/bin/systemctl --user show "$upstream_service" --property=Result --value)" == success ]]
    [[ "$(/usr/bin/systemctl --user show "$upstream_service" --property=ExecMainStatus --value)" == 0 ]]
else
    [[ "$load" == not-found ]]
fi

/usr/bin/python3 - "$upstream_root" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])

def read(name):
    path = root / name
    if not path.is_file() or path.is_symlink():
        raise SystemExit(f"missing/nonordinary terminal file: {path}")
    return json.loads(path.read_text())

def need(ok, message):
    if not ok:
        raise SystemExit(message)

completion = read("completion.json")
validation = read("validation.json")
status = read("status.json")
state = read("state.json")
campaign_id = "CTRL-OFDM-BP-CE-001-X12P5-001"
continuation_id = campaign_id + "-R3"
for label, record in (("completion", completion), ("validation", validation),
                      ("status", status), ("state", state)):
    need(record.get("campaign_id") == campaign_id and
         record.get("continuation_id") == continuation_id,
         f"{label} identity mismatch")
need(completion.get("status") == "complete" and completion.get("jobs") == 60 and
     completion.get("fresh_contexts") == 45073 and
     completion.get("predecessor_reused_contexts") == 3760 and
     completion.get("r3_new_contexts") == 41313 and
     completion.get("anchor_contexts") == 47 and
     completion.get("contexts") == 45120,
     "completion counts/status mismatch")
need(validation.get("status") == "pass" and validation.get("errors") == [] and
     validation.get("counts", {}).get("jobs") == 60 and
     validation.get("counts", {}).get("contexts") == 45120,
     "validation did not pass")
need(status.get("status") == "complete" and status.get("errors") == [] and
     status.get("terminal_outputs_ready") is True,
     "terminal status is not complete")
need(status.get("jobs", {}).get("authenticated") == 60 and
     status.get("jobs", {}).get("expected") == 60 and
     status.get("cells", {}).get("pending") == [],
     "terminal coverage mismatch")
need(status.get("contexts", {}).get("logical_authenticated") == 45120 and
     status.get("controller", {}).get("status") == "complete" and
     status.get("controller", {}).get("completed_jobs") == 60,
     "terminal controller mismatch")
need(state.get("status") == "complete" and
     state.get("plan_sha256") == "020301c831ef1dcae1f8a2b67710fb6d8bdf0bc2eb5b2e5bd80975834df6babc",
     "state/plan mismatch")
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
    path = root / name
    need(path.is_file() and not path.is_symlink(),
         f"missing/nonordinary aggregate: {name}")
    need(hashlib.sha256(path.read_bytes()).hexdigest() == completion.get(field),
         f"aggregate digest mismatch: {name}")
PY

[[ -x "$speed_launcher" && ! -L "$speed_launcher" ]]
/usr/bin/printf 'OFDM terminal authenticated; releasing handoff lock at %s\n' "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --unlock 9
exec 9>&-
exec "$speed_launcher"
