# Experiment card: DARIA-OBJECTIVE-CARRY-03

attempt ID: `DARIA-OBJECTIVE-CARRY-03`

approval: Gabriel explicitly approved this ID on 2026-11-30 as the next
algorithm-level DARIA speed attempt after `DARIA-OBJECTIVE-CARRY-02` failed
only its no-allocation-increase gate.

classification: Causal Route-3 implementation repair for the unchanged DARIA
receiver. This is not a new receiver, objective function, feasible set,
schedule, channel solver, approximation, BER curve, or reader-visible name.

mechanism fingerprint: Optimize the full banded channel state `C`, shared
relaxed bit probabilities `b`, bipolar values `x = 1 - 2b`, one exact
even-parity-polytope replica per parity check, and one persistent scaled dual
per Tanner-graph edge. Preserve the pseudo-Huber expected-residual objective,
channel regularization, adjacent-symbol temporal prior, binary-valuedness
term, majorized bit update, exact sparse-Cholesky conditional channel update,
exact parity-polytope projection, and ADMM consensus. Preserve the
`[b -> C -> (z, phi)]^K` order, initialization, precision, tolerances,
callback policy, strict syndrome/fixed-coordinate/CRC acceptance, update
ceilings, and stopping rule of retained `DARIA-SPEED-02`.

protocol fingerprint: Use the isolated uncommitted CAJODE worktree at base
`dd474aa88f500ece98c0092eb171a8e06134fbec` and a fresh detached harness
worktree at base `4e259ef976861e923352660d055139db12f08963` with an
independent vendor/CAJODE worktree at
`486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af`. Run Julia 1.12.6 with one
Julia, BLAS, FFTW, OMP, and OpenBLAS thread. The Red inputs and 752-case
comparison population remain those authenticated by plan
`b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d`.

closest retained and rejected attempts:

- retained `DARIA-SPEED-02`, the exact direct-channel-solver baseline;
- rejected `DARIA-OBJECTIVE-CARRY-01`, which added heap-owned carry
  observability and approximately 3,603 bytes per solve; and
- rejected `DARIA-OBJECTIVE-CARRY-02`, which removed that observability and
  passed every Stage-1 gate except allocation, with a 0.9394119564 timing
  ratio but 640 additional mean bytes per solve.

anti-duplicate audit: Every relevant CAJODE and CAJODE_simulations local and
remote ref, reflog, unreachable object, worktree, archived temporal source,
objective-carry run root, card, and route-ledger entry was searched. Only the
untracked `-01` and `-02` implementations exist. No typed scalar-extraction
barrier, `-03` source, or `-03` result exists. The ledger explicitly requires
a new attempt ID for this repair.

blocking observation addressed: In the exact `-02` solve, `update` can have
several success and failure `NamedTuple` shapes. At the carry assignment,
dynamic `getproperty(update, :after_update)` therefore boxed one `Float64`
for each of the 49 eligible transitions. A warmed six-bit synthetic control
reproduced the allocation excess, and allocation profiling identified exactly
49 candidate-only boxes at that extraction. The timed Stage-1 harness was
symmetric and excluded external carry accounting.

only causal difference: Replace only the abstract scalar extraction with a
non-inlined typed-output barrier. The barrier receives the concrete runtime
update shape and writes its existing `after_update` scalar into one
solve-local `Ref{Float64}` that is created lazily on the first eligible carry.
No `Ref` may be created on a no-carry path, and a carry-enabled solve may
create exactly one such `Ref`. Preserve `S6.SolveCache`, all scientific
arithmetic, callback invalidation, update order, result/trace schemas, and
every other source operation from `-02`. Do not add counters, wrapper caches,
trace fields, result fields, closure-captured state, or carried arrays.

one active hypothesis: One lazily created typed output cell will replace all
49 boxed carry scalars, cause no mean allocation increase relative to `-02`,
and preserve `-02`'s exact trajectory, evaluation reductions, and speedup. No
other optimization may be combined under this ID.

focused correctness gate: The complete bounds-checked `-02` structural,
schema, exact-trajectory, callback-invalidation, exception, callback-mutation,
failed-attempt, standalone-step, and no-carry allocation controls must pass
against the `-03` module. The candidate must retain exactly the SPEED-02
result, trace, update, state, and cache schemas and summary sizes.

synthetic zero-box gate: Before any Red reconstruction, run the six-bit
syndrome-invalid fixture for 50 updates after two warm-ups. Require exact
state, complete trace, schemas, counters, 49 inferred carries, and zero
external-decoder calls. With allocation profiling sampled at 1.0, the locked
`-02` positive control must reproduce exactly 49 boxed `Float64` allocations
whose stack contains its scalar extraction, while `-03` must produce zero
boxed `Float64` allocations in its typed-output barrier and call site and
exactly one `RefValue{Float64}` allocation for the solve. Across 20 warmed
balanced SPEED-02/`-03` pairs, candidate mean Julia allocation must not exceed
SPEED-02. Profiling and evidence extraction occur outside those allocation
samples.

stage-1 registered gate: Only after the focused and synthetic receipts pass,
run `n2048-p05`, Red-1, hydrophone-1, frame-1, 18 dB for 50 updates. Across 11
balanced paired repetitions, require exact complete state and trace equality,
49 inferred carries, robust-objective evaluations `200 -> 151`, base,
diagnostic, and temporal evaluations `300 -> 251`, symbol refills
`2247 -> 1953`, unchanged 50 channel factorizations and consensus updates,
and zero external-decoder calls. Candidate median elapsed time must be at most
0.98 times SPEED-02 and candidate mean Julia allocation must not exceed the
reference.

stage-2 BER-retention gate: Only after Stage 1 passes, run authenticated
paired canaries at frame-1/0 dB, frame-1/18 dB, frame-15/16 dB, and
frame-31/30 dB. Their maximum/completed-update/carry targets remain
10/10/9, 50/50/49, 50/50/38 with 12 callbacks and 11 continuing
invalidations, and 50/19/18 with terminal strict acceptance. Then run one
fresh candidate evaluation over all 752 retained `n2048-p05-red1-h1` cases.
Require all physical-input hashes and every per-case payload-error, CRC,
syndrome, fixed-coordinate, acceptance, update, numerical, and termination
field to match exactly. Require exact per-SNR totals, zero numerical failures,
zero external-decoder calls, 27,378 updates, 26,582 carries, 796
recomputations, 481 callbacks, 44 continuing invalidations, and 27,378
channel and consensus blocks.

dependency-lock boundary: Before any focused receipt, freeze a new sorted
path-and-SHA-256 lock covering both immutable `-03` cards, `-03` source and
test, the locked `-02` positive-control source, every `-03` harness source,
the full CAJODE numerical closure, Project and Manifest, all path-dependency
source/project files, plan, retained baseline, configuration, and runtime
reconstruction sources. Verify it before module loading and after each child
process exits. Children may create only pending receipts; the outer verifier
alone may hard-link a terminal receipt after matching process success to the
pending gate and verifying an unchanged lifetime snapshot.

claim boundary: Passing supports only an allocation-neutral, exact
state-and-trace-preserving implementation speedup on the registered population
and machine. It does not establish a new receiver, objective function, BER
curve, convergence theorem, reduced channel complexity, or arbitrary-callback
benefit beyond the guarded carry policy.

retained-result boundary: Existing BER and paper artifacts are read-only.
The retained `frames.csv` SHA-256 is
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`;
its completion SHA-256 is
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.

stop rule: Stop after the first failed dependency-lock, focused, synthetic
zero-box, schema, exactness, counter, elapsed, allocation, canary, identity,
per-case, per-SNR, or population-count gate. Preserve the diagnostic and
retain `DARIA-SPEED-02`; do not weaken a threshold, tune the barrier, or add a
second optimization under this ID.
