#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: launch_detached.sh CAMPAIGN_ROOT" >&2
  exit 64
fi

campaign_root=$(realpath "$1")
cpus=(0 2)
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
script_root="$campaign_root/frozen/rebecca/runtime/experiments/ls_parity_admm_red_h1_curve_001"
generic_root="$campaign_root/frozen/rebecca/runtime/experiments/rebecca_red_curve_001"
project_root="$campaign_root/frozen/environment"
log_root="$campaign_root/logs"
preflight="$campaign_root/preflight/receipt.toml"
supervisor_pid="$log_root/supervisor.pid"

[[ -f "$campaign_root/campaign.toml" ]] || {
  echo "campaign.toml not found under $campaign_root" >&2
  exit 65
}
[[ -x "$julia_bin" ]] || {
  echo "pinned Julia binary is absent: $julia_bin" >&2
  exit 69
}
[[ -x "$(command -v taskset)" ]] || {
  echo "taskset is required" >&2
  exit 69
}

readarray -t launch_values < <(python3 -B - \
  "$campaign_root/campaign.toml" "$preflight" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

with open(sys.argv[1], "rb") as stream:
    campaign = tomllib.load(stream)
with open(sys.argv[2], "rb") as stream:
    preflight = tomllib.load(stream)
attempt = "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
assert campaign["status"] == "prepared"
assert campaign["attempt_id"] == attempt
assert campaign["population"]["hydrophone"] == 1
assert campaign["population"]["expected_cases"] == 9024
assert campaign["execution"]["workers"] == 2
assert campaign["execution"]["cpu_affinity"] == [0, 2]
assert campaign["decoder"]["time_limit_seconds"] == 60.0
assert preflight["status"] == "passed"
assert preflight["launch_eligible"] is True
assert preflight["campaign_attempt_id"] == attempt
assert preflight["hydrophone"] == 1
assert preflight["three_layouts_authenticated"] is True
assert preflight["all_repeats_completed_50_updates"] is True
assert preflight["warmed_time_and_allocation_gates_passed"] is True
assert preflight["persistent_static_plan_reuse_passed"] is True
assert preflight["fresh_solve_state_per_repeat"] is True
assert preflight["mechanism_audit_passed"] is True
assert preflight["source_unchanged"] is True
assert preflight["truth_scored"] is False
assert preflight["ber_gate"] is False
assert preflight["retuning_authorized"] is False
assert set(preflight["authenticated_layouts"]) == {"p025", "p05", "p15"}
assert preflight["source_lock_sha256"] == campaign["provenance"]["frozen_lock_sha256"]
assert preflight["receiver_source_sha256"] == campaign["decoder"]["source_sha256"]
assert preflight["adapter_source_sha256"] == campaign["provenance"]["adapter_source_sha256"]
assert preflight["least_squares_source_sha256"] == campaign["provenance"]["least_squares_source_sha256"]
print(campaign["execution"]["workers"])
print(campaign["provenance"]["frozen_lock_sha256"])
PY
)
workers=${launch_values[0]}
frozen_lock=${launch_values[1]}

actual_lock=$(sha256sum "$campaign_root/frozen_sha256.csv" | awk '{print $1}')
[[ "$actual_lock" == "$frozen_lock" ]] || {
  echo "frozen source lock changed after preflight" >&2
  exit 65
}
if [[ -f "$supervisor_pid" ]]; then
  old_pid=$(<"$supervisor_pid")
  if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
    echo "campaign supervisor is already active as PID $old_pid" >&2
    exit 73
  fi
fi

mkdir -p "$log_root"
printf '%s\n' "$$" > "$supervisor_pid"
printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) workers=$workers cpus=0,2" \
  >> "$log_root/launch-history.log"

declare -a child_pids=()
terminate_children() {
  for pid in "${child_pids[@]:-}"; do
    kill -TERM "$pid" 2>/dev/null || true
  done
}
trap terminate_children INT TERM

for ((index=1; index<=workers; index++)); do
  cpu=${cpus[index-1]}
  worker_log="$log_root/worker-$(printf '%02d' "$index").log"
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
      MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
      VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
      OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
      taskset -c "$cpu" "$julia_bin" --startup-file=no \
      --project="$project_root" "$script_root/run_worker.jl" \
      --campaign "$campaign_root" --worker-index "$index" \
      >> "$worker_log" 2>&1 &
  child_pids+=("$!")
  printf '%s\n' "$!" > "$log_root/worker-$(printf '%02d' "$index").pid"
done

worker_failure=0
for pid in "${child_pids[@]}"; do
  wait "$pid" || worker_failure=1
done
python3 -B "$generic_root/validate_campaign.py" "$campaign_root" \
  --require-complete > "$log_root/validation-after-workers.log" 2>&1 || \
  worker_failure=1
python3 -B "$generic_root/aggregate_campaign.py" "$campaign_root" \
  > "$log_root/aggregation-after-workers.log" 2>&1 || worker_failure=1
printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) worker_failure=$worker_failure" \
  >> "$log_root/launch-history.log"
exit "$worker_failure"
