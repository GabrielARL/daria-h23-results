#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "usage: launch_range.sh CAMPAIGN_ROOT ORDINAL_START ORDINAL_STOP LABEL" >&2
  exit 64
fi

campaign_root=$(realpath "$1")
ordinal_start=$2
ordinal_stop=$3
partition_label=$4
tool_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
run_root="$campaign_root/partition_runs/$partition_label"
generic_root="$campaign_root/frozen/rebecca/runtime/experiments/rebecca_red_curve_001"
project_root="$campaign_root/frozen/environment"
wrapper="$tool_root/run_worker_range.jl"
guard="$tool_root/partition_guard.py"
julia_bin=${PARTITION_JULIA_BIN:-/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia}
python_bin=${PARTITION_PYTHON_BIN:-/usr/bin/python3.11}
lock_dir="$run_root/launch.lock"
supervisor_pid="$run_root/supervisor.pid"
stop_marker="$run_root/stop.requested"
cpus=(0 2)

[[ "$ordinal_start" =~ ^[0-9]+$ && "$ordinal_stop" =~ ^[0-9]+$ ]] || {
  echo "ordinal bounds must be integers" >&2
  exit 64
}
(( ordinal_start >= 1 && ordinal_start <= ordinal_stop && ordinal_stop <= 9024 )) || {
  echo "ordinal bounds must satisfy 1 <= start <= stop <= 9024" >&2
  exit 64
}
[[ "$partition_label" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || {
  echo "invalid partition label: $partition_label" >&2
  exit 64
}
[[ -x "$julia_bin" ]] || { echo "Julia 1.12.6 binary not found: $julia_bin" >&2; exit 69; }
[[ -x "$python_bin" ]] || { echo "Python interpreter not found: $python_bin" >&2; exit 69; }
[[ $($julia_bin --startup-file=no -e 'print(VERSION)') == 1.12.6 ]] || {
  echo "partition requires Julia 1.12.6" >&2
  exit 69
}
for cpu in "${cpus[@]}"; do
  taskset -c "$cpu" true >/dev/null 2>&1 || {
    echo "logical CPU $cpu is not available" >&2
    exit 69
  }
done

export PYTHONNOUSERSITE=1
mkdir -p "$run_root"
"$python_bin" -B "$guard" prepare "$campaign_root" "$ordinal_start" \
  "$ordinal_stop" "$partition_label" "$tool_root"
"$julia_bin" --startup-file=no "$wrapper" --campaign "$campaign_root" \
  --worker-index 1 --ordinal-start "$ordinal_start" --ordinal-stop "$ordinal_stop" \
  --partition-label "$partition_label" --check-only

if [[ -d "$lock_dir" ]]; then
  prior_pid=""
  [[ -f "$lock_dir/pid" ]] && prior_pid=$(<"$lock_dir/pid")
  if [[ "$prior_pid" =~ ^[0-9]+$ && -d "/proc/$prior_pid" ]]; then
    echo "partition is already active as PID $prior_pid" >&2
    exit 73
  fi
  mv -- "$lock_dir" "$run_root/launch.lock.stale.$(date -u +%Y%m%dT%H%M%SZ)"
fi
mkdir "$lock_dir"
printf '%s\n' "$$" > "$lock_dir/pid"
printf '%s\n' "$$" > "$supervisor_pid"
cd "$run_root"
if [[ -e "$stop_marker" ]]; then
  mv -- "$stop_marker" "$run_root/stop.requested.stale.$(date -u +%Y%m%dT%H%M%SZ)"
fi

if [[ ! -f "$run_root/prelaunch-logs.tar.gz" ]]; then
  tar -czf "$run_root/prelaunch-logs.tar.gz" -C "$campaign_root" logs
fi
sha256sum "$tool_root"/run_worker_range.jl "$tool_root"/partition_guard.py \
  "$tool_root"/launch_range.sh "$tool_root"/status_range.sh \
  "$tool_root"/pause_range.sh > "$run_root/tool-sha256.txt"

cleanup() {
  if [[ -f "$supervisor_pid" ]] && [[ $(<"$supervisor_pid") == "$$" ]]; then
    rm -f -- "$supervisor_pid"
  fi
  if [[ -d "$lock_dir" && -f "$lock_dir/pid" ]] && [[ $(<"$lock_dir/pid") == "$$" ]]; then
    rm -f -- "$lock_dir/pid"
    rmdir "$lock_dir" 2>/dev/null || true
  fi
  rm -f -- "$run_root/worker-01.pid" "$run_root/worker-02.pid"
}
trap cleanup EXIT

pause_requested=0
handle_signal() {
  pause_requested=1
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) graceful-pause-requested" > "$stop_marker"
  echo "Graceful pause requested; workers will stop after their current atomic cases." >&2
}
trap handle_signal INT TERM

run_tag=$(date -u +%Y%m%dT%H%M%SZ)
printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) start=$ordinal_start stop=$ordinal_stop pid=$$" \
  >> "$run_root/launch-history.log"

declare -a child_pids=()
for index in 1 2; do
  cpu=${cpus[index-1]}
  worker_log="$run_root/worker-$(printf '%02d' "$index")-$run_tag.log"
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
      MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
      VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
      OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
      taskset -c "$cpu" "$julia_bin" --startup-file=no \
      --project="$project_root" "$wrapper" --campaign "$campaign_root" \
      --worker-index "$index" --ordinal-start "$ordinal_start" \
      --ordinal-stop "$ordinal_stop" --partition-label "$partition_label" \
      >> "$worker_log" 2>&1 &
  child_pids+=("$!")
  printf '%s\n' "$!" > "$run_root/worker-$(printf '%02d' "$index").pid"
  echo "worker $index: PID $!, CPU $cpu, log $worker_log"
done

worker_failure=0
for pid in "${child_pids[@]}"; do
  while true; do
    set +e
    wait "$pid"
    status=$?
    set -e
    if kill -0 "$pid" 2>/dev/null; then
      continue
    fi
    (( status == 0 )) || worker_failure=1
    break
  done
done

[[ -f "$stop_marker" ]] && pause_requested=1
if (( pause_requested )); then
  "$python_bin" -B "$guard" status "$campaign_root" "$ordinal_start" \
    "$ordinal_stop" "$partition_label" "$tool_root" | \
    tee "$run_root/validation-after-pause-$run_tag.log"
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) paused" >> "$run_root/launch-history.log"
  echo "Partition paused at atomic case boundaries."
  exit 130
fi

if (( worker_failure )); then
  "$python_bin" -B "$guard" status "$campaign_root" "$ordinal_start" \
    "$ordinal_stop" "$partition_label" "$tool_root" | \
    tee "$run_root/validation-after-failure-$run_tag.log" || true
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) worker_failure=1" \
    >> "$run_root/launch-history.log"
  exit 1
fi

"$python_bin" -B "$guard" verify "$campaign_root" "$ordinal_start" \
  "$ordinal_stop" "$partition_label" "$tool_root" | \
  tee "$run_root/validation-complete-$run_tag.log"
printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) complete" >> "$run_root/launch-history.log"
echo "ORDINAL PARTITION COMPLETE: $ordinal_start..$ordinal_stop"
