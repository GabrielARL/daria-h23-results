#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: launch_staged_two_worker.sh CAMPAIGN_ROOT" >&2
  exit 64
fi

campaign_root=$(realpath "$1")
campaign_file="$campaign_root/campaign.toml"
script_root="$campaign_root/frozen/runtime/experiments/rebecca_red_curve_001"
project_root="$campaign_root/frozen/environment"
log_root="$campaign_root/logs"
supervisor_pid="$log_root/staged-supervisor.pid"
a2_service="rebecca-red-droot-a2.service"
poll_seconds=30
expected_attempt="R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001"

[[ -f "$campaign_file" ]] || {
  echo "campaign.toml not found under $campaign_root" >&2
  exit 65
}
for command in taskset julia python3 systemctl; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "$command is required" >&2
    exit 69
  }
done
for path in \
    "$script_root/run_worker.jl" \
    "$script_root/validate_campaign.py" \
    "$script_root/aggregate_campaign.py" \
    "$project_root/Project.toml"; do
  [[ -f "$path" ]] || {
    echo "frozen campaign dependency is absent: $path" >&2
    exit 65
  }
done

readarray -t campaign_identity < <(python3 -B - "$campaign_file" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib
with open(sys.argv[1], "rb") as stream:
    campaign = tomllib.load(stream)
print(campaign.get("status", ""))
print(campaign.get("execution", {}).get("workers", -1))
print(campaign.get("decoder", {}).get("attempt_id", ""))
PY
)
[[ ${campaign_identity[0]:-} == "prepared" ]] || {
  echo "campaign is not in prepared state" >&2
  exit 65
}
[[ ${campaign_identity[1]:-} == "2" ]] || {
  echo "staged launcher requires a workers=2 campaign" >&2
  exit 65
}
[[ ${campaign_identity[2]:-} == "$expected_attempt" ]] || {
  echo "campaign decoder attempt is not $expected_attempt" >&2
  exit 65
}

load_state=$(systemctl --user show -p LoadState --value "$a2_service" 2>/dev/null || true)
[[ $load_state == "loaded" ]] || {
  echo "user service $a2_service is not loaded; refusing to infer A2 state" >&2
  exit 69
}
taskset -c 2 true
taskset -c 0 true
mkdir -p "$log_root"

if [[ -f "$supervisor_pid" ]]; then
  old_pid=$(<"$supervisor_pid")
  if [[ $old_pid =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
    echo "staged campaign supervisor is already active as PID $old_pid" >&2
    exit 73
  fi
fi
for index in 01 02; do
  pid_file="$log_root/worker-$index.pid"
  [[ -f "$pid_file" ]] || continue
  old_pid=$(<"$pid_file")
  if [[ $old_pid =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
    echo "worker $index is already active as PID $old_pid" >&2
    exit 73
  fi
done

pid_tmp="$supervisor_pid.tmp.$$"
printf '%s\n' "$$" > "$pid_tmp"
mv "$pid_tmp" "$supervisor_pid"

worker1_pid=""
worker2_pid=""
worker1_waited=0
worker2_waited=0
worker1_status=125
worker2_status=125
STARTED_PID=""

timestamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

history() {
  printf '%s %s\n' "$(timestamp)" "$*" >> "$log_root/staged-launch-history.log"
}

terminate_workers() {
  [[ -z $worker1_pid ]] || kill -TERM "$worker1_pid" 2>/dev/null || true
  [[ -z $worker2_pid ]] || kill -TERM "$worker2_pid" 2>/dev/null || true
}

on_exit() {
  status=$?
  if [[ $status -ne 0 ]]; then
    terminate_workers
  fi
  if [[ -f "$supervisor_pid" ]] && [[ $(<"$supervisor_pid") == "$$" ]]; then
    rm -f "$supervisor_pid"
  fi
}

on_signal() {
  history "supervisor_signal_received pid=$$"
  exit 130
}

trap on_exit EXIT
trap on_signal INT TERM

start_worker() {
  local index=$1
  local cpu=$2
  local padded
  padded=$(printf '%02d' "$index")
  local worker_log="$log_root/worker-$padded.log"
  history "worker_start index=$index cpu=$cpu log=$worker_log"
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
      MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
      VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
      OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
      taskset -c "$cpu" julia --startup-file=no --project="$project_root" \
      "$script_root/run_worker.jl" \
      --campaign "$campaign_root" --worker-index "$index" \
      >> "$worker_log" 2>&1 &
  local pid=$!
  local worker_pid_file="$log_root/worker-$padded.pid"
  local worker_pid_tmp="$worker_pid_file.tmp.$$"
  printf '%s\n' "$pid" > "$worker_pid_tmp"
  mv "$worker_pid_tmp" "$worker_pid_file"
  STARTED_PID=$pid
}

child_running() {
  local pid=$1
  local state
  state=$(ps -o stat= -p "$pid" 2>/dev/null | awk '{print $1}')
  [[ -n $state && $state != Z* ]]
}

wait_worker2_once() {
  [[ $worker2_waited -eq 0 ]] || return 0
  set +e
  wait "$worker2_pid"
  worker2_status=$?
  set -e
  worker2_waited=1
  history "worker_exit index=2 cpu=2 pid=$worker2_pid status=$worker2_status"
  worker2_pid=""
}

history "staged_supervisor_start pid=$$ campaign=$campaign_root workers=2"

# Worker 2 owns the even ordinals and can use the second physical core now.
start_worker 2 2
worker2_pid=$STARTED_PID

# A2 is a user service pinned to CPU 0.  Observe it only: this launcher never
# starts, stops, restarts, kills, or otherwise mutates that service.
while true; do
  a2_state=$(systemctl --user show -p ActiveState --value "$a2_service" 2>/dev/null || true)
  a2_substate=$(systemctl --user show -p SubState --value "$a2_service" 2>/dev/null || true)
  history "a2_observation active_state=${a2_state:-query_failed} sub_state=${a2_substate:-query_failed}"

  if [[ -n $worker2_pid ]] && ! child_running "$worker2_pid"; then
    wait_worker2_once
    if [[ $worker2_status -ne 0 ]]; then
      echo "worker 2 failed before A2 became inactive; worker 1 was not started" >&2
      exit "$worker2_status"
    fi
  fi

  case "$a2_state" in
    inactive)
      break
      ;;
    active|activating|deactivating|reloading)
      sleep "$poll_seconds"
      ;;
    failed)
      echo "$a2_service entered failed state; refusing to use CPU 0" >&2
      exit 75
      ;;
    *)
      echo "cannot authenticate $a2_service state: ${a2_state:-empty}" >&2
      exit 69
      ;;
  esac
done

history "a2_inactive_confirmed starting_worker1_cpu0"
start_worker 1 0
worker1_pid=$STARTED_PID

if [[ $worker2_waited -eq 0 ]]; then
  wait_worker2_once
fi
set +e
wait "$worker1_pid"
worker1_status=$?
set -e
worker1_waited=1
history "worker_exit index=1 cpu=0 pid=$worker1_pid status=$worker1_status"
worker1_pid=""

worker_failure=0
[[ $worker1_status -eq 0 && $worker2_status -eq 0 ]] || worker_failure=1

# Both worker processes are terminal before campaign validation or aggregation.
set +e
python3 -B "$script_root/validate_campaign.py" "$campaign_root" --require-complete \
  > "$log_root/validation-after-workers.log" 2>&1
validation_status=$?
python3 -B "$script_root/aggregate_campaign.py" "$campaign_root" \
  > "$log_root/aggregation-after-workers.log" 2>&1
aggregation_status=$?
set -e
[[ $validation_status -eq 0 && $aggregation_status -eq 0 ]] || worker_failure=1

history "staged_supervisor_finish worker1_status=$worker1_status worker2_status=$worker2_status validation_status=$validation_status aggregation_status=$aggregation_status failure=$worker_failure"
exit "$worker_failure"
