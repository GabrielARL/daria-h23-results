#!/usr/bin/env bash
# Estimator preflight of
# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001:
# no receiver solve, no truth access. See preflight_estimator.jl.
set -euo pipefail

execution=${1:?three-digit execution number required}
[[ "$execution" =~ ^[0-9]{3}$ ]]
trial_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/preflight
search_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201
candidate_root="$search_root/inactive_noise_pilot_temporal"
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
source_sha256=9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2
[[ "$source_sha256" =~ ^[a-f0-9]{64}$ ]]
test "$(sha256sum "$candidate_root/inactive_noise_pilot_temporal_parity_admm.jl" | cut -d ' ' -f 1)" = "$source_sha256"

out="$trial_root/estimator-preflight-$execution"
test ! -e "$out"
test ! -e "$out.log"
mkdir -p "$trial_root"
exec flock -n /tmp/jadejcade-r3-exclusive.lock \
  /usr/bin/time -v -o "$out-time.txt" \
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  FFTW_NUM_THREADS=1 MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 \
  GOTO_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 \
  OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
  "$julia_bin" --startup-file=no --history-file=no \
  --project="$replay_root/frozen/environment" \
  "$candidate_root/preflight_estimator.jl" --out "$out" \
  > "$out.log" 2>&1
