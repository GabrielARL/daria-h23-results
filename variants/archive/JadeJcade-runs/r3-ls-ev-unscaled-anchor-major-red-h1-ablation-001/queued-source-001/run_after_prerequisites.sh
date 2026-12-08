#!/usr/bin/env bash
# Run the exact expected-energy plus unscaled-anchor H1 ablation after the
# authenticated full-objective baseline releases the shared Route-3 lock.
set -euo pipefail
umask 027

readonly queue_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly run_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-ev-unscaled-anchor-major-red-h1-ablation-001
readonly execution="$run_root/execution-001"
readonly baseline=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign-exec-002
readonly scaffold=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
readonly candidate="$queue_root/work/daria-minimal-search-20261201/exact_ev_unscaled_anchor/least_squares_ev_unscaled_anchor_majorized_parity_admm.jl"
readonly candidate_sha=d8a1af8b1fbcb2e7a737b8e221af841c11cd3bd58a49445b96ae478d3023b755
readonly attempt_id=R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001
readonly julia=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
readonly python=/usr/bin/python3.11
readonly route_lock=/tmp/jadejcade-r3-exclusive.lock
readonly anchor="$execution/anchor"
readonly anchor_score="$execution/anchor-score.json"
readonly campaign="$execution/campaign-exec-001"
readonly full_score="$execution/full-score.json"
readonly terminal_receipt="$execution/completion.json"

mkdir -p "$execution"
exec 8>"$run_root/dedicated-run.lock"
if ! flock -n 8; then
  echo "another dedicated-run wrapper already owns $run_root/dedicated-run.lock"
  exit 75
fi
exec > >(tee -a "$run_root/dedicated-run.log") 2>&1
echo "dedicated exact H1 wrapper invoked at $(date --iso-8601=seconds)"

"$python" -B "$queue_root/verify_queue.py" --root "$queue_root"
if [[ "$(sha256sum "$candidate" | cut -d ' ' -f 1)" != "$candidate_sha" ]]; then
  echo "candidate source changed after queue authentication"
  exit 74
fi

readonly -a thread_env=(
  JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
  FFTW_NUM_THREADS=1 MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1
  GOTO_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1
  OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE
)
readonly -a candidate_config=(
  --config lambda=4
  --config rho=3
  --config beta=0
  --config expected_variance_weight=1
  --config temporal_weight=0
  --config frequency_weight=0
  --config noise_subtraction=0
)

write_terminal_receipt() {
  local status=$1
  local score=$2
  "$python" -B - "$terminal_receipt" "$status" "$score" \
      "$queue_root/queue-manifest.json" "$candidate_sha" "$campaign" <<'PY'
from datetime import datetime, timezone
import hashlib, json, os, pathlib, sys, tempfile

out, status, score_name, queue_name, candidate_sha, campaign_name = sys.argv[1:]
out = pathlib.Path(out)
score = pathlib.Path(score_name)
queue = pathlib.Path(queue_name)
campaign = pathlib.Path(campaign_name)

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

record = {
    "schema_version": 1,
    "status": status,
    "attempt_id": "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001",
    "candidate_source_sha256": candidate_sha,
    "queue_manifest_sha256": digest(queue),
    "score_path": str(score),
    "score_sha256": digest(score),
    "finished_utc": datetime.now(timezone.utc).isoformat(),
}
completion = campaign / "aggregation" / "final" / "completion.json"
if completion.is_file():
    record["campaign_completion_path"] = str(completion)
    record["campaign_completion_sha256"] = digest(completion)
if out.exists():
    prior = json.loads(out.read_text(encoding="utf-8"))
    for key in (
        "status", "attempt_id", "candidate_source_sha256",
        "queue_manifest_sha256", "score_path", "score_sha256",
        "campaign_completion_path", "campaign_completion_sha256",
    ):
        if prior.get(key) != record.get(key):
            raise SystemExit(f"existing terminal receipt differs at {key}")
    raise SystemExit(0)
out.parent.mkdir(parents=True, exist_ok=True)
fd, temporary_name = tempfile.mkstemp(prefix=out.name + ".staging-", dir=out.parent)
temporary = pathlib.Path(temporary_name)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(record, handle, indent=2, sort_keys=True)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, out)
    directory = os.open(out.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)
finally:
    if temporary.exists():
        temporary.unlink()
PY
}

# The baseline writes final aggregation before releasing its global lock.  A
# blocking acquisition therefore serializes the exact run behind all baseline
# computation and aggregation, even if the path unit fires immediately.
exec 9>"$route_lock"
flock 9
echo "exclusive Route-3 lock acquired at $(date --iso-8601=seconds)"

readonly baseline_completion="$baseline/aggregation/final/completion.json"
readonly baseline_status="$baseline/controller/status.json"
readonly baseline_check="$execution/baseline-check.json"
"$python" -B - "$baseline_completion" "$baseline_status" <<'PY'
import hashlib, json, pathlib, sys
completion_path, status_path = map(pathlib.Path, sys.argv[1:])
completion = json.loads(completion_path.read_text(encoding="utf-8"))
status = json.loads(status_path.read_text(encoding="utf-8"))
if completion.get("status") not in ("complete_passed", "complete_failed"):
    raise SystemExit("baseline aggregation is not terminal")
if status.get("state") not in ("complete_passed", "complete_failed"):
    raise SystemExit("baseline controller is not terminal")
if status.get("completed_cases") != 9024 or status.get("completed_chunks") != 48:
    raise SystemExit("baseline controller population is incomplete")
root = completion_path.parent
for name in ("summary.json", "frames.csv", "cells.csv", "diagnostics.json"):
    actual = hashlib.sha256((root / name).read_bytes()).hexdigest()
    if completion.get("artifact_sha256", {}).get(name) != actual:
        raise SystemExit(f"baseline aggregation hash differs: {name}")
PY
"$python" -B "$baseline/source-snapshot/campaign_controller.py" \
  check --campaign "$baseline" > "$baseline_check"
"$python" -B - "$baseline_check" <<'PY'
import json, pathlib, sys
record = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if record.get("valid_atomic_cases") != 9024 or record.get("finished_chunks") != 48:
    raise SystemExit("baseline controller check is incomplete")
if record.get("invalid_cases") or record.get("invalid_chunk_receipts"):
    raise SystemExit("baseline controller check found invalid evidence")
PY
echo "baseline terminal population and aggregation authenticated"

if [[ ! -f "$anchor/completion.toml" ]]; then
  if [[ -e "$anchor" ]]; then
    echo "refusing to replace nonterminal anchor output: $anchor"
    exit 75
  fi
  echo "starting the two-repeat integrity anchor"
  set +e
  env "${thread_env[@]}" \
    "$julia" --startup-file=no --history-file=no \
    --project="$scaffold/frozen/environment" \
    "$queue_root/harness/run_profile.jl" \
    --campaign "$scaffold" \
    --candidate-source "$candidate" \
    --source-sha256 "$candidate_sha" \
    --attempt-id "$attempt_id" \
    "${candidate_config[@]}" \
    --cases "$queue_root/anchor-cases.toml" \
    --profile dedicated_anchor \
    --out "$anchor" \
    > "$execution/anchor.log" 2>&1
  anchor_run_code=$?
  set -e
  if [[ $anchor_run_code -ne 0 && $anchor_run_code -ne 2 ]]; then
    echo "anchor infrastructure failed with exit $anchor_run_code"
    exit "$anchor_run_code"
  fi
  [[ -f "$anchor/completion.toml" ]] || {
    echo "anchor returned without a terminal completion"
    exit 76
  }
else
  echo "reusing terminal anchor output"
fi

anchor_score_code=0
if [[ ! -f "$anchor_score" ]]; then
  set +e
  "$python" -B "$queue_root/score_anchor.py" \
    --profile "$anchor" \
    --baseline-campaign "$baseline" \
    --candidate-sha256 "$candidate_sha" \
    --queue-manifest "$queue_root/queue-manifest.json" \
    --out "$anchor_score"
  anchor_score_code=$?
  set -e
else
  set +e
  "$python" -B - "$anchor_score" "$anchor/completion.toml" "$candidate_sha" <<'PY'
import hashlib, json, pathlib, sys
score_path, completion_path = map(pathlib.Path, sys.argv[1:3])
candidate_sha = sys.argv[3]
score = json.loads(score_path.read_text(encoding="utf-8"))
completion_sha = hashlib.sha256(completion_path.read_bytes()).hexdigest()
required = {
    "attempt_id": "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001",
    "profile": "dedicated_anchor",
    "candidate_source_sha256": candidate_sha,
    "profile_completion_sha256": completion_sha,
}
if any(score.get(key) != value for key, value in required.items()):
    raise SystemExit("existing anchor score identity differs")
if not isinstance(score.get("passed"), bool):
    raise SystemExit("existing anchor score is nonterminal")
raise SystemExit(0 if score["passed"] else 2)
PY
  anchor_score_code=$?
  set -e
fi
if [[ $anchor_score_code -eq 2 ]]; then
  echo "integrity anchor failed; full campaign will not launch"
  write_terminal_receipt complete_anchor_failed "$anchor_score"
  exit 0
elif [[ $anchor_score_code -ne 0 ]]; then
  echo "anchor scoring failed with exit $anchor_score_code"
  exit "$anchor_score_code"
fi
echo "two-repeat integrity anchor passed; payload errors are diagnostic only"

if [[ ! -f "$campaign/campaign.toml" ]]; then
  if [[ -e "$campaign" ]]; then
    echo "refusing to replace incomplete campaign preparation: $campaign"
    exit 75
  fi
  "$python" -B "$queue_root/prepare_full_campaign.py" \
    --baseline-campaign "$baseline" \
    --anchor-root "$anchor" \
    --anchor-score "$anchor_score" \
    --queue-root "$queue_root" \
    --candidate "$candidate" \
    --candidate-sha256 "$candidate_sha" \
    --out "$campaign"
fi

# The controller owns the same global lock for all 9,024 cases.  Release the
# wrapper's lock immediately before invoking it so it can acquire that lock.
flock -u 9
exec 9>&-

readonly campaign_completion="$campaign/aggregation/final/completion.json"
if [[ ! -f "$campaign_completion" ]]; then
  controller_mode=run
  # plan.json is the controller's authoritative indication that campaign
  # preparation has completed.  status.json may not exist if a process is
  # interrupted between writing the plan and its first status update.
  if [[ -f "$campaign/controller/plan.json" ]]; then
    if [[ -f "$campaign/control/STOP.json" ]]; then
      echo "dedicated campaign has an explicit STOP request; leaving it resumable"
      exit 0
    fi
    controller_mode=resume
  fi
  echo "starting full 9,024-case campaign in $controller_mode mode"
  set +e
  "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
    "$controller_mode" --campaign "$campaign"
  controller_code=$?
  set -e
  if [[ $controller_code -ne 0 && $controller_code -ne 2 ]]; then
    echo "full campaign controller stopped with exit $controller_code"
    exit "$controller_code"
  fi
fi

full_score_code=0
if [[ ! -f "$full_score" ]]; then
  set +e
  "$python" -B "$queue_root/score_full_campaign.py" \
    --candidate-campaign "$campaign" \
    --baseline-campaign "$baseline" \
    --candidate-sha256 "$candidate_sha" \
    --out "$full_score"
  full_score_code=$?
  set -e
else
  set +e
  "$python" -B - "$full_score" "$campaign_completion" "$candidate_sha" <<'PY'
import hashlib, json, pathlib, sys
score_path, completion_path = map(pathlib.Path, sys.argv[1:3])
candidate_sha = sys.argv[3]
score = json.loads(score_path.read_text(encoding="utf-8"))
completion_sha = hashlib.sha256(completion_path.read_bytes()).hexdigest()
required = {
    "attempt_id": "R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001",
    "candidate_source_sha256": candidate_sha,
    "candidate_completion_sha256": completion_sha,
    "paired_cases": 9024,
    "paired_cells": 192,
}
if any(score.get(key) != value for key, value in required.items()):
    raise SystemExit("existing full score identity differs")
if not isinstance(score.get("passed"), bool):
    raise SystemExit("existing full score is nonterminal")
raise SystemExit(0 if score["passed"] else 2)
PY
  full_score_code=$?
  set -e
fi
if [[ $full_score_code -eq 0 ]]; then
  echo "dedicated objective passed the aggregate five-percent gate"
  write_terminal_receipt complete_passed "$full_score"
elif [[ $full_score_code -eq 2 ]]; then
  echo "dedicated objective completed but failed the aggregate five-percent gate"
  write_terminal_receipt complete_rejected "$full_score"
else
  echo "full scoring failed with exit $full_score_code"
  exit "$full_score_code"
fi

exit 0
