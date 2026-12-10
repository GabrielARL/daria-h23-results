#!/usr/bin/env bash
set -euo pipefail
export DARIA_PACKAGE_ROOT="${DARIA_PACKAGE_ROOT:-/mnt/c/DARIA_H23}"
export JULIA_DEPOT_PATH="${JULIA_DEPOT_PATH:-/opt/daria-depot:$DARIA_PACKAGE_ROOT/runtime/depot}"
export JULIA_PKG_OFFLINE=true
export JULIA_NUM_THREADS=1
export JULIA_HEAP_SIZE_HINT="${JULIA_HEAP_SIZE_HINT:-1000M}"
export JULIA_PKG_PRECOMPILE_AUTO=0
export MALLOC_ARENA_MAX=2
export OPENBLAS_NUM_THREADS=1
export OMP_NUM_THREADS=1
export FFTW_NUM_THREADS=1
export DARIA_DATA_ROOT="${DARIA_DATA_ROOT:-$DARIA_PACKAGE_ROOT/inputs/data}"
export DARIA_REPO_ROOT="${DARIA_REPO_ROOT:-/mnt/c/DARIA_H23_PUBLISH}"
cd "$(dirname "$0")"
exec "${JULIA_BIN:-$DARIA_PACKAGE_ROOT/runtime/julia-linux/bin/julia}" --startup-file=no --threads=1 --project="${DARIA_JULIA_PROJECT:-$DARIA_PACKAGE_ROOT/app/scaffolds/h2/frozen/environment}" "$@"
