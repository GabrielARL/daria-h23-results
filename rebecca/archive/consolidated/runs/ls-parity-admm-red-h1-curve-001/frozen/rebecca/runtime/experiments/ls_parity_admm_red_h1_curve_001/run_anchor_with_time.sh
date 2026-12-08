#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "usage: $0 OUTPUT" >&2
    exit 2
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
output=$(readlink -m -- "$1")
output_parent=$(dirname -- "$output")

campaign=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
ls_source=/home/gabiel/Documents/GitHub/CAJODE-worktrees/ls-anchor-admm-20261130/src/least_squares_parity_admm.jl
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
project="$campaign/frozen/environment"

[ -d "$output_parent" ] || {
    echo "output parent does not exist: $output_parent" >&2
    exit 2
}
[ ! -e "$output" ] || {
    echo "refusing to replace existing output: $output" >&2
    exit 2
}
[ -x /usr/bin/time ] || {
    echo "missing /usr/bin/time" >&2
    exit 2
}
[ -x "$julia_bin" ] || {
    echo "missing pinned Julia: $julia_bin" >&2
    exit 2
}

body="$output.timed-body-$$"
time_log="$output.gnu-time-v-$$.txt"
[ ! -e "$body" ] || {
    echo "timed body path already exists: $body" >&2
    exit 2
}
[ ! -e "$time_log" ] || {
    echo "GNU time staging path already exists: $time_log" >&2
    exit 2
}

anchor_status=0
env LC_ALL=C \
    JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
    VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
    OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
    taskset -c 0 /usr/bin/time -v -o "$time_log" \
    "$julia_bin" --startup-file=no --project="$project" \
    "$script_dir/run_anchor.jl" \
    --campaign "$campaign" --ls-source "$ls_source" --out "$body" \
    --time-limit 60 || anchor_status=$?

if [ "$anchor_status" -ne 0 ]; then
    echo "timed anchor failed with status $anchor_status" >&2
    echo "retained GNU time output: $time_log" >&2
    [ ! -e "$body" ] || echo "retained anchor body: $body" >&2
    exit "$anchor_status"
fi

env LC_ALL=C \
    JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
    VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
    OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
    taskset -c 0 \
    "$julia_bin" --startup-file=no --project="$project" \
    "$script_dir/run_anchor.jl" \
    --finalize-timed-anchor "$body" --time-v "$time_log" --out "$output"

rm -f -- "$time_log"
