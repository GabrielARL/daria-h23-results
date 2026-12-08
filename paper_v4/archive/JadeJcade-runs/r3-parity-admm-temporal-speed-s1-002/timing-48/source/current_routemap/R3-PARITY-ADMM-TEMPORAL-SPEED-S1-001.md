# Experiment card: R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001

attempt ID: `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001`

registration state: Pre-registered on 18 October 2026 before implementation
under the user's approval ID `R3-NEXT-02`.  The implementation, tests, runner,
dry run and external hash lock may be added after this registration, but the
mechanism, cases, equivalence tolerance, timing thresholds and stop rules below
may not change under this attempt ID.  Their final hashes are filled into the
external lock after review and before any registered execution.

## Question and classification

Can the frozen measured-channel temporal receiver be accelerated without
changing its objective, update equations, numerical certificates, decisions or
returned words by constructing its invariant coupled sparse-matrix pattern and
CHOLMOD symbolic factorization once per receiver invocation?

This is a Route 3C **causal implementation-only variant** of the frozen
TEMPORAL-RECEIVER-001 operator, authorized by PROFILE-002.  It is not a new
objective, receiver, decoder, solver update, measured-channel transfer test or
JADE comparison.  The Route-2 anti-duplication audit read the current ledger,
161 retained/local/remote references, 306 reachable commits, 299 unique trees,
all 115 registered worktrees and the retained run archives.  No retained
attempt reuses the coupled measured-channel CSC pattern and its symbolic
factorization.  The closest implementation precedent is fixed-channel
`R3-PARITY-ADMM-SPEED-S2-001`; the direct diagnostic predecessor is
`R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002`.

## Frozen scientific mechanism

The reference and candidate retain exactly the same state and objective:

- 10,200 shared bit probabilities `b`, 15,280 active complex channel
  coefficients `C`, and 43,350 persistent parity replicas `z` and scaled duals;
- pseudo-Huber data fit with `delta = 0.926`, the pilot-channel anchor,
  within-symbol frequency smoothness, the pilot-derived adjacent-symbol
  temporal prior, the integrality term and ADMM consensus terms;
- robust weights, one Gershgorin-majorized simultaneous bit update, one exact
  coupled five-symbol channel solve, exact check-local parity-polytope
  projections and one scaled-dual update, in that order;
- the frozen initialization, `beta = 0.8`, `rho = 3`, 200-update receiver
  budget, `1e-10` channel-KKT and non-increase tolerances, a zero-syndrome and
  fixed-bit-valid word gated by the frame CRC acceptance test,
  fixed-bit handling and forbidden-decoder audit.

No BP, normalized min-sum, list decoder, decoder derivative, word oracle or CRC
term may enter the objective or update.  The objective, bit update, parity
update, acceptance predicate, update budget, tolerances and returned-word rule
are byte-identical frozen lineage calls.

## Only causal difference

The reference rebuilds five local sparse matrices from triplets, extracts them
with `findnz`, assembles a coupled triplet matrix, calls `sparse`, and performs a
fresh symbolic plus numeric sparse Cholesky factorization at every update.

The candidate creates one cache lazily inside the first actual channel block of
each `solve` invocation.  That first block constructs the canonical coupled CSC
matrix with the frozen reference code, records its exact `colptr`, `rowval`,
global-index, offset, symbol-count and coupling metadata, derives the
contribution-to-`nzval` schedule, and performs the ordinary checked Cholesky
factorization.  Every later channel block:

1. refills only `nzval` and the right-hand side in the exact frozen
   contribution and accumulation order;
2. verifies that the CSC pattern and metadata have not changed; and
3. calls the public Julia 1.12.6 API
   `cholesky!(factor, Hermitian(normal); check=true)` for a fresh numeric
   factorization using the retained symbolic analysis.

The first contribution to each stored slot is assigned, and later duplicate
contributions are added left-to-right, reproducing `sparse`'s frozen reduction
order.  Explicit stored zeros, both Hermitian halves, the triangle convention,
index type, ordering/permutation, checked factorization and solve API are
preserved.  Constant anchor, smoothness and temporal contributions are not
pre-summed or reordered.  The cache is local to one `solve`; it is never shared
across cases, arms or repeated solves.  A pattern mismatch is a terminal
numerical exception, never a fallback to fresh analysis.

Candidate counters, outside the scientific trace, must show one successful
pattern build and one symbolic analysis per solve, one numeric factorization
per attempted channel block, zero pattern mismatches, and no per-update
triplet/`findnz`/`sparse` rebuild or fresh symbolic analysis after the first
block.  Cache construction is inside the candidate timing boundary.

## Frozen lineage and environment

- Worktree:
  `/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-practicality-20261017`
- Branch: `codex/r3-temporal-practicality-20261017`
- HEAD: `57599f73ead8fa6d968ca1525d2866eb3fca5eea`
- Julia: `1.12.6`, executable
  `/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia`
- Environment: `/tmp/jade-r3-parity-admm-temporal-001-env`
- Runtime JadeJcade dependency: the environment manifest's checked-out source at
  `/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017`,
  branch `codex/r3-temporal-20261017`, HEAD
  `57599f73ead8fa6d968ca1525d2866eb3fca5eea`, with a clean tracked worktree
  and index at every stage preflight.
- Common exclusive lock: `/tmp/jadejcade-r3-exclusive.lock`, inherited and
  held by descriptor 9 with `R3_EXCLUSIVE_LOCK_FD=9`
- Frozen temporal core SHA-256:
  `10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`
- Frozen receiver core SHA-256:
  `47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`
- Frozen robust core SHA-256:
  `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`
- Frozen coordinate core SHA-256:
  `23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84`
- PROFILE-002 terminal completion SHA-256:
  `7dc84d253c4cdbd1d14959062feff302cc4dfc5536d730f734806f5f48f8cdb2`
- EVAL-001 terminal completion SHA-256:
  `a8a2b3f5357c8b472d464ccef8145797c8b1abcb50da74ae6793f19665445761`
- Terminal Red-4 receiver completion SHA-256:
  `fe5d9f501b357b917c4647ab22e6e78dfa353ae28825609a6e66cd8866fe6080`
  at
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001/red4/completion.toml`

The runner must verify these identities, the environment Project/Manifest,
Sonique identity, all referenced completion/manifests and every output digest
they declare, the 48-case manifest and captured inputs, the final external
SHA-256 lock, exact new-file set below, clean tracked worktree/index, one thread for
Julia/BLAS/OpenBLAS/OMP/FFTW, ownership of the external lock, absence of
competing scientific Julia or TeX/PDF jobs, and the required result-root state.

The only files added by this attempt are:

- `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.md`;
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.sha256`;
- `joint_cbz_temporal_speed_s1.jl`;
- `test_joint_cbz_temporal_speed_s1.jl`;
- `run_joint_cbz_temporal_speed_s1_001.jl`;
- `test_run_joint_cbz_temporal_speed_s1_001.jl`; and
- `dryrun_joint_cbz_temporal_speed_s1_001.jl`.

## Equivalence gate

The following rules are fixed before implementation and apply after
initialization and after every attempted/completed update, not only at the
terminal word.

### Exact system and implementation invariants

For every candidate channel block in the three untimed equivalence stages, the
cached system is compared with a frozen
`JT.coupled_system` audit assembly evaluated on the **same candidate
pre-channel state and weights**.  Those two assemblies must have identical
matrix dimensions, `colptr`, `rowval`, `nzval` bits, right-hand-side bits,
`global_indices`, offsets, symbol counts and coupled-entry count.  The ordinary
factor from that audit system and the candidate's retained factor must have the
same CHOLMOD permutation.  All values must be finite.  This same-state assembly
gate isolates the implementation change even if earlier fresh-versus-reused
factorization rounding makes the two receiver arms differ within their allowed
continuous-state tolerance.  Cross-arm continuous state and trace values are
governed by the `1e-10` gate below, not by bitwise system equality.  The
implementation counters above must pass.

The implementation counters distinguish audit-only frozen assemblies from the
candidate scientific path; audit-only work never counts as a candidate
per-update rebuild.  The timing stage disables only the duplicate frozen audit assembly, because
building it would reintroduce the work being measured.  It retains the cached
pattern assertions and counters, and its complete discrete result must
reproduce the already admitted stage-3 result before timing statistics are
used.  Outside the timed boundary the returned object is checked against stage
3 for its complete discrete fields, terminal continuous state, hard-word and
floating trace histories, and implementation counters under the same exact and
`1e-10` rules.  No new equivalence decision or tolerance is made from timing
calls.

### Exact discrete trajectory

Reference and candidate must match exactly in every hard word and syndrome,
CRC and fixed-bit validity, completion/stopping flags, certificate booleans,
numerical status/reason/failure update, acceptance count,
first-valid/first-accepted update, termination reason, returned word, attempted
and completed update counts, and all parity counters.  Both forbidden-call
audits must be zero.

### Continuous trajectory

The full `C`, `b`, `x`, parity `q`, `z` and scaled-dual arrays must be finite,
have identical shapes, and have maximum coordinatewise absolute difference no
greater than `1e-10` after initialization and every completed update.  Complex
channel differences use `abs(C_ref - C_candidate)`.  The same `1e-10` maximum
absolute bound applies to every common finite floating trace scalar; exact
nonfloating fields remain exact.  Each arm must independently pass the frozen
channel-KKT and non-increase certificates.

For diagnosis only, record per field/update the bitwise-unequal count, maximum
absolute difference, relative 2-norm difference and maximum finite same-sign
ULP distance.  These are not alternate gates.  The first and worst mismatch
must be recorded.

The `1e-10` gate is the frozen S1/S2 implementation-equivalence precedent; it
is not selected after observing this implementation.  Julia documents that
`cholesky!` reuses a symbolic factorization but does not promise bitwise
numerical identity, hence continuous equality is checked rather than assumed.

## Four-stage protocol

The only durable result root is
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-001`.
It must be absent before stage 1.  Each stage is a separate command, writes one
terminal completion, archives its sources and identities, and authorizes only
the immediately following stage.  Later stages rehash the preceding completion
and every declared output.

1. CLI `equivalence-generated`, output `equivalence-generated/`: untimed frozen reference versus candidate on
   PROFILE-002's Red-4-shaped generated fixture, seed offset 90,305 and noise
   sigma 0.01, CRC acceptance disabled, exactly five completed updates.  The
   reference must reproduce PROFILE-002's archived generated fingerprint.
2. CLI `equivalence-red4`, output `equivalence-red4/`: untimed comparison on the seen terminal Red-4,
   hydrophone 1, frame 1, p075, 18 dB case with the original budget and CRC
   exit.  The reference must reproduce the archived terminal candidate, and
   both arms must return the transmitted word at update 37.
3. CLI `equivalence-48`, output `equivalence-48/`: untimed comparison in the exact EVAL-001 order:
   captures Red-1 through Red-4, hydrophones 1 through 3, frames
   `[2, 17, 32, 47]`, p075 and 18 dB.  Each reference result must reproduce the
   corresponding archived EVAL-001 candidate result.  No JADE arm runs.
4. CLI `timing-48`, output `timing-48/`: only after a passing stage 3.  One excluded
   five-update CRC-disabled solve per arm on the same PROFILE-002 generated
   fixture used by stage 1 is followed by one frozen-reference and one candidate solve
   per fixed case.  Arm order alternates AB/BA by case, yielding 24 first
   positions per arm.  `GC.gc(true)` runs immediately before and outside each
   timed call.  Plan/prior construction is outside; receiver initialization,
   candidate cache/pattern construction, symbolic analysis and solve are
   inside.  Record Julia `@timed` seconds and bytes.  After all samples, every
   timed result must pass the outside-boundary reproduction gate against stage
   3 before statistics are admissible.

The generated dry run may exercise writers and handoffs only on generated
data; it may not load or reconstruct a measured capture.

The exact registered command form for each stage is below.  Before the first
registered execution, `REVIEWED_EXTERNAL_LOCK_SHA256` is replaced on the
command line by the separately reviewed SHA-256 of the final external lock;
that literal digest is held fixed for all four stages.  The digest is not
written into a file hashed by that lock.  Thus both the external lock itself
and every source named by it are authenticated before Julia loads any project
code; the runner repeats the checks in-process.

```bash
BASH_ENV= ENV= R3_SPEED_S1_EXTERNAL_LOCK_SHA256=REVIEWED_EXTERNAL_LOCK_SHA256 /usr/bin/bash -p -c 'unset BASH_ENV ENV CDPATH GLOBIGNORE; /usr/bin/flock -n 9 || exit 75; cd /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-practicality-20261017 || exit 66; LOCK=experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.sha256; LOCK_OUTPUT=$(/usr/bin/sha256sum "$LOCK") || exit 66; LOCK_DIGEST=${LOCK_OUTPUT%% *}; test "$LOCK_DIGEST" = "$R3_SPEED_S1_EXTERNAL_LOCK_SHA256" || exit 66; /usr/bin/sha256sum --strict -c "$LOCK" || exit 66; export R3_EXCLUSIVE_LOCK_FD=9 JULIA_NUM_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004; exec /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env experiments/current_routemap/run_joint_cbz_temporal_speed_s1_001.jl STAGE' 9>/tmp/jadejcade-r3-exclusive.lock
```

where `STAGE` is, in order, `equivalence-generated`, `equivalence-red4`,
`equivalence-48`, then `timing-48`.  Stage 1 requires the entire result root to
be absent and creates it plus only its own stage directory.  Each later stage
requires the result root to contain the exact locked source/provenance archive
and all earlier stage directories, requires the immediately preceding
completion to be terminal with `gate_passed=true` and
`next_stage_authorized` equal to its own CLI name, rehashes every output
declared by all earlier completions, and requires its own target directory to
be absent.  Extra/missing stage artifacts or an already present target are a
preflight failure; no stage overwrites or resumes a directory.

## Timing and allocation gates

Timing is admissible only if all three equivalence stages and every provenance,
integrity, order, counter and post-timing reproduction gate pass.  The mean
time ratio is `mean(candidate_seconds) / mean(reference_seconds)`; the median
time ratio is `median(candidate_seconds) / median(reference_seconds)`; and the
mean allocation ratio is `mean(candidate_bytes) / mean(reference_bytes)` over
the 48 paired cases.

- candidate mean time ratio must be at most `0.90`;
- candidate median time ratio must be at most `0.90`; and
- candidate mean allocated-byte ratio must be at most `0.80`.

Per-case ratios are reported without a post-hoc threshold.  No JADE timing is
run or used.  Passing supports only a behavior-preserving implementation
acceleration on this fixed suite and machine; it does not establish measured-
channel practicality, decoding-rate improvement, a complexity law, objective
transfer, fewer pilots or a comparative-receiver claim.

There is no wall-clock scientific stopping or tuning rule.  The registered
update and case budgets above are controlling, and each registered command may
run without a timeout until it writes its terminal completion.  A host
interruption, loss of the exclusive lock, or externally terminated command
preserves the partial stage/root and closes that stage under the literal stop
rule; it does not authorize a selective rerun.

## Literal stop rule

Any provenance, exact-system, continuous, discrete, finite, certificate,
counter, archive-reproduction or forbidden-call failure preserves the terminal
partial root and stops before the next stage.  There is no selective rerun,
tolerance relaxation, budget/order/permutation/triangle change, fallback
analysis, or second optimization under this ID.  If all equivalence stages pass
but a timing/allocation threshold fails, the equivalence result stands and this
optimization closes without a speed claim.  If all thresholds pass, report the
narrow acceleration claim and stop; any reprofile or further optimization
requires a new registered ID.

After any terminal result, append the route ledger before proposing another
method.  The runner does not update the ledger.

## Required completion fields

Every stage records attempt/stage/status/gate, next-stage authorization, prior
completion path and SHA-256, case count/order/uniqueness, reference-archive
reproduction, exact discrete and continuous gates, tolerance and maxima,
system-pattern/value/RHS/permutation gates, implementation counters,
certificate and forbidden-call audits, source/environment identities and every
output hash.  Timing additionally records authorization, balanced order,
cache-inside-boundary, both arms' mean/median seconds and mean bytes, the three
ratios, each threshold boolean, and the terminal speed/allocation gates.

