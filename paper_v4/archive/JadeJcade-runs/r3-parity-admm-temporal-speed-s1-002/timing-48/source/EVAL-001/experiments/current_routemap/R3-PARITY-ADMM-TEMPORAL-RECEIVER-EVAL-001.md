# R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001

Status: **registered; frozen after the checks below; measured evaluation not yet run**.

## Question and classification

On a fixed case-level objective/operator-blind set, how often does the frozen
R3C temporal receiver return the transmitted word, and how does the frozen
JADE reporting control behave on exactly the same corrected received samples?

This is a Route 3 **evaluation/transfer** attempt, not a new receiver.  Its
nearest predecessors are TEMPORAL-RECEIVER-001 (seen Red-2 operator anchor) and
TEMPORAL-RECEIVER-RED4-001 (one blind end-to-end decode).  The older fbdf979
47-frame joint-parity run is only a protocol precursor: it used another
objective and another operator.  The AWGN S1/S2 work is an implementation
precedent, not this measured-channel evaluation.

## Frozen mechanism fingerprint

The candidate is byte-for-byte the TEMPORAL-RECEIVER-RED4-001 numerical
lineage: a Route 3 belief/polytope joint optimization over one channel response
per active response/carrier/symbol, one shared length-10200 bit vector, and
persistent check-local parity replicas and scaled dual variables.  Its single
cost contains the pseudo-Huber data fit (`delta = 0.926`), pilot-channel anchor,
within-symbol frequency smoothness, the pilot-derived adjacent-symbol temporal
prior, integrality term, and ADMM consensus terms.

Each update uses the frozen robust weights, Gershgorin-majorized simultaneous
bit update, exact coupled five-symbol sparse channel update, parity-polytope
projection, and scaled-dual update.  Initialization, tolerances, CRC acceptance
predicate and the 200-update budget are unchanged.  The candidate may not call
BP, normalized min-sum, another decoder, or a decoder derivative.  The frame
CRC is only an exit test; it is not part of the objective.

## Fixed cases

The exact manifest is
`R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.cases.toml`.  It fixes the Cartesian
product

- captures `red_1` through `red_4`;
- hydrophones 1 through 3;
- frames `[2, 17, 32, 47]`, the four equally spaced integer positions from 2
  through 47;
- p075 and 18 dB.

Order is capture, hydrophone, then frame, all ascending: 48 cases.  Payload seed
is `4 + 100000*capture + frame`; noise seed is
`4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.  Snapshot start is
the selected frame entry of the standard 47-frame schedule.  Capture paths,
sizes and SHA-256 values are locked.  Red-1 through Red-4, hydrophone 1, frame 1
are excluded because R3C already exposed them.

This set is case-level objective/operator-blind only.  The capture files have
appeared in earlier JADE/Jcade campaigns, so this card does not call them
globally unseen or capture-blind.  No selected case may be reconstructed,
ranked, scored or replaced before the frozen run.  In particular, no
truth-versus-neighbour ranking stage precedes this evaluation.

## Paired protocol

For each tuple, the runner reconstructs the received waveform once.  CFO
selection is pilot-only.  It copies the corrected array and records its hash.
The candidate runs first from the problem materialized from that array.  Its
word, trace and complete state are serialized before the transmitted word is
regenerated for descriptive evaluation and before JADE runs.  JADE then runs
on a fresh copy with the same recorded corrected-sample hash.  The order is not
counterbalanced because truth isolation and candidate serialization take
priority over a runtime comparison.

Candidate and JADE time have different receiver boundaries and are therefore
diagnostic only.  Accuracy is descriptive.  For the candidate, exact coded
word, payload errors, framed errors, CRC result and strict packet success are
reported.  The JADE interface does not expose its returned coded word, so its
descriptive outcome is named strict accepted exact-payload success rather than
codeword exactness.  Paired 2-by-2 counts and Wilson intervals are reported.
The aggregate gives separate candidate codeword-exact, payload-exact and
strict-packet counts, fractions and intervals.  It also reports success,
numerical failure with reason, budget exhaustion without an accepted word,
and other nondecode/termination counts.  No decode-rate or speed threshold is
invented after seeing results.

## Gates and stop rule

The completion/integrity gate passes only if all 48 fixed tuples are attempted
exactly once, every row and required artifact is present, all paired sample
hashes agree, all construction and candidate forbidden-call audits are zero,
and no CRC-accepted wrong word occurs.  Accuracy does not enter this gate.

A returned non-decode, update-budget exhaustion, or returned numerical failure
is an ordinary candidate outcome: record it and continue.  Preflight completes
before the registered result root is created.  A preflight provenance or
environment failure therefore leaves that root absent and may be retried only
with the same frozen files after the external condition is corrected.  Once
the root is created, an exception, provenance or sample mismatch, forbidden
candidate call, duplicate/missing case, or CRC-accepted wrong word stops the
whole campaign, preserves the partial root, writes a terminal failed
completion, and forbids a rerun under this ID.  No cases may be skipped and
there is no early campaign stopping.

After any terminal result, the route ledger must be updated before another
receiver method is proposed.  This frozen runner does not update the ledger.

## Isolation and timing discipline

Run only from the registered worktree and Julia environment, with one Julia,
BLAS, OpenBLAS, OMP and FFTW thread.  Every Julia command and every timed stage
must hold the common nonblocking lock `/tmp/jadejcade-r3-exclusive.lock` on
inherited descriptor 9 and set `R3_EXCLUSIVE_LOCK_FD=9`.  The runner verifies
that descriptor 9 names the registered lock and owns an exclusive flock; the
environment variable alone is insufficient.  No profiler, compilation job,
deck build, other receiver experiment or background compute may overlap the
measured command.  The generated warm-up is outside the measured marker.

The only durable result root is
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-eval-001`.
It must not exist at launch.  The runner archives sources, the environment,
the external lock and the authorizing Red-4 records before opening a selected
case.  The preserved Julia environment resolves `JadeJcade` to the frozen
`r3-temporal-20261017` checkout; preflight locks that actual runtime tree and
requires it to be hash-identical to the numerical sources in this worktree.
Preflight also requires the worktree's untracked-file set to be exactly the
registered `experiments/current_routemap` file set; stray untracked files are
an error.

## Exact commands

All commands start in
`/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-eval-20261017`.

Focused harness test:

```bash
bash -c 'flock -n 9 || exit 75; export R3_EXCLUSIVE_LOCK_FD=9 JULIA_NUM_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004; exec /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env experiments/current_routemap/test_run_joint_cbz_temporal_receiver_eval_001.jl' 9>/tmp/jadejcade-r3-exclusive.lock
```

Generated-data dry run (the destination must be a new `/tmp` directory).  Its
preflight hashes the registered capture files as provenance inputs, but the dry
run does not load, reconstruct or select any registered Red tuple:

```bash
bash -c 'flock -n 9 || exit 75; export R3_EXCLUSIVE_LOCK_FD=9 JULIA_NUM_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004; exec /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env experiments/current_routemap/dryrun_joint_cbz_temporal_receiver_eval_001.jl /tmp/r3-parity-admm-temporal-receiver-eval-001-dryrun-UNIQUE' 9>/tmp/jadejcade-r3-exclusive.lock
```

External provenance check:

```bash
sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256
```

Measured evaluation, **registered but not authorized during preparation**:

```bash
bash -c 'flock -n 9 || exit 75; export R3_EXCLUSIVE_LOCK_FD=9 JULIA_NUM_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004; exec /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env experiments/current_routemap/run_joint_cbz_temporal_receiver_eval_001.jl evaluate' 9>/tmp/jadejcade-r3-exclusive.lock
```

## Frozen execution identities

Branch: `codex/r3-temporal-eval-20261017`  
HEAD: `57599f73ead8fa6d968ca1525d2866eb3fca5eea`  
Authorizing Red-4 completion SHA-256:
`fe5d9f501b357b917c4647ab22e6e78dfa353ae28825609a6e66cd8866fe6080`  
Canonical route-ledger SHA-256:
`18361adf3cf4201ad53cdb727bf1b8301663070a19e1e559c68dba06da9d3b8b`.

The complete file-level identity is the adjacent external SHA-256 lock.  The
lock does not contain itself.
