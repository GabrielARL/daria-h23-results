# Least-squares parity-ADMM Red/H1 campaign package

This package reproduces the Figure-13 H1 population with the registered
least-squares objective. It uses the same 9,024 physical cases, exact replay
reconstruction, and generic atomic validation/aggregation infrastructure as
the frozen fast-full campaign. Every case must match the payload,
transmitted, replayed, noise, received, and corrected-waveform hashes before
the receiver is called.

The receiver applies the exact frozen DARIA hard channel-LLR initialization,
then performs 50 full updates with `lambda=4`, `rho=3`, and accepted-word
early stopping disabled. The solver has no deadline callback, so the
60-second limit is audited after return. BER is not an anchor or preflight
gate, and this attempt does not authorize parameter retuning.

## 1. Local harness tests

From this directory:

```sh
base=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
julia_bin=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia

env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
    VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
    OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
    "$julia_bin" --startup-file=no --project="$base/frozen/environment" \
    test_harness.jl
```

## 2. Fresh authenticated anchor

The earlier anchor output predates the final adapter hash and cannot authorize
preflight. Run the measured wrapper to create a new output directory:

```sh
anchor=$PWD/results/p05-red1-h1-30db-f23-double-provenance-002
./run_anchor_with_time.sh "$anchor"
```

The wrapper pins Julia 1.12.6 and CPU 0, runs two fresh solves, persists the
full hard word for each repeat, independently recomputes its syndrome,
fixed-coordinate check, and CRC, and stores the complete `/usr/bin/time -v`
output with its hash and maximum RSS. The warmed Julia call must take at most
60 seconds and allocate at most 6 GiB; the process maximum RSS must also be at
most 6 GiB.

## 3. Prepare the immutable 9,024-case campaign

The campaign root must not already exist. The command below reuses the exact
frozen DARIA/environment evidence from the accepted H1 campaign while copying
the live package and pinned least-squares source into a new read-only source
tree.

```sh
campaign=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/ls-parity-admm-red-h1-curve-001
runtime=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runtime
sonique=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004
data=/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data
ls_source=/home/gabiel/Documents/GitHub/CAJODE-worktrees/ls-anchor-admm-20261130/src/least_squares_parity_admm.jl

env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
    VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
    OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
    "$julia_bin" --startup-file=no --project="$base/frozen/environment" \
    prepare_campaign.jl \
    --out "$campaign" \
    --runtime "$runtime" \
    --sonique "$sonique" \
    --environment "$base/frozen/environment" \
    --daria "$base/frozen/daria" \
    --ls-source "$ls_source" \
    --data "$data" \
    --reference-index "$base/frozen/evidence/reference_index.csv" \
    --reference-receipt "$base/frozen/evidence/reference_receipt.toml" \
    --anchor-receipt "$anchor/receipt.toml" \
    --workers 2 --time-limit 60
```

Preparation authenticates the fresh anchor and freezes both its receipt and
its GNU-time resource artifact. It runs no receiver case.

## 4. Run the three-layout preflight

This is the next reviewable execution step. It performs two fresh calls for
each of `p025`, `p05`, and `p15` at Red 1, hydrophone 1, 30 dB, frame 23.

```sh
env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1 GOTO_NUM_THREADS=1 \
    VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1 FFTW_NUM_THREADS=1 \
    OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE \
    taskset -c 0 "$julia_bin" --startup-file=no \
    --project="$campaign/frozen/environment" \
    "$campaign/frozen/rebecca/runtime/experiments/ls_parity_admm_red_h1_curve_001/run_preflight.jl" \
    --campaign "$campaign" --out "$campaign/preflight"

python3 -B \
    "$campaign/frozen/rebecca/runtime/experiments/rebecca_red_curve_001/validate_campaign.py" \
    "$campaign"
```

The preflight receipt is launch-eligible only when all six calls match their
authenticated inputs, complete all 50 updates, agree deterministically, pass
the mechanism audit, and satisfy the warmed time/allocation gates. It never
scores BER.

## 5. Full campaign command (do not run before review)

The frozen launcher hard-codes two single-thread workers on CPUs 0 and 2. It
resumes valid atomic cases, then invokes the generic complete validator and
aggregator.

```sh
nohup bash \
  "$campaign/frozen/rebecca/runtime/experiments/ls_parity_admm_red_h1_curve_001/launch_detached.sh" \
  "$campaign" > "$campaign/logs/supervisor.log" 2>&1 &
```

No full-campaign worker is launched by preparation, testing, or preflight.
