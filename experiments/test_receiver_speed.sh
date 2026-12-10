#!/usr/bin/env bash
# Run the receiver regression suites sequentially to bound compiler memory.
set -euo pipefail
experiment_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
python_bin="${PYTHON_BIN:-python3.11}"
julia_bin="${JULIA_BIN:-julia}"
export OPENBLAS_NUM_THREADS=1
"$python_bin" "$experiment_root/single-carrier/prepare_sources.py"
"$python_bin" "$experiment_root/single-carrier/prepare_sources.py" --check
"$python_bin" "$experiment_root/receiver-compatibility-n1024/prepare_sources.py"
"$python_bin" "$experiment_root/receiver-compatibility-n1024/prepare_sources.py" --check
"$julia_bin" --startup-file=no --threads=1 --project="$experiment_root/single-carrier" \
    "$experiment_root/single-carrier/test/runtests.jl"
for receiver_test in iris/test.jl iris/test_receiver.jl daria/test.jl; do
    "$julia_bin" --startup-file=no --threads=1 --project="$experiment_root/single-carrier" \
        "$experiment_root/ofdm-julia-speed/$receiver_test"
done
"$julia_bin" --startup-file=no --threads=1 --project="$experiment_root/single-carrier" \
    "$experiment_root/ofdm-julia-speed/rebecca/test.jl" --shared-channel
"$julia_bin" --startup-file=no --threads=1 --project="$experiment_root/single-carrier" \
    "$experiment_root/receiver-compatibility-n1024/test_rebecca_sources.jl"
