# Experiment card: R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001

attempt ID: `R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001`

classification: Explicitly requested implementation-only reopening of the
frozen CAJODE temporal receiver. This is not a new receiver route, objective,
solver, schedule, or performance hypothesis.

mechanism fingerprint: Shared relaxed bit probabilities, one local replica and
scaled dual variable per Tanner-graph edge, exact check-local parity-polytope
projection, pseudo-Huber expected-residual fit, coupled five-symbol channel
solve, temporal channel prior, one bit block then one channel block then one
consensus projection per update, persistent parity state, CRC used only for
post-update acceptance, and a maximum of 50 updates.

protocol fingerprint: Compare the frozen SPEED-S1 implementation and the
allocation-reduced implementation in one Julia 1.12.6 process, with one Julia,
BLAS, FFTW, and OMP thread. Use identical reconstructed paper-fill problems,
initial states, plans, configuration, acceptance predicate, update budget, and
receiver order balanced across timed samples. Warm both implementations before
timing. Record elapsed time, allocated bytes, GC time, terminal word, state,
full update trace, cache counters, and numerical status.

closest retained attempts:

- `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002`, which caches the coupled-channel CSC
  structure and CHOLMOD symbolic analysis;
- `R3-PARITY-ADMM-SPEED-S2-001`, whose flat parity projector is already
  incorporated in the current CAJODE parity layer; and
- `RQ3-GBPE-1111-JOINT-C-RED-CURVE-005`, an output-equivalent allocation
  reduction for a related frozen CAJODE harness, not the paper-fill SPEED-S1
  receiver.

only causal difference: Replace repeated construction of mapped-symbol,
bit-quadratic scratch, majorizer, diagnostic-curvature, and validation arrays
with solve-local reusable buffers. Preserve the registered arithmetic order
wherever it can affect the trajectory.
`mapreduce` is permitted only for reductions whose order is already defined by
the frozen implementation or whose result is discrete; it must not silently
change floating-point reduction order. Large frame, Tanner-graph, and sparse
factor arrays remain heap-resident and are reused. Only tiny fixed-size
metadata may be represented by tuples so Julia can scalar-replace it.

blocking observation addressed: The stopped paper-fill run allocated about
35 MB per completed update at N=1024 and about 46 MB per completed update at
N=2048 despite SPEED-S1's cached channel factor structure. This creates GC and
memory-bandwidth overhead across every frame.

predicted diagnostic change: At least 30 percent lower allocated bytes and no
greater warmed median solve time than SPEED-S1 on the anchor set, with identical
terminal decisions and numerical status and a continuous trajectory difference
no greater than `1e-12`.

anchor case and matched baseline: Paper-fill configuration `n2048-p05`, Red
capture 1, hydrophone 1, frame 1 at 18 dB, followed by at least one low-SNR case
that exhausts the 50-update budget. SPEED-S1 is the matched baseline.

iteration and runtime budgets: 50 scientific updates. Profiling and benchmark
repetitions may repeat an already reconstructed case, but may not change the
receiver budget or tune scientific parameters. No paper-curve campaign is
launched by this attempt.

correctness, parity, and consistency gates:

1. Same terminal word, syndrome, fixed-bit validity, CRC acceptance, numerical
   status, termination reason, and number of completed/attempted updates.
2. Same hard-word history and parity-valid/accepted iteration indices.
3. Maximum absolute difference no greater than `1e-12` for the final `C`, `b`,
   `x`, parity replicas, and scaled dual variables, and for every common numeric
   trace field. Bitwise equality is required where the optimized operation
   order is claimed unchanged.
4. Same one-pattern-build, one-symbolic-analysis, per-update numeric
   factorization, and zero-decoder-call invariants.
5. No use of `@fastmath`, reduced precision, changed stopping logic, extra
   decoder, changed factorization tolerance, or outcome-dependent fallback.

performance gate: After warm-up and correctness checks, mean allocated bytes
must be at most 70 percent of SPEED-S1 and median elapsed time must be no greater
than SPEED-S1 over the registered anchor set. Resident memory is reported
separately from Julia allocation traffic when measured.

stop rule after failure: If any correctness or trajectory gate fails, retain
the profile and equivalence artifacts and do not use the implementation for a
paper curve. If allocation falls by less than 30 percent or median time
regresses, retain the result as a diagnostic and do not relaunch the stopped
campaign.

## Result (2026-11-21)

status: passed the correctness and performance gates. This validates an
output-equivalent implementation change; it does not create a new receiver
result and did not launch or resume the stopped paper-fill campaign.

implementation: SPEED-S2 adds one solve-local heap workspace around SPEED-S1's
unchanged cached channel solve. The workspace retains observation-row bit and
coefficient vectors, mapped-symbol buffers, sparse-triplet storage, matrix-
vector buffers, gradient and majorizer vectors, the previous bit state, and a
free-bit curvature buffer. The sparse bit matrix is still assembled on every
update, and the numeric channel factorization is still performed once per
update. Large frame and Tanner-graph data therefore remain heap-resident but
are reused; they were not moved to the stack. The only reduction changed
during development was the diagnostic curvature mean. Its final
implementation applies the frozen `mean` reduction to a retained dense buffer,
which removed the mask allocation while restoring bit-for-bit trace identity.
No state-affecting sum was replaced by a differently ordered `mapreduce`.

exact anchor: `n2048-p05`, Red capture 1, hydrophone 1, frame 1. Julia 1.12.6,
one Julia/BLAS/FFTW thread, five balanced warmed repetitions per SNR, 50
requested and completed updates per solve.

| SNR | implementation | mean allocated bytes | median solve time |
| ---: | :--- | ---: | ---: |
| 18 dB | SPEED-S1 | 2,310,282,206 | 3.907 s |
| 18 dB | SPEED-S2 | 1,149,623,586 | 2.638 s |
| 0 dB | SPEED-S1 | 2,309,987,432 | 3.585 s |
| 0 dB | SPEED-S2 | 1,149,621,202 | 2.517 s |

At 18 dB, SPEED-S2 used 49.761 percent of SPEED-S1's Julia allocation traffic
and 67.521 percent of its median elapsed time. At 0 dB, the corresponding
ratios were 49.767 percent and 70.210 percent. Resident-set size was not
measured; these byte counts are Julia allocation traffic, not peak live memory.

equivalence: all ten matched 50-update pairs had identical full traces, final
`C`, `b`, and `x`, parity replicas and scaled duals, hard-word histories,
terminal words and syndromes, numerical status, stopping reason, and channel-
cache counters. The 18 dB terminal syndrome was 1 and the 0 dB terminal
syndrome was 2,538; neither word passed acceptance. Both implementations built
one channel pattern and symbolic analysis, performed 50 numeric factorizations
and solves, made zero decoder calls, and exhausted the registered update
budget. One- and three-update smoke comparisons also passed; after restoring
the frozen diagnostic reduction, the three-update trace was bit-for-bit
identical.

benchmark harness:
`CAJODE_simulations-worktrees/cajode-speed-s2-benchmark-20261121/bench/profile_paper_fill_case.jl`.
