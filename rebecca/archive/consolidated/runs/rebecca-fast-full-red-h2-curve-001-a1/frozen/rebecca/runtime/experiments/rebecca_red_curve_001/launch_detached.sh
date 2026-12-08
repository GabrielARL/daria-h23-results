#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: launch_detached.sh CAMPAIGN_ROOT CPU0,CPU1,..." >&2
  exit 64
fi

campaign_root=$(realpath "$1")
IFS=',' read -r -a cpus <<< "$2"
script_root="$campaign_root/frozen/runtime/experiments/rebecca_red_curve_001"
project_root="$campaign_root/frozen/environment"
log_root="$campaign_root/logs"
supervisor_pid="$log_root/supervisor.pid"

[[ -f "$campaign_root/campaign.toml" ]] || {
  echo "campaign.toml not found under $campaign_root" >&2
  exit 65
}
[[ -x "$(command -v taskset)" ]] || {
  echo "taskset is required for pinned workers" >&2
  exit 69
}

workers=$(python3 -B - "$campaign_root/campaign.toml" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib
with open(sys.argv[1], "rb") as stream:
    print(tomllib.load(stream)["execution"]["workers"])
PY
)

if [[ ${#cpus[@]} -ne $workers ]]; then
  echo "campaign requires $workers CPUs; received ${#cpus[@]}" >&2
  exit 64
fi

if [[ -f "$supervisor_pid" ]]; then
  old_pid=$(<"$supervisor_pid")
  if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
    echo "campaign supervisor is already active as PID $old_pid" >&2
    exit 73
  fi
fi

mkdir -p "$log_root"
printf '%s\n' "$$" > "$supervisor_pid"
printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) workers=$workers cpus=$2" \
  >> "$log_root/launch-history.log"

declare -a child_pids=()
declare -A seen_cpus=()
terminate_children() {
  for pid in "${child_pids[@]:-}"; do
    kill -TERM "$pid" 2>/dev/null || true
  done
}
trap terminate_children INT TERM

for ((index=1; index<=workers; index++)); do
  cpu=${cpus[index-1]}
  [[ "$cpu" =~ ^[0-9]+$ ]] || {
    echo "invalid logical CPU: $cpu" >&2
    terminate_children
    exit 64
  }
  [[ -z "${seen_cpus[$cpu]+present}" ]] || {
    echo "logical CPU $cpu was assigned more than once" >&2
    terminate_children
    exit 64
  }
  seen_cpus[$cpu]=1
  worker_log="$log_root/worker-$(printf '%02d' "$index").log"
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
      MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
      VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
      OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
      taskset -c "$cpu" julia --startup-file=no --project="$project_root" \
      "$script_root/run_worker.jl" \
      --campaign "$campaign_root" --worker-index "$index" \
      >> "$worker_log" 2>&1 &
  child_pids+=("$!")
  printf '%s\n' "$!" > "$log_root/worker-$(printf '%02d' "$index").pid"
done

worker_failure=0
for pid in "${child_pids[@]}"; do
  wait "$pid" || worker_failure=1
done

python3 -B "$script_root/validate_campaign.py" "$campaign_root" --require-complete \
  > "$log_root/validation-after-workers.log" 2>&1 || worker_failure=1
python3 -B "$script_root/aggregate_campaign.py" "$campaign_root" \
  > "$log_root/aggregation-after-workers.log" 2>&1 || worker_failure=1

printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) worker_failure=$worker_failure" \
  >> "$log_root/launch-history.log"
exit "$worker_failure"

