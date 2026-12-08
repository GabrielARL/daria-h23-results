#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: pause_range.sh CAMPAIGN_ROOT LABEL" >&2
  exit 64
fi
campaign_root=$(realpath "$1")
partition_label=$2
run_root="$campaign_root/partition_runs/$partition_label"
pid_file="$run_root/supervisor.pid"
[[ -f "$pid_file" ]] || { echo "No partition supervisor is recorded."; exit 0; }
pid=$(<"$pid_file")
[[ "$pid" =~ ^[0-9]+$ && -d "/proc/$pid" ]] || {
  echo "Recorded partition supervisor is inactive."
  exit 0
}
cwd=$(readlink -f "/proc/$pid/cwd" 2>/dev/null || true)
[[ "$cwd" == "$run_root" ]] || {
  echo "Refusing to signal PID $pid because its working directory is $cwd" >&2
  exit 65
}
echo "Requesting a graceful atomic-boundary pause from PID $pid..."
kill -TERM "$pid"
for _ in $(seq 1 180); do
  [[ ! -d "/proc/$pid" ]] && { echo "Partition paused."; exit 0; }
  sleep 1
done
echo "Supervisor is still waiting for an atomic case; no force signal was sent." >&2
exit 1
