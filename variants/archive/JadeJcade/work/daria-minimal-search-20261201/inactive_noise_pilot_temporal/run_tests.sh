#!/usr/bin/env bash
# Implementation tests of
# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001.
# Runs the frozen read-only copy test_..._executionNNN.jl; no replay, no lock.
set -euo pipefail

execution=${1:?three-digit execution number required}
[[ "$execution" =~ ^[0-9]{3}$ ]]
repo=/home/gabiel/Documents/GitHub/JadeJcade
validation=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/validation
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
test_file=work/daria-minimal-search-20261201/inactive_noise_pilot_temporal/test_inactive_noise_pilot_temporal_execution$execution.jl

cd "$repo"
test -f "$test_file"
test ! -w "$test_file"
test ! -e "$validation/test-execution$execution.log"
test ! -e "$validation/test-time-execution$execution.txt"
mkdir -p "$validation"
exec /usr/bin/time -v -o "$validation/test-time-execution$execution.txt" \
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  FFTW_NUM_THREADS=1 MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 \
  GOTO_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 \
  OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
  "$julia_bin" --startup-file=no --history-file=no \
  --project="$replay_root/frozen/environment" "$test_file" \
  > "$validation/test-execution$execution.log" 2>&1
