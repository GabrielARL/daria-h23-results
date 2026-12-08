#!/usr/bin/env bash
set -euo pipefail

profile=${1:?anchor or screen5 required}
case "$profile" in anchor|screen5) ;; *) exit 64;; esac
trial_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-major-red-h1-001/execution-001
search_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
source_path="$search_root/frequency_pilot_temporal/frequency_pilot_temporal_parity_admm.jl"
source_sha256=8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314
attempt_id=R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-MAJOR-RED-H1-001
[[ "$source_sha256" =~ ^[a-f0-9]{64}$ ]]
test "$(sha256sum "$source_path" | cut -d ' ' -f 1)" = "$source_sha256"

if [[ "$profile" == screen5 ]]; then
  /usr/bin/python3.11 - "$search_root" "$trial_root" "$source_path" "$source_sha256" "$attempt_id" <<'PY'
import sys
from pathlib import Path
search, trial, source = map(Path, sys.argv[1:4])
sys.path.insert(0, str(search / "harness"))
from prepare_campaign import verify_anchor
snapshot = search / "frequency_pilot_temporal" / "harness-snapshot"
print(verify_anchor(
    trial / "anchor", source.resolve(), sys.argv[4], sys.argv[5],
    {"lambda": 4.0, "beta": 0.8, "expected_variance_weight": 1.0,
     "rho": 3.0, "temporal_weight": 1.0, "delta": 0.926,
     "frequency_weight": 0.2},
    snapshot / "receiver_adapter.jl", snapshot / "cases.toml",
    snapshot / "run_profile.jl", 50, 1e-8, 50, 1e-10))
PY
fi

test ! -e "$trial_root/$profile"
test ! -e "$trial_root/$profile.log"
mkdir -p "$trial_root"
exec flock -n /tmp/jadejcade-r3-exclusive.lock \
  /usr/bin/time -v -o "$trial_root/$profile-time.txt" \
  env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  FFTW_NUM_THREADS=1 MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 \
  GOTO_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 \
  OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
  "$julia_bin" --startup-file=no --history-file=no \
  --project="$replay_root/frozen/environment" \
  "$search_root/frequency_pilot_temporal/harness-snapshot/run_profile.jl" \
  --campaign "$replay_root" \
  --candidate-source "$source_path" \
  --source-sha256 "$source_sha256" \
  --attempt-id "$attempt_id" \
  --config lambda=4 --config beta=0.8 --config expected_variance_weight=1 \
  --config rho=3 --config temporal_weight=1 --config delta=0.926 \
  --config frequency_weight=0.2 \
  --profile "$profile" --out "$trial_root/$profile" \
  > "$trial_root/$profile.log" 2>&1
