#!/usr/bin/env bash
set -euo pipefail

profile=${1:?anchor or screen5 required}
case "$profile" in anchor|screen5) ;; *) exit 64;; esac
trial_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-ev-pilot-temporal-major-red-h1-001/execution-001
search_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia

test ! -e "$trial_root/$profile"
test ! -e "$trial_root/$profile.log"
mkdir -p "$trial_root"
exec flock -n /tmp/jadejcade-r3-exclusive.lock \
  /usr/bin/time -v -o "$trial_root/$profile-time.txt" \
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  "$julia_bin" --startup-file=no --history-file=no \
  --project="$replay_root/frozen/environment" \
  "$search_root/pilot_temporal/harness-snapshot/run_profile.jl" \
  --campaign "$replay_root" \
  --candidate-source "$search_root/pilot_temporal/least_squares_pilot_temporal_parity_admm.jl" \
  --source-sha256 d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8 \
  --attempt-id R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001 \
  --config lambda=4 --config beta=0.8 --config expected_variance_weight=1 \
  --config rho=3 --config temporal_weight=1 \
  --profile "$profile" --out "$trial_root/$profile" \
  > "$trial_root/$profile.log" 2>&1
