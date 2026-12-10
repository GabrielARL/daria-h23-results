# Rebecca and DARIA Julia speed optimization

Rebecca and DARIA now use compact graph traversal, reusable stage weights and
retained sparse-solve work buffers. The strongest measured improvement is a
reduction in allocation counts. Default decode latency decreases modestly;
these measurements show no speed gain for the full 50-update DARIA case.

## Complete decoder measurements

The reference is the immediately preceding implementation, saved under
`baseline_before_rebecca_daria_julia_speed/src/`. Its 19 source files have a
separate `SHA256SUMS`. Both versions prepare their own observations from the
same received samples and run in separate Julia namespaces.

Results are medians of 12 alternating pairs of warmed fresh decodes on Julia
1.12.6, CPU target Haswell, with one Julia thread and one BLAS thread.
Preparation and compilation are excluded; channel-cache construction, all
requested updates, complete traces, certificates and audits are included.
Unrelated work remained running on the shared workstation. The small latency
differences should be read alongside the retained raw samples.

| Case | Before ms | After ms | Before / after | Allocation count before → after | Allocated MB before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| DARIA default, one update | 43.54 | 42.38 | 1.03× | 62,063 → 29,337 | 43.89 → 42.20 |
| Rebecca default, two solves and one message iteration | 51.01 | 48.75 | 1.05× | 41,514 → 8,790 | 36.85 → 34.91 |
| DARIA, all 50 updates | 1085.00 | 1092.35 | 0.99× | 66,230 → 31,985 | 271.45 → 249.63 |
| Rebecca, all 3 + 3 message iterations | 58.93 | 56.84 | 1.04× | 41,520 → 8,796 | 36.85 → 34.91 |

Default allocation counts decrease by 52.7% for DARIA and 78.8% for Rebecca.
The 50-update DARIA case allocates 21.82 MB fewer bytes, an 8.0% decrease.
These are cumulative allocations per decode, including tracked solver work
storage, rather than process resident-memory measurements.

All measured outputs, complete traces, final states and work counters match
the reference bit for bit. DARIA performs the same 50 channel/bit/parity
updates when requested. Rebecca always performs exactly two full channel
solves, including its mandatory second solve, with the same stopping rules
and six-iteration message budget.

The fixed synthetic frame has 10,200 coded bits, 2,024 payload bits, five
blocks and three causal taps at 25 dB. Every measured case recovers the same
payload with zero errors and a valid certificate. Received-sample SHA256:
`bd8ac101331502d1490fde178d9406394d00bf01365abf3e87c308311cb6f1de`.
These are implementation measurements on one frame, not a BER curve or a
receiver ranking.

## Changes

The prepared graph already used by IRIS is shared with Rebecca and DARIA.
It stores default bit indices as Int16 and edge indices/offsets as Int32,
with checked Int32/Int32 and Int64/Int64 fallbacks. Each hot update receives
the concrete graph through a function barrier. Numerical messages, soft bits,
coefficients and solver tolerances retain Float64/ComplexF64 precision.

Rebecca traverses contiguous variable-edge arrays for initialization,
likelihood replacement and message updates. It retains its native clipped
check messages, fixed-bit posteriors, damping expression, check buffer and
diagnostic accumulation order. Comparing retained check messages directly
through their flat arrays removes repeated row-view traversal.

DARIA's Jacobi update and parity update consume compact incidence while
retaining the native even-parity projection routine, scaled-dual updates,
coordinate formula and reduction order. Stage weights use a dedicated
solve-owned vector, separate from the objective's energy scratch. The final
bit objective already computes the energies needed by the next channel
stage, so that stage reuses them. Public `JR.weights` still returns independent
arrays. Robust-fit and weight statistics share their common square root while
each scalar reduction keeps its original order.

Both receivers retain CHOLMOD's optional solve work buffers within each decode
and release them through their owning storage. Every factorization and solve
still runs and keeps its original counter. Read-only causal channel index
metadata is shared across blocks; numerical matrices, right-hand sides,
channel coefficients and observation-dependent corrections remain separate.
Generic geometry retains its fallback behavior.

Int32 CHOLMOD factor indices were tested separately. Permutations, factors and
solutions matched exactly, but repeated factorization and solve time did not
improve. The implementation therefore retains native sparse-factor indices.
Compact graph indices are used in the Julia loops where they were useful.
Ordered reductions are retained rather than replaced with a generic
`mapreduce` that could change summation order.

## Kernel checks

Focused measurements support the individual changes, but the complete
decoder table above is the end-to-end result:

- Six full-size Rebecca message iterations: 14.09 → 11.46 ms, 1.23×.
- DARIA Jacobi update: 0.357 → 0.206 ms; robust objective: 0.651 → 0.538 ms.
  Compact parity timing was approximately unchanged.
- Isolated channel solve: 1.847 → 1.746 ms, with 244,992 → 96 allocated bytes.
- Shared channel metadata saves about 1.3 MB during initial construction.

Kernel measurements were made during concurrent work and do not predict a
matching whole-decoder speedup. Raw logs are retained under `results/`.

## Verification and reproduction

All **9,095 assertions in 52 test groups passed**, including all preceding
DARIA, Rebecca and IRIS tests and 1,748 new assertions. New coverage includes:

- Complete fresh decodes against the immediate baseline, with one, two, three
  and five taps, low and moderate SNR, default stopping and full budgets.
- Every outgoing message, posterior, clipping result, diagnostic, parity
  replica, dual variable, projection counter and solver trace.
- Three compact index-width combinations, fixed bits, signed zeros,
  exceptional floating values, frozen stage weights and extreme energies.
- Exact channel matrices, factors, solutions and KKT records; retained-buffer
  ownership through GC; cleanup; alias/dimension errors and failed factors.
- Generic channel geometry, inactive-prior rejection and immutable samples
  and initial channel estimates.

```bash
julia --startup-file=no --threads=1 --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_rebecca_daria_julia_speed.jl
```

`results/rebecca_daria_julia_speed.toml` contains every paired timing sample,
allocation total and update count. The successful suite is recorded in
`results/rebecca_daria_julia_tests.log`. Component evidence is in
`results/rebecca_julia_micro.log`, `results/daria_julia_kernels_bench.log`,
`results/rd_channel_reuse_check.log` and `results/rd_channel_int32_check.log`.
`provenance/verification.json` records the reference hashes and artifact hashes.
