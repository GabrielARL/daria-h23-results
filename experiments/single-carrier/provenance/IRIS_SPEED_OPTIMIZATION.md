# IRIS-BP Julia speed optimization

The existing single-carrier IRIS-BP implementation now uses compact prepared
graph arrays, contiguous message loops and less repeated channel-fit work.
The channel model, floating-point precision, feedback information, clipping,
selection rules and iteration budgets are retained.

## Measured complete decodes

The reference is the source saved immediately before this optimization in
`baseline_before_iris_speed/src/`. Its 18 source hashes are recorded in that
directory's `SHA256SUMS`. The benchmark loads both versions into separate
namespaces and prepares each observation from the same received samples.

These are medians of 12 alternating pairs of warmed fresh decodes on Julia
1.12.6, Haswell, with one Julia thread and one BLAS thread. Preparation and
compilation are excluded; complete results, all rounds and all message
snapshots are included. The shared workstation also runs unrelated user
processes, so absolute times vary with host load.

| Decode mode | Before ms | After ms | Speedup | Allocations before → after | Allocated MB before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default stopping | 11.02 | 5.05 | 2.18× | 51,085 → 370 | 7.60 → 4.86 |
| All three refits requested | 148.01 | 103.92 | 1.42× | 51,927 → 1,435 | 18.18 → 17.13 |

The allocation counts decrease by 99.3% and 97.2%; allocated bytes decrease
by 36.0% and 5.8%. These are cumulative heap allocations per fresh decode,
not process resident memory. Both versions retain independent full traces.

The fixed 25 dB frame contains 10,200 coded bits, 2,024 payload bits, five
blocks and three causal taps. Every measured decode recovers the same exact
payload with zero errors and a valid certificate. The received-sample SHA256
is `bd8ac101331502d1490fde178d9406394d00bf01365abf3e87c308311cb6f1de`.

This frame passes the initial BP call. Default stopping therefore performs
one message-passing iteration and no refits. Requesting all three refits
performs four BP calls and four message-passing iterations, all 45 channel
fits and all 360 channel-gradient steps, while selecting the first accepted
round. Each BP call still stops on zero syndrome. Unresolved test words also
exercise all eight iterations per call. These measurements describe this
frame and implementation; they do not establish a BER curve.

## Integer widths and layout

The default prepared graph uses `Int16` for bit indices and `Int32` for edge
indices and offsets. Its 10,200 bit indices fit within signed Int16; its
43,350 edges exceed Int16's positive range. Offsets also need the final
`edge_count + 1` sentinel. Construction checks these bounds before conversion.
Larger graphs select `Int32`/`Int32`, then `Int64`/`Int64` as needed.

The compact flat incidence occupies **331,700 bytes**, compared with
**836,608 bytes** for the same four arrays using Int64 throughout, a 60.4%
decrease. This is additional shared incidence in `FramePlan`; the original
parity plan is retained for the other receiver kernels. Prepared graph storage
is outside the per-decode allocation figures above. Messages remain Float64
and belong to each decode. Channel coefficients remain ComplexF64.

Check and variable updates traverse contiguous arrays instead of constructing
per-check views or following separate variable-edge vectors. Offsets are
converted to native indices at loop entry. A function barrier specializes the
BP sweep for the prepared graph's concrete index types. Edge and accumulation
ordering remain identical to the native implementation, including likelihood
replacement and retained check messages.

## Channel fitting and allocations

Within one channel fit, the diagonal curvature depends on fixed soft-symbol
moments, geometry and regularization weights. It is computed once and reused
by all trial and final objective evaluations. The next fit recomputes it for
its cap and held-out group. Direction storage is cleared once per fit, and
validated geometry loops omit bounds checks.

Likelihood loops specialize the common one-, three- and five-tap cases through
small tuples, with a range fallback for other lengths. Their existing finite,
shape, fold and bit-mapping checks remain in place. Fit buffers and fitting
soft symbols are allocated when a feedback update is first required. Initial
unknown means and uncertainties are filled directly from their known values.

Result construction passes the posterior vector into a typed helper, removing
per-bit dynamic dispatch and redundant initialization/copying. Large arrays
remain owned heap storage. Explicit ordered reductions are retained in the
BP and channel calculations: a generic `mapreduce` rewrite can change the
floating-point summation order. These changes preserve Float64/ComplexF64
arithmetic without fast-math reassociation.

## Verification and reproduction

All **7,347 assertions in 40 groups passed**, including the preceding DARIA,
Rebecca and IRIS checks and 2,881 new assertions. The new checks cover:

- Compact graph order and immutability, three index-width combinations,
  overflow/sentinel boundaries and complete persistent native BP states.
- Signed zeros, subnormals, infinities and NaNs in direct check updates.
- Exact fits, histories, effective soft symbols and every scratch matrix
  across 108 cases, including actual backtracking and reused workspaces.
- Every result, round, fit trace, replacement snapshot, final message and
  solver-state field against the immediate baseline. Cases include one,
  two, three and five taps, low and moderate SNR, full-size default stopping,
  all three refits, and zero refits. Input samples and initial estimates remain
  unchanged.

```bash
julia --startup-file=no --threads=1 --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_iris_speed.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_iris_kernels.jl
```

The last command compares graph widths and the individual BP kernels on fixed
inputs, consuming scalar results and randomizing measurement order. Its
timings exclude graph construction. The complete-decode comparison remains
the reported end-to-end measurement.

Artifacts: `results/iris_speed.toml`, `results/iris_speed_benchmark.log`,
`results/iris_speed_tests.log`, `results/iris_speed_kernels_benchmark.log`, and
`provenance/verification.json`. Earlier transfer measurements are retained in
`IRIS_SINGLE_CARRIER.md` as historical results.
