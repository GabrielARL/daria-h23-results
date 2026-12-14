#!/usr/bin/env bash
set -euo pipefail
if (( $# > 1 )); then exit 2; fi
if (( $# == 1 )); then
  case "$1" in --preflight|--verify-only) ;; *) exit 2 ;; esac
fi
exec env JULIA_NUM_THREADS=1 JULIA_NUM_GC_THREADS=1 OPENBLAS_NUM_THREADS=1 FFTW_NUM_THREADS=1 OMP_NUM_THREADS=1 JULIA_PKG_OFFLINE=true JULIA_PKG_PRECOMPILE_AUTO=0 \
  CAJODE_SIM_CANONICAL_RED4_H3_ROOT=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-h3-r05-canonical-tail-6001-8272-20261214-001-provenance-junav2 \
  CAJODE_SIM_SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
  CAJODE_SIM_BASELINE_ROOT=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-h3-r05-canonical-tail-6001-8272-20261214-001-provenance-baseline \
  /usr/bin/flock --nonblock /tmp/jadejcade-r3-exclusive.lock \
  /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no --threads=1 --gcthreads=1 --heap-size-hint=1400M \
  --project=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-paper-fill-001-20261120 \
  /home/gabiel/Documents/GitHub/JadeJcade-runs/daria-h3-r05-canonical-tail-6001-8272-20261214-001-tools/export_canonical_tail.jl \
  /home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-paper-fill-001-20261120 \
  /home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data \
  /home/gabiel/Documents/GitHub/daria-h23-results-s2log-h3-tail-publish/experiments/receiver-compatibility-n1024/requests/h3-r05-canonical-inputs-6000-20261213-001/configs \
  /home/gabiel/Documents/GitHub/daria-h23-results-iris-r12-publish-20261213/experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-6001-8272/canonical-input-request.toml \
  /home/gabiel/Documents/GitHub/JadeJcade-runs/daria-h3-r05-canonical-tail-6001-8272-20261214-001 "$@"
