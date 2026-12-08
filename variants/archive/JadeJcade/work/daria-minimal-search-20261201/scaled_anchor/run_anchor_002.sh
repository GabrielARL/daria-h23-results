#!/usr/bin/env bash
set -euo pipefail

trial_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-beta-ev-scaled-anchor-red-h1-001/execution-002
search_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia

test ! -e "$trial_root/anchor"
test ! -e "$trial_root/anchor.log"
mkdir -p "$trial_root"
exec flock -n /tmp/jadejcade-r3-exclusive.lock \
  /usr/bin/time -v -o "$trial_root/anchor-time.txt" \
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  "$julia_bin" --startup-file=no --history-file=no \
  --project="$replay_root/frozen/environment" \
  "$search_root/scaled_anchor/harness-snapshot-002/run_profile.jl" \
  --campaign "$replay_root" \
  --candidate-source "$search_root/scaled_anchor/least_squares_scaled_anchor_parity_admm.jl" \
  --source-sha256 2ff71fbed2fdb41b92a6035029d9c533cdb5c88b6bbda4672e782ae8f22ec4e7 \
  --attempt-id R3-LS-BETA-EV-SCALED-ANCHOR-RED-H1-001 \
  --config lambda=4 --config beta=0.8 --config expected_variance_weight=1 \
  --config rho=3 --profile anchor --out "$trial_root/anchor" \
  > "$trial_root/anchor.log" 2>&1
