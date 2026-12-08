#!/usr/bin/env bash
# Full 9,024-case H1 campaign (harness-only re-execution 002) of
# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001.
#   prepare        build the authenticated campaign root from the passed gates
#   run | resume   start the controller detached (it holds the Route-3 lock)
#   status | check | stop   controller queries
set -euo pipefail

action=${1:?prepare, run, resume, status, check or stop required}
attempt_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001
trial_root="$attempt_root/execution-001"
campaign="$trial_root/campaign-exec-002"
candidate_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201/inactive_noise_pilot_temporal
snapshot="$candidate_root/harness-snapshot-002"
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
source_path="$candidate_root/inactive_noise_pilot_temporal_parity_admm.jl"
source_sha256=9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2
attempt_id=R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001
python=/usr/bin/python3.11

case "$action" in
  prepare)
    test "$(sha256sum "$source_path" | cut -d ' ' -f 1)" = "$source_sha256"
    test ! -e "$campaign"
    exec "$python" -B "$snapshot/prepare_campaign.py" \
      --scaffold "$replay_root" \
      --candidate-source "$source_path" \
      --source-sha256 "$source_sha256" \
      --attempt-id "$attempt_id" \
      --anchor "$trial_root/anchor" \
      --screen "$trial_root/screen5" \
      --out "$campaign" \
      --config lambda=4 --config beta=0.8 --config expected_variance_weight=1 \
      --config rho=3 --config temporal_weight=1 --config delta=0.926 \
      --config frequency_weight=0.2 --config noise_subtraction=1
    ;;
  run|resume)
    test -f "$campaign/campaign.toml"
    log="$trial_root/campaign-exec-002-controller.log"
    setsid nohup "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
      "$action" --campaign "$campaign" >> "$log" 2>&1 < /dev/null &
    echo "controller pid $! ($action); log $log"
    ;;
  status|check)
    exec "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
      "$action" --campaign "$campaign"
    ;;
  stop)
    exec "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
      stop --campaign "$campaign" --reason "${2:-operator request}"
    ;;
  *) exit 64;;
esac
