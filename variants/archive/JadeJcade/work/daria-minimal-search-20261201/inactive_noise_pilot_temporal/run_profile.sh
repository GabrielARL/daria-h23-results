#!/usr/bin/env bash
# Anchor or five-case screen of
# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001.
set -euo pipefail

profile=${1:?anchor or screen5 required}
case "$profile" in anchor|screen5) ;; *) exit 64;; esac
attempt_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001
trial_root="$attempt_root/execution-001"
preflight="$attempt_root/preflight/estimator-preflight-001/preflight.toml"
search_root=/home/gabiel/Documents/GitHub/JadeJcade/work/daria-minimal-search-20261201
candidate_root="$search_root/inactive_noise_pilot_temporal"
snapshot="$candidate_root/harness-snapshot"
replay_root=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
source_path="$candidate_root/inactive_noise_pilot_temporal_parity_admm.jl"
source_sha256=9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2
attempt_id=R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001
[[ "$source_sha256" =~ ^[a-f0-9]{64}$ ]]
test "$(sha256sum "$source_path" | cut -d ' ' -f 1)" = "$source_sha256"

# The estimator preflight must have passed on exactly these frozen files.
/usr/bin/python3.11 -B - "$preflight" "$candidate_root" "$source_sha256" <<'PY'
import hashlib, sys, tomllib
from pathlib import Path
record = tomllib.loads(Path(sys.argv[1]).read_text())
root = Path(sys.argv[2])
sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
assert record["status"] == "preflight_passed", record["status"]
assert record["screen_consistency_passed"] is True
expected = {
    "candidate": root / "inactive_noise_pilot_temporal_parity_admm.jl",
    "adapter": root / "harness-snapshot" / "receiver_adapter.jl",
    "runner": root / "harness-snapshot" / "run_profile.jl",
    "cases": root / "harness-snapshot" / "cases.toml",
    "card": root / "EXPERIMENT_CARD.md",
}
for name, path in expected.items():
    assert record["source_sha256"][name] == sha(path), name
assert record["source_sha256"]["candidate"] == sys.argv[3]
print("estimator preflight verified")
PY

if [[ "$profile" == screen5 ]]; then
  /usr/bin/python3.11 -B - "$candidate_root" "$trial_root" "$source_path" "$source_sha256" "$attempt_id" <<'PY'
import sys
from pathlib import Path
candidate_root, trial, source = map(Path, sys.argv[1:4])
snapshot = candidate_root / "harness-snapshot"
sys.path.insert(0, str(snapshot))
from prepare_campaign import verify_anchor
print(verify_anchor(
    trial / "anchor", source.resolve(), sys.argv[4], sys.argv[5],
    {"lambda": 4.0, "beta": 0.8, "expected_variance_weight": 1.0,
     "rho": 3.0, "temporal_weight": 1.0, "delta": 0.926,
     "frequency_weight": 0.2, "noise_subtraction": 1.0},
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
  "$snapshot/run_profile.jl" \
  --campaign "$replay_root" \
  --candidate-source "$source_path" \
  --source-sha256 "$source_sha256" \
  --attempt-id "$attempt_id" \
  --config lambda=4 --config beta=0.8 --config expected_variance_weight=1 \
  --config rho=3 --config temporal_weight=1 --config delta=0.926 \
  --config frequency_weight=0.2 --config noise_subtraction=1 \
  --profile "$profile" --out "$trial_root/$profile" \
  > "$trial_root/$profile.log" 2>&1
