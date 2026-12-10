# DARIA OFDM Julia optimization

This opt-in overlay accelerates the pinned DARIA SPEED-S2 implementation and its shared SPEED-S1 channel solver. It keeps the native fitted OFDM observation map, objective, update order, numerical tolerances, parity projection and stopping rules. It does not edit frozen receiver sources or use the single-carrier FIR geometry.

The changes retain the converted CHOLMOD matrix and solve work buffers, restore concrete factor types before solution/residual loops, reuse symbol and stage-weight buffers, cache the bit quadratic's static reduction map, and share already evaluated objective terms. Sparse matrix values, the AMD permutation, numerical factors, complete states, every trace field and work counters are checked bitwise against the native NamedTuple path. Float64/ComplexF64 arithmetic and native CHOLMOD index types remain in use.

From the repository root:

```sh
python3.11 experiments/single-carrier/prepare_sources.py --repo .
julia --project=experiments/single-carrier --threads=1 experiments/ofdm-julia-speed/daria/test.jl
julia --project=experiments/single-carrier --threads=1 experiments/ofdm-julia-speed/daria/benchmark.jl
```

Use an existing, hash-pinned SPEED-S2 module:

```julia
include("experiments/ofdm-julia-speed/daria/OfdmDariaJuliaSpeed.jl")
optimized = OfdmDariaJuliaSpeed.install!(CAJODE.Implementation)
result = optimized.solve(problem, problem.C0, initial_b;
    plan, config, iterations=50, early_stop_on_accepted=false)
```

For Rebecca fast-full's shared channel calls, use `optimized.wrap_problem(problem)` once per decode and pass that wrapper through its existing solver calls. Each wrapper owns fresh numerical scratch; immutable frame observations and graph topology stay with the caller. The original NamedTuple methods remain available for comparison. Installation verifies the native coordinate, robust, temporal, SPEED-S1 and SPEED-S2 source hashes listed in [provenance.json](provenance.json). Call `install!` during setup; callers that load it inside an already compiled Julia function should enter newly loaded methods through `Base.invokelatest`.

Tests use actual synthetic OFDM layouts with inactive/DC and guard bins, inner and outer pilots, partial FFT parts 1/2, and ICI half-widths 0/1/2. They compare robust finite/infinite delta, exact zero/nonzero weights and coefficients, disappearing/reappearing bit-matrix entries, full update histories and counters, repeated frames, frozen dispatch, cache corruption, inactive-prior rejection, failed factorizations and C-buffer ownership through GC/finalization. They verify the existing inactive-prior behavior: SPEED-S1/S2 reject an inactive coupled prior; this overlay does not reroute that case.

The bounded warmed benchmark uses six alternating fresh solve pairs with full returned states and traces. Immutable plan/configuration, waveform frontend and compilation are excluded. Both cases use delta 0.926, expected-variance weight 1, anchor 4, smoothness 0.2, beta 0.8, rho 3, and 1e-10 KKT/nonincrease tolerances. The N64 case runs 10 complete updates; the N1024, 10,200-bit case runs 5 complete updates. These are computational checks on fixed synthetic observations, separate from recorded-data BER experiments. Timings were measured on a shared host; the receipt includes raw samples and allocation counts.

The final local warmed medians were:

| Fixed workload | Native | Optimized | Ratio | Native / optimized allocations |
| --- | ---: | ---: | ---: | ---: |
| N64, 252 coded bits, 10 updates | 14.83 ms | 9.63 ms | 1.54x | 5.809 / 2.474 MB |
| N1024, 10,200 coded bits, 5 updates | 420.14 ms | 265.48 ms | 1.58x | 188.635 / 89.171 MB |

All 750 correctness assertions passed. The N1024 pair performed five numeric factorizations/solves, one symbolic analysis and five bit-workspace refills in both implementations. Allocation counts fell from 238,053 to 62,554 for that fixed workload.

See [validation](validation/) for executable-test receipts and paired measurements.
