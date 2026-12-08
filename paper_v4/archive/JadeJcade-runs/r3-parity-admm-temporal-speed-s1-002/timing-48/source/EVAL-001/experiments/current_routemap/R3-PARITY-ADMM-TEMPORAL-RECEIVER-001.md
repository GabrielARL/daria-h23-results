# Experiment card: R3-PARITY-ADMM-TEMPORAL-RECEIVER-001

attempt ID: R3-PARITY-ADMM-TEMPORAL-RECEIVER-001

registration state: Everything before the heading Frozen execution identities
is the protocol. It is frozen before the receiver runs on any measured case.
The runner verifies the SHA-256 of that text and every implementation,
environment and authorization identity before it creates the stage directory.

authorization: On 17 October 2026 the user approved the sequence: derive and
audit a fixed majorized bit update for the frozen temporal objective, freeze a
receiver-operator card, test it on synthetic controls, AWGN and a clearly
labelled seen Red-2 anchor, close the operator and preserve Red-4 if the
anchor fails, and only after a pass freeze two separate Red-4 cards. This card
is the receiver-operator card. TEMPORAL-001's card authorizes a separately
registered receiver operator for its objective; its completed `red2` stage
(gate passed, completion SHA-256 `3a037dc1...`) and `red3` stage are this
card's authorization and are verified intact by the runner.

classification: A new receiver operator for the TEMPORAL-001 objective J_T.
The objective, its prior, the channel block, the parity layer, the
initialization and the exit rule are TEMPORAL-001's and ROBUST-001's,
unchanged. The bit block is new. It is not a solver repair of ROBUST-001's
block, which stays closed, and it is not a transfer test: the measured stage
is a reachability anchor on a seen case.

blindness and admissibility disclosure: Red-2 is a seen case: its objective
scores, its winning neighbour under the robust objective and its temporal
ranking are recorded. ROBUST-XFER-001's stop rule forbade a Red-2 receiver
under the robust objective; this receiver runs under the temporal objective,
a different registered objective, and the stop rule of TEMPORAL-001 authorizes
a receiver card. The anchor claims reachability only: whether the operator
reaches the transmitted word, which TEMPORAL-001 showed to be the objective's
registered winner on this case. No transfer, decoding-rate or BER claim is
made. Red-4 remains sealed: no temporal objective value, no ranking and no
receiver has touched it, and this card does not open it.

## One active hypothesis

Under the TEMPORAL-001 objective on the seen Red-2 case, from RED-001's
initialization, the receiver with the majorized bit block returns the
transmitted codeword as its first valid word, accepted by the frame CRC, within
200 updates, with every update certified by its descent and stationarity
checks.

A pass does not say that the operator decodes other frames, that it decodes
within a time bound, that the objective transfers, or that the global
minimizer was reached.

## Mechanism fingerprint

optimized state: the banded complex channel C (15,280 active coefficients
over five OFDM symbols), the bit probabilities b, the check replicas z and the
scaled duals u, as in RED-001, ROBUST-001 and TEMPORAL-001.

objective: TEMPORAL-001's J_T = J_R + T(C), with ROBUST-001's pseudo-Huber fit
at `delta = 0.926`, expected-variance weight 1.0, anchor 4.0, smoothness 0.2,
`beta = 0.8`, `rho = 3.0`, and TEMPORAL-001's prior rule (gain, pilot noise
from the registered noise power, floor at the anchor's variance). The prior
derived on the case must equal the gains and precisions recorded in
TEMPORAL-001's `red2/prior.toml` bitwise; this is a prerequisite.

the bit block: one majorized simultaneous update per receiver update. On the
half-quadratic surrogate at fixed weights w (recomputed before the block), the
signal part is quadratic in x = 1 - 2b with matrix K = K_pos - diag(vc)/2,
where K_pos is the weighted received-signal form (positive semidefinite) and vc
the expected-QPSK-variance concavity (ROBUST-001's `bit_workspace`). Only the
coupling in K_pos is majorized, by its Gershgorin diagonal
D_i = sum_j |K_pos[i,j]|; D - K_pos is symmetric, diagonally dominant with a
nonnegative diagonal, hence positive semidefinite. The diagonal concave part,
the vertex penalty beta b(1-b) and the consensus quadratic stay exact per bit.
Every free bit is then set at once to

    b_i = clamp((rho sum_edges (z - u) - g_i - beta + h_i b0_i)
                / (rho deg_i - 2 beta + h_i), 0, 1),

with g_i the signal gradient in b at b0 and h_i = 4 D_i - 2 vc_i >= 0 the
majorized curvature (nonnegative for an expected-variance weight at most one;
a value within 64 machine epsilons of zero is a rounding residue of an
algebraically zero curvature and is set to zero; a genuinely negative value is
refused). Each bit subproblem is convex since rho deg_i > 2 beta, so

    Q_w(b_new) <= Q_maj(b_new) <= Q_maj(b0) = Q_w(b0),

and J_T(b_new) <= J_T(b0) by the half-quadratic majorization. The fixed
coordinates keep their values. There is no sweep loop and no inner tolerance:
ROBUST-001's 50-sweep / 1e-8 KKT gate is not reused; its replacement is the
per-update certificate below.

the AWGN reduction: with a known channel at the pilot estimate (no ICI
coupling) and unit expected-variance weight, the per-bit signal curvature is
algebraically zero: its stored value is a rounding residue of
sum 2 w |c|^2 - vc_i/2 that the rounding rule sets to zero, so h_i = 0 and
the update is

    b_i = clamp((rho sum(z - u) - g_i - beta) / (rho deg_i - 2 beta), 0, 1),

S2's closed form (R3-PARITY-ADMM-SPEED-S2-001) in S2's arithmetic order, with
g_i the signal gradient in b. At delta = Inf every half-quadratic weight is
one and g_i is the observation's bit-zero log-likelihood ratio, so the update
is S2's; this is tested through the joint objective's own bit workspace. At
the registered delta = 0.926, g_i = w_k llr_i with w_k the observation's
pseudo-Huber weight, so on a known channel the registered receiver is S2 on
per-observation shrunk LLRs, not S2 itself. The kernel is tested bitwise
against S2's formula with the parity plan's edge order shown equal to S2's.
The known-channel decode `decode_llr` runs the kernel and the receiver's
parity layer on given LLRs; on S2's held-out 24-frame set it returns S2's 24
words at S2's recorded update counts (archived `frames.csv`, SHA-256
`d64aedcd...`). It is not bitwise S2 end to end: the parity layers'
projections differ by rounding (RED-001's bisection path, S1's exact
degree-six path).

the certificates (each update): the bit surrogate does not increase; the
augmented objective at the current scaled duals (J_T with the consensus term)
does not increase after the bit block (1e-10 relative); the coupled channel
block reaches a relative KKT residual of at most 1e-10 and the same objective
does not increase after it; the consensus update runs. An update failing any
certificate ends the solve as a numerical failure. The positive
semidefiniteness of D - K_pos holds by construction (Gershgorin) and is not a
run-time check. The consensus step is ADMM's projection and scaled-dual
update; it is not a descent step and is not certified, and the one-step
scheme's fixed points are the KKT points of the exact block scheme.

initialization and exit: RED-001's: b_i = 1 iff the conditional channel LLR at
C0 is negative, fixed coordinates overwritten, C = C0, z the projection of b,
u = 0. The hard word is read after every complete update as b >= 1/2 (the
parity layer's own hard record uses q > 1/2; the two differ only at exact
ties, an inherited detail); the first word with zero LDPC syndrome and valid
fixed coordinates that passes the frame CRC-16 stops the receiver. The CRC
never enters the objective. At most 200 updates.

excluded operations: no BP, normalized-min-sum or decoder-derivative call; no
candidate selection among words; no restart; no change of weights, scale,
budget or tolerance during the run.

mechanism key: TEMPORAL-001 objective, coupled exact channel block,
Gershgorin-majorized closed-form Jacobi bit block, exact check-local parity
projections with persistent scaled duals, CRC exit; seen Red-2 reachability
anchor.

## Anti-circularity comparison

closest retained attempt: R3-PARITY-ADMM-ROBUST-001 Stage 2 (the receiver on
Red-1 under the robust objective, which converged toward the truth from
1,337 coded errors to 58 and failed its bit-block gate at update 32).

only differences: the objective is TEMPORAL-001's (the prior term and the
coupled channel block, both frozen there); the bit block is the majorized
update above instead of the cyclic sweeps; the case is Red-2. Initialization,
exit rule, budgets, tolerances and every other block are ROBUST-001's.

classification under the route skill: a new receiver operator, separately
registered as TEMPORAL-001's stop rule requires. It does not reopen
ROBUST-001's operator.

disclosure: the majorized form was chosen before any receiver ran on Red-2
under J_T, from the structure of the bit surrogate and from ROBUST-001's
failure mode (an inner loop that could not certify). No alternative bit block
was tried on a measured case. The dry run used a generated clean frame only.

## Protocol fingerprint

case: Red-2, capture 2, hydrophone 1, frame 1, snapshot 1, 18 dB, with every
identity of TEMPORAL-001's card (capture, payload, transmitted, replayed,
noise, received, corrected, C0 and observation hashes, pilot variances, truth
word hash), reconstructed by TEMPORAL-001's frozen code and asserted.

authorization identities: TEMPORAL-001 `red2/completion.toml` SHA-256
`3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a` with
`gate_passed = true`, `failure_class = none`, truth temporal loss
`4042.938056371555` and minimum temporal gap `0.4998892657340548`;
`red2/prior.toml` SHA-256
`16c2bec8dde86b76c1308f6870715d5e2e254cb95fb493950cd705bd65722a6d`;
`red3/completion.toml` SHA-256
`da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231`. The
runner verifies these, every output hash the `red2` completion declares, and
that TEMPORAL-001's frozen numerical identities and registered protocol
numbers are unchanged here.

registered numbers: TEMPORAL-001's protocol record plus: 200 updates; channel
KKT tolerance 1e-10; non-increase tolerance 1e-10 relative; replica tolerance
1e-10; the initialization and exit rules above. They are written to the
manifest as `protocol`.

warm-up: before the measured solve, on a generated clean frame (payload seed
= configuration seed + 90,306, a clean delay channel with noise of standard
deviation 0.01): the receiver with the CRC acceptance predicate for at most
two updates, one JADE decode, and the word-feasibility, framing, replica and
profile paths, to compile the measured paths; the measured solve's timing
excludes its initialization; no measured sample is used.

the measured stage `red2`: the transmitted word is regenerated from the
registered payload before the marker, as the prerequisites require, and never
enters the solve (the acceptance predicate is the CRC alone); the marker is
written immediately before the candidate solve; the candidate's output (word,
trace, C, b, z, u, hard-word history, time, allocation, audit) is serialized
to `candidate.bin` before any other computation; the JADE control then
decodes the same corrected samples for reporting only; the returned word is
compared with the regenerated transmitted word.

registered diagnostics (gating nothing): the per-update table (the augmented
objective before and after each block, the surrogate change, the
majorization gap, the curvature statistics including the count of zeroed
curvatures, changed and clipped coordinates, weights,
channel KKT, consensus residuals, integrality, the hard word's syndrome, CRC,
distance to the truth and distance to XFER-001's winning neighbour); the
first update whose hard word is LDPC-valid but CRC-invalid; the JADE control;
runtime and allocation; and, when the returned word is wrong, the temporal
profiles of the truth, the returned word and the terminal hard word with
their gap decomposition. An exception inside a post-run profile is recorded
in its entry and never loses the completion. The completion records the
case's selection rule as the authorized seen Red-2 case, not a selection.

execution: as TEMPORAL-001's (Julia 1.12.6, one thread each, Sonique commit
`590347bb...` clean, JadeJcade HEAD `57599f73...` on branch
`codex/r3-temporal-20261017`, environment
`/tmp/jade-r3-parity-admm-temporal-001-env`); result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-001`,
which must not exist before the first `red2` execution. Immediately before
the launch, from the registered worktree:

    sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.sha256

The lock covers the worktree's `experiments/current_routemap` files (except
the lock itself), the seven `experiments/jade_red12` files, every `src/*.jl`
file, the three LDPC helper executables, `Project.toml`, the environment's
`Project.toml` and `Manifest.toml`, the eight Sonique runtime files, the
fourteen JadeCore files, the Red-2 capture and the three TEMPORAL-001
authorization files. The runner repeats the command during preflight and
archives the lock and the check output under `red2/provenance/`.

The sole measured command is:

    OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
    SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004
    /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
    --startup-file=no
    --project=/tmp/jade-r3-parity-admm-temporal-001-env
    experiments/current_routemap/run_joint_cbz_temporal_receiver_001.jl red2

## Gates

Prerequisites (before the marker; a failure is terminal and inconclusive,
recorded in `terminal_prerequisite_failure.toml`, no re-execution): the case
reconstructs with every asserted identity (a reconstruction failure writes
the terminal marker alone); the layout and identity-parity structure checks
pass; the transmitted word regenerates to its registered hash; the prior
derives with four finite pairs and equals TEMPORAL-001's recorded gains and
precisions bitwise (these four are also recorded in `prerequisite.toml`). The
frozen and authorization identities are verified by the preflight, before any
stage directory exists.

Numerical gate (after the solve): numerical status passed; every update
completed with every certificate (bit surrogate and augmented-objective
non-increase, coupled channel KKT at most 1e-10 and augmented-objective
non-increase, consensus run); all states and traces finite; fixed coordinates
exact; the parity state persistent with one initialization; every replica
inside its polytope to 1e-10; the live and construction decoder audits zero;
within the 200-update budget; weights in (0, 1].

Correctness gate: the receiver stopped by CRC acceptance at its last update;
the returned word equals the regenerated transmitted word in every coded,
framed and payload bit, with zero syndrome, valid CRC and valid fixed
coordinates; the first valid word was the accepted one (`clean_first_word`).

`gate_passed = true` only if every prerequisite and both gates pass.

## Exception rule

The preflight runs before any stage directory exists; a preflight failure
writes nothing and is not an attempt. The stage begins when its directory is
created; the marker is written immediately before the candidate solve. A
prerequisite failure before the marker is terminal (above); its completion
records the class `terminal case prerequisite failure before measured work`.
Any other exception before the marker is an implementation failure (class
`implementation failure before measured work`) and permits one re-execution
into `red2-2/` that may change only the harness files
(`run_joint_cbz_temporal_receiver_001.jl`,
`dryrun_joint_cbz_temporal_receiver_001.jl`,
`test_run_joint_cbz_temporal_receiver_001.jl`), with the failed stage's
manifest required to hold the same numerical identities and protocol numbers,
the fix recorded in the frozen-identity section with a dated note, the tests
and the dry run repeated, and the user asked before preparing it. The runner
refuses any execution while a terminal marker exists in any stage directory.
An exception thrown inside the solve, by an update or by the acceptance
predicate, is caught by the receiver and recorded as a numerical failure
(`exception` or `acceptance_exception`) with the partial trace, the hard-word
history and the state, so `candidate.bin`, `updates.csv` and the completion
are still written; it fails the numerical gate and is classified by the stop
rule. Any other exception after the marker is terminal (class `terminal
exception after measured work started`) and is classified by the stop rule.

## Required pre-execution checks

Run on synthetic or arithmetic inputs, S2's archived AWGN set, or a generated
clean frame, never on a measured case:

- the S2 reference files equal their retained hashes;
- the majorizer: Gershgorin diagonal and off-diagonal sums equal to the row
  sums by hand, D - K_pos positive semidefinite, curvature zero without
  coupling and positive with it, a variance weight above one refused;
- the kernel with zero curvature equals S2's bit update bitwise, given the
  same consensus inputs, with the parity plan's edge order equal to S2's flat
  plan's; fixed bits kept; a nonconvex subproblem refused;
- through the joint objective's bit workspace at C0: at delta = Inf the
  signal gradient in b equals the bit-zero LLR to 1e-9 and the block is S2's
  update bitwise; at delta = 0.926 it equals the LLR times the observation's
  weight to 1e-12;
- the known-channel decode reproduces S2's words, update counts, first valid
  updates and acceptance on a small code and on all 24 archived held-out
  frames (words at the same update counts, hashes equal to the table's);
- the bit block on a coupled fixture never increases the surrogate or J_T,
  has a nonnegative majorization gap, and without coupling is the exact
  minimizer of every bit subproblem (a cyclic sweep from its result changes
  nothing);
- the receiver certifies every update, returns the truth on the fixture with
  the first valid word accepted, keeps the replicas in their polytopes, and
  certifies every update on a noisier fixture from a perturbed start; an
  exception inside an update or in the acceptance predicate returns the
  partial trace as a numerical failure;
- the runner constants, the authorization verification on fabricated records
  (a changed completion hash, a failed gate, a changed output, changed
  protocol numbers all refuse), this card's own re-execution rule on
  fabricated stages, the prior reproduction check, the absence of any BP,
  min-sum or candidate-selection call from the measured body, the candidate
  output serialized before the control, the dry-run output guard;
- the gate logic on a generated clean frame through the registered anchor
  body: the faithful run passes every gate and reproduces bitwise; a wrong
  valid word as the truth is CRC-accepted, fails the correctness gate, closes
  the stop rule and runs the profiles; a prior that does not reproduce is
  terminal before measured work with nothing solved; an exception after the
  marker leaves the marker, writes nothing measured and restores the audit;
  the three failure classes from the markers;
- the dry run `dryrun_joint_cbz_temporal_receiver_001.jl`: the complete
  registered anchor body on a generated clean frame, faithfully (every gate
  must pass, the measured prior is not read) and with a swapped truth (the
  wrong-word branch and the post-run profiles must run).

## Claim boundary

A pass establishes only that this operator reaches the transmitted Red-2 word
under J_T from RED-001's initialization within 200 certified updates. In
addition:

- (a) the case is seen and the objective's ranking on it is known, so a pass
  is reachability, not transfer and not decoding evidence;
- (b) the certificates establish descent of the augmented objective at
  frozen duals across the bit and channel blocks of every update, not descent
  across the consensus step, convergence to a stationary point of J_T, or
  global optimality;
- (b') the Gershgorin majorizer can be loose where the ICI coupling is
  strong: the bit step is then damped relative to the exact block minimizer,
  and 200 updates may not suffice; a budget failure closes this operator
  under the stop rule and is not a reason to raise the budget;
- (b'') at the registered scale the known-channel reduction is S2 on
  per-observation shrunk LLRs; the exact S2 identity holds at delta = Inf;
- (c) runtime is diagnostic only; the coupled channel solve is refactorized at
  every update;
- (d) the JADE control is reporting only, not a comparison;
- (e) the AWGN reduction is a bitwise identity of the bit-update formula at
  zero curvature and a 24-frame equivalence of words and update counts, not a
  bitwise identity of the whole decoder; the hard word is read as b >= 1/2
  while the parity layer's own record uses q > 1/2, an inherited tie rule;
- (f) one anchor is one frame; a pass authorizes only the two Red-4 cards the
  user approved, each registered and frozen before any Red-4 objective score
  is inspected.

## Stop rule after failure or pass

- A numerical or correctness gate failure, or an exception after the marker:
  this operator (the majorized Jacobi bit block with these certificates) is
  closed for the temporal objective. No tuning of the majorizer, the budget,
  the tolerances, the initialization or the exit rule; no rerun; no other
  case. Red-4 is preserved for a future objective-and-operator pair. The user
  chooses what follows.
- A prerequisite failure before the marker: terminal and inconclusive; a
  repeat requires the user's explicit approval and a new registration that
  names the failed field.
- A pass: record the seen-case result and stop. The two Red-4 cards (the
  unchanged temporal-objective ranking gate, and a contingent receiver
  evaluation with this frozen operator that runs only if that gate passes)
  are registered separately and frozen before any Red-4 objective score is
  inspected.

None of these may be reopened by changing a frozen number or by rerunning
under a new ID without new contradicting evidence. Record the result in the
attempt ledger before proposing another method.

## Frozen output layout

result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-001`
(must not exist before the first `red2` execution). It holds `red2/` and,
under the exception rule, `red2-2/`. The stage directory holds `source/`,
`environment/`, `provenance/`, `manifest.toml`, `prior.toml`,
`prerequisite.toml`, `measured_work_started.toml`, `candidate.bin`,
`updates.csv`, `jade_trace.toml` and `completion.toml`; a pre-marker
prerequisite failure adds `terminal_prerequisite_failure.toml`; an exception
writes a failed completion.

## Review before freezing

Two independent reviews on 17 October 2026, before the freeze; every finding
and its disposition:

Mathematics review (the majorizer, the closed form, the descent argument and
the ADMM structure confirmed):
- the exact S2 identity holds only at delta = Inf; at the registered scale
  the known-channel update is S2 on LLRs scaled by the pseudo-Huber weights.
  Applied: the reduction is stated so above and tested through the joint
  objective's bit workspace at both scales;
- the majorizer-margin certificate was an identity that could never fail.
  Applied: removed; positive semidefiniteness of D - K_pos holds by
  construction and is stated, not checked;
- h_i = 0 on a known channel is by the rounding rule, not an exact
  cancellation. Applied: stated;
- the bitwise kernel test is a transcription unless the edge order is shown
  equal. Applied: the parity plan's edge order is tested equal to S2's;
- descent is certified at frozen duals across the bit and channel blocks,
  not across the consensus step; the earlier claim (b) and a test asserting
  descent across the whole update overstated it. Applied: claim (b) and the
  test restated;
- the Gershgorin majorizer can be loose under strong coupling, a risk to the
  200-update budget, not to correctness. Applied: claim (b'); the budget is
  frozen;
- the parity layer's tie rule differs from the hard-word rule at exact ties.
  Applied: disclosed in claim (e).

Card and runner review:
- the re-execution rule reused TEMPORAL-001's harness-file list and protocol
  record, which made the one permitted re-execution unreachable. Applied
  before the review finished: this card's own identity comparison and
  re-execution check, tested on fabricated stages;
- a terminal prerequisite failure was classified as an implementation
  failure. Applied: the failure record classifies from both markers;
- an exception inside the solve escaped and lost the candidate output.
  Applied: caught by the receiver, recorded with the partial trace;
- a case-reconstruction failure was an implementation failure although the
  card lists reconstruction as a terminal prerequisite. Applied: the runner
  writes the terminal marker on a reconstruction failure, and the terminal
  check covers every stage directory;
- the gate logic was exercised only by the dry run. Applied: the gate-logic
  testset on a generated clean frame through the registered anchor body;
- the non-increase tolerance was recorded in the manifest but hard-coded in
  the receiver. Applied: passed through and recorded in the trace;
- the completion recorded TEMPORAL-001's unseen-capture selection rule.
  Applied: the seen-case rule is recorded;
- the card said the truth is regenerated after the control; the runner
  regenerates it before the marker, as the prerequisites require. Applied:
  the card now says so;
- the warm-up did not exercise the CRC predicate, the framing, the
  feasibility or the profile-from-start paths, and the timing excludes the
  initialization. Applied: the warm-up exercises them and the card says what
  the timing excludes;
- the dry run's swapped error count was an unexplained literal. Applied:
  computed from the two words;
- the runner test reads TEMPORAL-001's live measured prior to verify the
  authorization. Noted: the card forbids only the dry run from reading it;
  the test reads the archived record, not the capture.

## Frozen execution identities

These values are filled only after the implementation, focused tests, dry run
and environment are complete. The runner holds the frozen protocol digest and
independent non-self identities; the external SHA-256 lock is the literal
prelaunch check.

`joint_cbz_coordinate_admm.jl` SHA-256: `23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84`
`joint_cbz_robust_admm.jl` SHA-256: `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`
`joint_cbz_temporal_admm.jl` SHA-256: `10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`
`run_joint_cbz_red_001.jl` SHA-256: `144dff1c7bd2ad4734b114e798a04a013f07e6e8ecaab8f110b539c0f4b23e3d`
`run_joint_cbz_robust_001.jl` SHA-256: `b3971e6c2a4b0538deb7d2183ed25dc7e5930f28a104ce06e83789332614c88e`
`crc_parity_constraints.jl` SHA-256: `840121a2baf9b9dcab6eefe109802d79c13f753ad67a06fc7e8639ecbb33e0a9`
`test_joint_cbz_robust_admm.jl` SHA-256: `6000cc99ebbfee42b156bd4fc5d6ff1ee0142f3c4ab4f9e2c702380cb53166c6`
`test_joint_cbz_temporal_admm.jl` SHA-256: `7b9020579c2bcb355be721ebab716bc6f50e841d14794ee8deebb2b79f02ee4f`
`run_joint_cbz_temporal_001.jl` SHA-256: `90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670`
`test_run_joint_cbz_temporal_001.jl` SHA-256: `4f37a16b67a8d08b281c120c9a6e7689989783193c6fe431802cda1523b3a0d7`
`dryrun_joint_cbz_temporal_001.jl` SHA-256: `56e2a5eddbc4b0ba5cc024c60681a392bf97f6aeffcda72baf555c62167c7868`
`jade_red12/joint_parity_admm.jl` SHA-256: `37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02`
`environment/Project.toml` SHA-256: `885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3`
`environment/Manifest.toml` SHA-256: `adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c`
`joint_cbz_temporal_receiver.jl` SHA-256: `47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`
`test_joint_cbz_temporal_receiver.jl` SHA-256: `20cffd0b4debdf6a8243e1257d8ad548bb959670ab5021d0e2ae0f79bfb51932`
`run_joint_cbz_temporal_receiver_001.jl` SHA-256: `9cfd1934e7ec655f042231bfa4c64191c86bf2a1d12830ad7acf1d0853a2c2a1`
`test_run_joint_cbz_temporal_receiver_001.jl` SHA-256: `a096dc4c883e0e83c4412a5d5b358b7cffa0bc9b156fbb66ba383c45f56f5c0b`
`dryrun_joint_cbz_temporal_receiver_001.jl` SHA-256: `2fe77cba0ed487face8c6466c956fb69f54d6caa929aa717411625d8a1508f22`
`parity_admm_decoder.jl` SHA-256: `fa6c107e0ce3fb5f0c697be73e2283b02f28f875aceaa837ec218b5c0e340609`
`parity_admm_decoder_flat.jl` SHA-256: `bf8e2c764bfa6b630b73bb34f10989a2c73d323c699e02729b71647a6add530a`
`parity_admm_awgn.jl` SHA-256: `7d34bad56c326fa52354976c39cf2ca09cf302da32920e704b5e0831f7cd030b`
`parity_admm_direct_awgn.jl` SHA-256: `e7507bba8773ce14eb9ba36b22059b670570ef6a6e8dfcf5aadd4f22967a5081`
