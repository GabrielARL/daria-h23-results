#!/usr/bin/env bash
set -euo pipefail

repository=/home/gabiel/Documents/GitHub/JunaV2-worktrees/ofdm-bp-feedback-20261123
environment=/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/environment
data_root=/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data
reference=/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-conformance-20261124/anchor-red2-h1-p05-s16-s30
run_root=/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-ici-anchor-20261124
output="$run_root/ctrl-ofdm-bp-ici-001-a1-r1-red2-h1-p05-s16-s30"
test_log="$run_root/ctrl-ofdm-bp-ici-001-a1-r1-implementation-tests.log"
lock=/tmp/jadejcade-r3-exclusive.lock

mkdir -p "$run_root"
exec 9>"$lock"
flock -n 9 || {
  echo "The receiver-experiment lock is held; the ICI anchor did not start." >&2
  exit 75
}

cd "$repository"
julia --startup-file=no --threads=1 --project="$environment" \
  JunaTest/test/runtests.jl ofdm-bp-feedback-ici 2>&1 | tee "$test_log"

julia --startup-file=no --threads=1 --project="$environment" \
  experiments/ofdm_bp_feedback_ici_anchor/run_anchor_job.jl \
  experiments/two_lfm/configs/n1024-p05.toml \
  "$data_root" "$output" "$reference" "$test_log"

python3 -B experiments/ofdm_bp_feedback_ici_anchor/validate_anchor.py \
  "$output" "$reference"
