#!/usr/bin/env bash
set -euo pipefail
runner_dir="$(cd -- "$(dirname -- "$0")" && pwd)"
repository_root="$(cd -- "$runner_dir/../.." && pwd)"
if [[ -d /mnt/c/DARIA_H23 ]]; then
    default_package_root=/mnt/c/DARIA_H23
else
    default_package_root="$repository_root/code"
fi
export DARIA_PACKAGE_ROOT="${DARIA_PACKAGE_ROOT:-$default_package_root}"
if [[ -z ${JULIA_DEPOT_PATH:-} && -d "$DARIA_PACKAGE_ROOT/runtime/depot" ]]; then
    export JULIA_DEPOT_PATH="/opt/daria-depot:$DARIA_PACKAGE_ROOT/runtime/depot"
fi
export JULIA_PKG_OFFLINE=true
export JULIA_NUM_THREADS=1
export JULIA_HEAP_SIZE_HINT="${JULIA_HEAP_SIZE_HINT:-1000M}"
export JULIA_PKG_PRECOMPILE_AUTO=0
export MALLOC_ARENA_MAX=2
export OPENBLAS_NUM_THREADS=1
export OMP_NUM_THREADS=1
export FFTW_NUM_THREADS=1
if [[ -z ${DARIA_DATA_ROOT:-} && -d "$DARIA_PACKAGE_ROOT/inputs/data" ]]; then
    export DARIA_DATA_ROOT="$DARIA_PACKAGE_ROOT/inputs/data"
fi
export DARIA_REPO_ROOT="${DARIA_REPO_ROOT:-$repository_root}"
if [[ -n ${JULIA_BIN:-} ]]; then
    runner_julia="$JULIA_BIN"
elif [[ -x "$DARIA_PACKAGE_ROOT/runtime/julia-linux/bin/julia" ]]; then
    runner_julia="$DARIA_PACKAGE_ROOT/runtime/julia-linux/bin/julia"
else
    runner_julia="$(command -v julia)"
fi
if [[ -n ${DARIA_JULIA_PROJECT:-} ]]; then
    runner_project="$DARIA_JULIA_PROJECT"
elif [[ -f "$DARIA_PACKAGE_ROOT/app/scaffolds/h2/frozen/environment/Project.toml" && -d "$DARIA_PACKAGE_ROOT/app/scaffolds/h2/frozen/rebecca/runtime" ]]; then
    runner_project="$DARIA_PACKAGE_ROOT/app/scaffolds/h2/frozen/environment"
else
    runner_project="$runner_dir"
fi
cd "$runner_dir"
exec "$runner_julia" --startup-file=no --threads=1 --project="$runner_project" "$@"
