#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "usage: status_range.sh CAMPAIGN_ROOT ORDINAL_START ORDINAL_STOP LABEL" >&2
  exit 64
fi
campaign_root=$(realpath "$1")
ordinal_start=$2
ordinal_stop=$3
partition_label=$4
tool_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
python_bin=${PARTITION_PYTHON_BIN:-/usr/bin/python3.11}
run_root="$campaign_root/partition_runs/$partition_label"
pid=""
[[ -f "$run_root/supervisor.pid" ]] && pid=$(<"$run_root/supervisor.pid")
if [[ "$pid" =~ ^[0-9]+$ && -d "/proc/$pid" ]]; then
  echo "partition supervisor: active (PID $pid)"
else
  echo "partition supervisor: inactive"
fi
export PYTHONNOUSERSITE=1
"$python_bin" -B "$tool_root/partition_guard.py" status "$campaign_root" \
  "$ordinal_start" "$ordinal_stop" "$partition_label" "$tool_root"
