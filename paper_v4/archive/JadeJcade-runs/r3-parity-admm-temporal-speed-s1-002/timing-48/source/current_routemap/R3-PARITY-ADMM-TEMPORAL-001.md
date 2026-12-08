# Experiment card: R3-PARITY-ADMM-TEMPORAL-001

attempt ID: R3-PARITY-ADMM-TEMPORAL-001

registration state: Everything before the heading Frozen execution identities
is the protocol. It is frozen before any temporal, robust or quadratic objective
is evaluated under this attempt on the Red-2 or the Red-3 case. The runner
verifies the SHA-256 of that text and every implementation and environment
identity before it creates a stage directory.

authorization: On 17 October 2026 the user approved the plan for this attempt:
one cross-symbol channel prior as the single objective change, coupling the
channel C itself; a causal gate on the seen Red-2 case scoring the full
registered competitor set; then the Red-3 ranking gate, blind to scoring; the
attempt ID; no receiver stage in this card.

classification: A new objective under Route 3C, in the sense the ROBUST-XFER-001
stop rule demanded: a genuinely different channel model, not a solver change,
not a scale change, not another case for the frozen robust objective. The
mechanism fingerprint changes in one term of the objective and in the channel
block that minimizes it. No receiver operator is registered here.

blindness disclosure: Red-2 is a seen case. ROBUST-XFER-001 scored it under the
robust and the quadratic objectives, and its recorded values (truth loss,
truth channel, the winning neighbour's loss and gap) are reused here as the
baseline that the new objective must reverse. Red-3 has prior receiver outputs
elsewhere (the JADE and Jcade runs of 9 October 2026 on red3 at hydrophones 1
to 3, and the channel-split studies), so it is not claimed to be globally
unseen. It is blind to scoring under every Route 3C objective: before this
protocol was frozen, the Red-3 case was identified and hashed by metadata and
pilot-only reconstruction (acquisition, C0, observations) and no robust,
quadratic or temporal objective value, no truth-versus-competitor ranking and
no prior derivation was computed on it. The prior's rule was never evaluated
on the archived C0 of Red-2 or of Red-3 before this freeze; its transition
gains, raw innovations and pilot-noise variances on both cases are computed at
run time, and their values are not known at registration. The floors are
implied by the registered pilot variances: Red-2 pairs 0.1768, 0.1768, 0.1621,
0.1868; Red-3 pairs 0.1162, 0.1162, 0.1263, 0.1389 (in the scaled channel
units; the anchor's variance of the pair). Red-4 is reserved for the gate
after this one. No result from Red-2 chooses a Red-3 competitor after
execution; the only Red-2 identity used on Red-3 is the stage authorization.

## One active hypothesis

With the registered cross-symbol channel prior added to ROBUST-001's
objective, and nothing else changed:

- (A) on the seen Red-2 case, the transmitted codeword has a strictly smaller
  independently channel-profiled objective than every member of the registered
  competitor set, so that the recorded ordering against neighbour 1978
  (robust gap -0.0821) is reversed;
- (B) on the Red-3 case, blind to scoring, the transmitted codeword has a
  strictly smaller independently channel-profiled objective than every member
  of the registered competitor set.

(A) is a causal prerequisite on a seen case, not a transfer result. (B) is the
blind test. Both are identifiability/ranking hypotheses only. A pass does not
say that an iterative receiver reaches the transmitted word, that it is the
global minimizer over all valid words, or that BER, decoding, runtime or
channel integration is established.

## Mechanism fingerprint

optimized state: For each fixed hard LDPC codeword, optimize only the banded
complex channel C with 15,280 active complex coefficients, over all five OFDM
symbols in one coupled linear solve. The profiler materializes fixed b and
parity-valid z with zero u so that the objective can be evaluated; b, z and u
are never updated, and their update counters must remain zero.

parity representation: The same p075 LDPC graph, fixed coordinates and
identity-parity encoding as ROBUST-001 and ROBUST-XFER-001. Competitors are
constructed by message-bit flips and their induced parity-bit flips, so every
profiled word has zero LDPC syndrome and valid fixed coordinates. CRC is not
part of the objective; it is used only to construct the registered weight-four
families.

objective: ROBUST-001's pseudo-Huber objective plus one cross-symbol channel
prior on C itself:

    J_T(C, b) = J_R(C, b) + T(C),
    J_R(C, b) = sum_k 2 delta^2 (sqrt(1 + E_k/delta^2) - 1)
                + 4.0 anchor(C, C0) + 0.2 smoothness(C - C0)
                + beta sum b (1 - b) + consensus,
    T(C) = sum_{s=1}^{4} p_s sum_{slot, k} |C[slot, k, s+1] - a_s C[slot, k, s]|^2,

where delta = 0.926, the expected-variance weight is 1.0, beta = 0.8 and
rho = 3.0 contribute zero for a fixed hard, parity-consistent word, and the
sum over (slot, k) runs over every active banded coefficient present in both
symbols of the pair (all three response slots of every active carrier). T is
a positive semidefinite quadratic in C, independent of b, so the bit block,
the half-quadratic majorization and the non-increase argument of ROBUST-001
are unchanged; the conditional channel fit of a hard word stays strictly
convex with a unique minimizer. With every precision zero, T is absent and
every operation dispatches to ROBUST-001's code, bitwise.

the prior's rule (pilots only): For each adjacent pair of symbols (s, s+1),
with c and c' the diagonal-slot entries of C0 at the 76 pilot carriers shared
by every symbol, v_s the registered per-symbol pilot variances,
sigma_s^2 = N noise_power / scale_s^2 the variance of the pilot estimate's
noise in the scaled units of C0 (N = 1024, the registered noise power of the
case, and scale_s the per-symbol pilot scale that normalizes C0; the full FFT
is unnormalized, the pilot symbols and the offset corrections have unit
modulus), and anchor_weight = 4.0:

    a_s          = sum conj(c) c' / sum |c|^2                 (least-squares gain)
    raw_s        = mean |c' - a_s c|^2
    noise_s      = sigma_{s+1}^2 + |a_s|^2 sigma_s^2          (pilot-estimate noise)
    floor_s      = max(v_s, v_{s+1}) / anchor_weight           (the anchor's variance)
    innovation_s = max(raw_s - noise_s, floor_s)
    p_s          = 1 / innovation_s

Everything is in the scaled channel units of C0 and enters the objective with
no further weight, as the negative log density of a Gaussian innovation. Per
pair, the floor keeps the coupling never more certain than the pilot anchor
(p_s is at most the anchor precision of either symbol); a coefficient of an
interior symbol belongs to two pairs, so the curvature the prior adds to it
can reach twice the anchor's. The gain and the innovation are estimated on
the diagonal slot, where C0 is the pilot estimate; the term couples all three
response slots, on the two ICI slots C0 is zero and the anchor already pulls
them to zero. The gain is a ratio of per-symbol-scaled estimates, so its
magnitude is not the physical inter-symbol gain; the term is applied in the
same units, so the prior is consistent. The rule uses C0, the pilot carriers,
the pilot variances and the registered noise power only; no coded bit, word
or objective value enters it. The pilot-noise variance is the registered
noise power carried through the unnormalized FFT; the focused tests check
that scaling against the empirical pilot-estimate noise on a synthetic frame.
The runner records, per pair, the gain, its magnitude and phase, raw, the
pilot-noise variances, noise, floor, whether the floor was active, the
innovation and the precision. A common phase rotation between symbols is
absorbed by the gain, so a channel that only rotates gives a floored
innovation; a frequency-selective change gives a measured one.

profile operator: ROBUST-001's half-quadratic channel profiler, with the
channel block replaced by one exact weighted sparse-Cholesky solve of all five
symbols (ROBUST-001's per-symbol normal equations on the block diagonal plus
the prior's coupling blocks), alternated with the weight update to a relative
coupled-normal-equation residual of at most 1e-10, with at most 1,000
iterations. The relative residual is ROBUST-001's convention: the maximum over
symbols of each symbol's block residual over max(1, that block's right-hand
side), so the coupled criterion is at least as strict per symbol as the
per-symbol one. A profile reports "coupled" from the solver it ran, not from
the configuration. The main competitor table starts from the truth's profiled
temporal channel. Start-independence is checked from C0 on the legacy 2264
canary and on the final closest temporal competitor.

baseline diagnostic: Every registered row is also profiled under the unchanged
ROBUST-001 objective (ROBUST-XFER-001's objective), from the truth's robust
channel. Its ordering is reported and gates nothing. On Red-2 the baseline must
reproduce ROBUST-XFER-001's recorded truth loss (1925.092553168194), truth
channel hash and the recorded loss of neighbour 1978 (1925.0104614214054)
bitwise; these reproductions are prerequisites.

quadratic-plus-prior diagnostic: delta = Inf with the same prior, profiled on
the truth, the legacy 2264 canary, the closest temporal competitor, the
closest robust competitor and, on Red-2, neighbour 1978. Reported only.

excluded operations: No bit-block sweep, ADMM update, candidate receiver, JADE
control, BP call, normalized-min-sum call, CRC stopping rule or
decoder-derivative call is permitted.

mechanism key: ROBUST-001 fixed-word pseudo-Huber expected-residual profile,
delta 0.926, unchanged C0 anchor and within-symbol smoothness, plus a
first-order cross-symbol innovation prior on C with pilot-derived gain and
precision; coupled five-symbol channel solve; objective-only ranking.

## Anti-circularity comparison

closest retained attempt: R3-PARITY-ADMM-ROBUST-XFER-001.

only differences: the term T(C) in the objective, the coupled channel block
that minimizes it, the second case. The data fit, its scale, the anchor, the
smoothness, the implementation of every other block, the graph, the p075
configuration, SNR, hydrophone, frame, tolerances, budgets and competitor
rules are fixed before measured work.

classification under the route skill: a new objective (channel model) within
Route 3C. It neither repairs ROBUST-001's stopped receiver operator nor
rescores the frozen robust objective. A later receiver-operator test, if
separately authorized, must be a new experiment with its own card.

disclosure of the prior's origin: The form of the prior was chosen after
seeing the RED-001 diagnostic on Red-1 (a localized C0 misfit at one symbol)
and the ROBUST-XFER-001 gap decomposition on Red-2 (the winning neighbour gains
0.5712 of fit for 0.4891 of channel penalties). It couples C itself rather
than C - C0 so that a correction a word needs in one symbol is not taxed for
being localized when the fitted channel is coherent in time. No prior of any
form was scored on Red-2 or Red-3 before this freeze, and no alternative form
or strength was tried. The dry run used a generated clean frame only.

## Protocol fingerprint

case-selection rule: Red-2 is ROBUST-XFER-001's case (the first compatible
capture after Red-1, hydrophone 1, frame 1, p075 at 18 dB). Red-3 is the next
capture in file order after the seen captures, with the same hydrophone, frame,
configuration and SNR. The seeds follow the registered rule: payload seed
100000 x capture + 5, noise seed 10000000 + 100000 x capture + 1005.

shared identities:

- config path:
  /home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004/research/jade/experiments/two_lfm/configs/n1024-p075.toml
- config SHA-256:
  911f9c742a1503bbb4e1d4a4e89e12c35d4ab46c58a924d690358951c3e6c600
- graph SHA-256:
  fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7
- capture bytes (each): 191566442
- coded bits 10,200; message bits 2,550; checks 7,650; edges 43,350; fixed
  coordinates 760; channel dimensions (3, 1024, 5); active responses 15,280;
  76 pilot carriers per symbol, the same carriers in every symbol.

Red-2 (stage `red2`): capture 2, hydrophone 1, frame 1, snapshot 1, 18 dB;
payload seed 200005; noise seed 10201005;

- capture path:
  /home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data/red_2.mat
- capture SHA-256:
  0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb
- payload SHA-256:
  8fede8357b890994625e49aec271db46773a7f69185a29912409a8f1dd0bfdda
- transmitted SHA-256:
  700ab1a27e6a019d95585883cb87aba5049fcb998beb0e2cb45c8b208b688ca4
- replayed SHA-256:
  15beab76246aa18030a579aca5dbf809e278e682fbae0233485491e2067a2df6
- noise SHA-256:
  eebddcb8b0e91960a9deecf82f0fb2b9481a62a030a06ecc4f398f5c9ad0b2ca
- received SHA-256:
  b5f41decfe02648bf47261ea721510884e281f7c987e6d64480db5c73aa54398
- corrected SHA-256:
  56013f934cd1f03cfc98661bcd65c0b9af734831f34d2c1ac05aaf8e55154dfb
- reference power: 0.4481735657916575
- noise power: 0.007103072334642209
- pilot-only acquisition candidates: 11; selected index: 6; selected CFO: 0.0;
  selected pilot score: 0.5445385350765612
- per-symbol pilot variances:
  0.646149008552893, 0.7070000942948589, 0.6484853972097069,
  0.5639153904349751, 0.747035776406064
- transmitted truth-word SHA-256:
  7e7ddd83b338f2096a191673f4bbdedaa7909d75dfc57650877af06990afb553
- C0 raw ComplexF64-byte SHA-256:
  0a3880373a867a8add2041ab5df8c59d0fbcfd89787b85d1888a07a3e6d8f77d
- problem.y raw ComplexF64-byte SHA-256:
  31a676a17e04fef72be41ed9b3dc97e5c8e57556b300b4a8db4843caa1d1888d
- ROBUST-XFER-001 values to reproduce bitwise: truth robust loss
  1925.092553168194; truth robust channel SHA-256
  fdc1e95c0058ee6d282901982345e2c2a29cd8594f058b657a3ccbd4ca0ab600;
  neighbour 1978 robust loss 1925.0104614214054 (gap -0.08209174678859199).

Red-3 (stage `red3`): capture 3, hydrophone 1, frame 1, snapshot 1, 18 dB;
payload seed 300005; noise seed 10301005;

- capture path:
  /home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data/red_3.mat
- capture SHA-256:
  e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179
- payload SHA-256:
  9ea9714fc14c06ac45953888d0d09bd1b612fb94b253e64e02c660ca34e03501
- transmitted SHA-256:
  9436d9d2463c1736054a51ecab865524115b86c23f2da89e4c4ad8e326966446
- replayed SHA-256:
  d49a5c3df8ca25f4de49f22d03a1f4565b383e5fdc32e52a819c19e933125d8e
- noise SHA-256:
  54b503580c79283a48898eeb1393358cf31f3fb538fe2a362d11675a612a28f1
- received SHA-256:
  5143b67766bcfed912bc7898b9568bcd6d2e2dbc4637ba6fe9b984940993d9b3
- corrected SHA-256:
  60393af604d7eaf45d7e9a351cc960437966d67538c3410f60a0dbed9cb06929
- reference power: 0.66916965272700035
- noise power: 0.010605624272085902
- pilot-only acquisition candidates: 11; selected index: 6; selected CFO: 0.0;
  selected pilot score: 0.41038341306066151
- per-symbol pilot variances:
  0.41265267077838685, 0.46477942139647138, 0.44425803512494966,
  0.50511746022874671, 0.55567966299564253
- transmitted truth-word SHA-256:
  6907d7f019c87d4254abb350eea2f54733019016609a43d004b35934e658f7c6
- C0 raw ComplexF64-byte SHA-256:
  73a56e19a927615ee03632c76841292d332daec9b4805d8471b2d1e5cef2f272
- problem.y raw ComplexF64-byte SHA-256:
  e13b4ee5789326ecd1ebb7422a910cce0dce35a3ae61c14fa6a52948ef50883e

competitor set (each stage, ROBUST-XFER-001's rule):

1. Every one of the 1,790 single-message-bit neighbours, message positions
   761 through 2550. The identity parity structure induces 15 coded-bit flips
   for each.
2. General weight-four breadth: sort all single-message neighbours by the
   exact robust C0 gap, with message position as the tie-breaker; retain
   M = 400; enumerate every four-position subset whose CRC syndrome XOR is
   zero; sort by exact robust C0 gap and the position tuple; independently
   profile the lowest K = 50.
3. Legacy stress breadth: enumerate every CRC-syndrome-zero four-position
   subset of positions 761 through 2550 that contains position 2264; sort by
   exact robust C0 gap and the position tuple; independently profile the
   lowest K = 10. The label preserves the old stress direction and claims
   nothing about bit 2264 on these cases.

The exact C0 gaps use the registered delta and are unchanged by the prior: at
C = C0 the prior is the same constant for every word. The selection therefore
ranks the weight-four families by the robust C0 gap, as ROBUST-XFER-001 did;
the words hardest for the temporal objective after profiling may differ, and
claim (e) covers this. The selection algorithm and counts are frozen; their
measured values are not known at registration.
Every enumerated general and legacy robust C0 gap must be finite before either
family is ranked or selected. Every nonpositive-C0 weight-four competitor must
fit within its registered K and therefore be among the independently profiled
rows; otherwise the gate fails rather than increasing K. The general and
legacy selections contribute 60 registered rows; the full stage has 1,850
registered rows but need not have 1,850 unique words. The runner reports every
row's word hash, the general/legacy overlap hashes, the unique-word count and
a canonical digest of the sorted unique hashes.

stage order: `red2` first. `red3` runs only after a complete, intact `red2`
stage whose gate passed, with the same protocol and numerical identities; the
runner verifies this from the archived `red2` tables and completion before it
creates the `red3` directory. A `red2` failure of any class ends the attempt.

reductions (each stage, before any competitor breadth): with every precision
zero, the temporal profile of the truth must reproduce ROBUST-001's robust
profile bitwise (loss, channel, iteration count) and must not use the coupled
solve; at delta = Inf with every precision zero, the truth and the position-2264
canary profiles must reproduce RED-001's quadratic profiler bitwise in loss
and channel and finish in one channel solve. On `red2` the baseline robust
truth profile must reproduce ROBUST-XFER-001's recorded loss and channel hash
bitwise, and, immediately after the truth profiles and before any competitor
is scored under the temporal objective, the baseline profile of neighbour 1978
must reproduce its recorded loss bitwise (`xfer_reproduction.toml`). The
table's own profile of neighbour 1978 must agree with that early reproduction.

start-independence: The temporal loss obtained from the truth-profile start
and from C0 must agree within 1e-9 times the larger absolute loss (or one)
for the position-2264 canary and for the final closest temporal competitor
across all 1,850 registered rows.

registered numbers in the manifest: every constant the body uses (the
objective coefficients, the scale, the prior's anchor weight, the profile
tolerance and budget, the margins, the breadth counts, the frame layout
constants, the ROBUST-XFER-001 values and both cases' identities) is written
to each stage's manifest as `protocol` and must be equal across stages and
across a re-execution.

registered diagnostics (gating nothing): the per-pair prior record; the
truth's channel movement from C0 (total and per symbol) under the temporal and
the robust profiles; the truth's innovation per pair under both; the baseline
robust ordering of every row; the quadratic-plus-prior profiles named above;
the gap decomposition of every row into fit, anchor, smoothness and prior
terms.

execution:

- Julia 1.12.6, startup disabled;
- one Julia, BLAS, FFTW, OMP and OpenBLAS thread;
- Sonique commit 590347bb8fb09af2e8b4f8bd5d7322a411853a1e, clean at execution;
- JadeJcade HEAD 57599f73ead8fa6d968ca1525d2866eb3fca5eea on branch
  codex/r3-temporal-20261017;
- environment /tmp/jade-r3-parity-admm-temporal-001-env;
- result root
  /home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-001,
  which must not exist before the first `red2` execution and may hold only
  the stage directories named in the output layout afterwards.

Immediately before each launch, from the registered worktree, run the literal
external lock check:

    sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-001.sha256

The lock covers every file of the worktree's `experiments/current_routemap`
(except the lock itself), the seven `experiments/jade_red12` files, every
`src/*.jl` file, the three LDPC helper executables, `Project.toml`, the
environment's `Project.toml` and `Manifest.toml`, the eight Sonique runtime
files, the fourteen JadeCore files and the two captures. The runner repeats
that exact command during preflight, requires every registered `OK` line and
no stderr, and archives the lock, its digest and the captured check output
under `<stage>/provenance/` before measured work. The external prelaunch
transcript remains the independent launch record.

The measured commands are, in this order and each at most once (plus the one
pre-marker re-execution of the exception rule):

    OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
    SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004
    /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
    --startup-file=no
    --project=/tmp/jade-r3-parity-admm-temporal-001-env
    experiments/current_routemap/run_joint_cbz_temporal_001.jl red2

and the same command with `red3`.

## Gates

Prerequisites and numerical gates (each stage):

- all frozen source, protocol, environment, checkout, Sonique, case, graph,
  seed, waveform and sample hashes match;
- the JadeJcade and JadeCore LDPC helper executables used by graph
  construction match their independent hashes and are archived with the
  loaded source closure;
- the transmitted word is regenerated, has valid fixed coordinates, zero LDPC
  syndrome and a valid CRC; construction invokes no decoder path;
- the prior is derived before the marker: four pairs, finite gains, finite
  positive precisions;
- the reductions pass; on `red2` the ROBUST-XFER-001 reproductions pass;
- the temporal truth profile is numerically valid;
- all 1,790 neighbour rows, 50 general rows and 10 legacy-stress rows exist;
  all profiled words are feasible, and all enumerated weight-four words are
  CRC valid;
- each of the 1,850 profiled competitors has a robust local C0 change that
  agrees with full recomputation within 1e-10 relative;
- every temporal profile is finite, converged, has relative coupled KKT at most
  1e-10, used the coupled solve, passes exact reevaluation and non-increase
  checks, and has weights in (0, 1];
- b equals the fixed hard word, z equals its parity replicas, u is zero, and
  their update counters remain zero in every profile;
- every nonpositive-C0 weight-four row is included in the registered K;
- both registered start-independence checks pass.

Primary ordering gate (each stage): for each registered competitor, with its
temporal profile numerically valid,

    truth_loss + 1e-10 max(1, abs(truth_loss), abs(competitor_loss))
      < competitor_loss.

The temporal truth must pass this inequality against all 1,850 competitors.
The baseline robust ordering and the quadratic-plus-prior ordering are
reported but do not determine the gate. On `red2` a pass therefore reverses
the recorded ordering against neighbour 1978; the runner records that
reversal explicitly and requires it before `red3`. Before `red3` the runner
also recomputes the `red2` ordering from the recorded losses and the recorded
truth loss, not from the recorded booleans, and requires the `red2` marker,
an intact output set, the same protocol numbers and the same numerical
identities.

failure classes: `ordering` when the truth profile is numerically valid and at
least one numerically valid competitor profile is at or below it, whatever
else failed; `prerequisite_or_numerical` otherwise. An ordering defeat takes
precedence over every other failed prerequisite.

## Exception rule

The preflight (environment, threads, project, JadeJcade path, Sonique
cleanliness and commit, worktree head, tracked files, card protocol, external
lock and every frozen identity) runs before any stage directory exists. A
preflight failure writes nothing and is not an attempt; the registered command
may be repeated after a fix that changes no frozen file.

A stage begins when its directory is created. Each stage writes the marker
`measured_work_started.toml` immediately before its first measured
computation, the zero-prior delta = Inf truth profile of the reduction. The
prior derivation precedes the marker: it is case-building, not scoring.

A case prerequisite that fails before the marker (the truth's layout,
feasibility or identity-parity structure, or a prior that cannot be derived)
is recorded in `prerequisite.toml` and `terminal_prerequisite_failure.toml`;
it is terminal and inconclusive, not an implementation failure, and the
runner refuses a re-execution of that stage.

Any other exception inside a stage before its marker is an implementation
failure, not a result. The stage records a failed completion with
`measured_work_started = false`, and one re-execution of that stage under this
ID is permitted, into `red2-2/` or `red3-2/`. The fix may change only the
harness files (`run_joint_cbz_temporal_001.jl`,
`dryrun_joint_cbz_temporal_001.jl`, `test_run_joint_cbz_temporal_001.jl`); the
protocol above and every numerical identity stay unchanged. The fix is
recorded in the frozen-identity section with a dated note, the tests and the
dry run are repeated, and the author asks the user before preparing it. The
runner enforces the one re-execution, the marker test and the identity rule:
on a re-execution it reads the failed stage's manifest and requires the same
numerical identities and the same protocol numbers (only harness identities
may differ); a failed stage without a manifest must hold no case-derived
record.

An exception after the marker is terminal for that stage and is classified by
the stop rule.

## Required pre-execution checks

Run on synthetic or arithmetic inputs, or on a generated clean frame, never on
a measured case:

- the prior rule, recomputed by hand from C0, the shared pilot carriers, the
  pilot-noise variances and the pilot variances on a three-symbol synthetic
  frame; its independence of the data carriers; the floor; the gain's phase
  on a simulated drift; a pure rotation gives a floored innovation and a
  frequency-selective change a measured one that grows with the change;
- the pilot-noise scaling N * noise_power / scale^2 against the empirical
  pilot-estimate noise over repeated noise draws on the synthetic frame;
- reduction: with every precision zero the temporal objective, surrogate,
  profile (from C0 and from a perturbed start) and joint solve reproduce
  ROBUST-001's bitwise; the coupled solve at zero precision equals the
  per-symbol solve to 1e-12;
- the prior term by hand; the coupled normal equations are Hermitian to
  rounding and their residual is the finite-difference gradient of the
  surrogate in the real and imaginary parts of random coefficients; the
  coupled solve zeroes that residual;
- the temporal profile reaches the same fixed point from C0 and from a
  perturbed start, with a non-increasing history, relative coupled KKT at most
  1e-10 and an exactly reproducible loss; its loss is never below the robust
  profile's; a stronger prior shrinks the fitted channel's innovation;
- one temporal joint update certifies both blocks and never increases J_T;
  the parity replicas stay in their polytopes;
- the runner constants, the seed rule, the Red-2 identities of
  ROBUST-XFER-001, the strict margin, the identity comparison, the Red-3
  authorization rule on fabricated stages (failed gate, non-reversed
  ordering, changed table, changed identities all refuse), the stage
  directories and the one permitted re-execution, the dry-run output guard,
  the absence of any receiver or bit-block call from the measured body, the
  prior derived before the marker and before any profile, the paired synthetic
  profile never updating b, z or u, the exact local C0 change, the weight-four
  enumeration against brute force; the failure classes; the
  winning-neighbour record; the re-execution rule on fabricated failed stages
  (changed numerical identity, changed protocol numbers, missing manifest with
  a case-derived record all refuse); the Red-3 authorization recomputing the
  ordering from losses and refusing a missing marker;
- the dry run `dryrun_joint_cbz_temporal_001.jl` runs, through
  `Base.invokelatest` on a generated clean frame of the registered modem
  (payload seed equal to the configuration seed plus 90,305, a clean delay
  channel), the complete registered `red3` body (prior, every truth profile,
  every neighbour and weight-four profile, the tables and the gate record) and
  the `red2` body up to its ROBUST-XFER-001 reproduction, which must fail on a
  clean frame after the marker and be recorded as such; the dry run asserts
  that failure and asserts that the `red3` body passed every numerical
  prerequisite with every temporal profile coupled. It must complete without
  exception and no computation may run on measured samples.

## Claim boundary

A `red2` pass establishes only that this prior reverses the recorded Red-2
ordering on a seen case. A `red3` pass establishes only that the registered
temporal objective ranks the transmitted word below the registered competitors
on one case blind to scoring. In addition:

- (a) the prior's form is post hoc: it was chosen after seeing the Red-1 and
  Red-2 failures of the quadratic and robust objectives, as disclosed above;
- (b) one blind case is one case; a research claim about the prior requires
  further blind cases (Red-4 is reserved) under separately registered
  attempts;
- (c) the strength rule floors at the anchor's variance, so a pair whose
  pilots show no innovation beyond the pilot noise, or only a common rotation,
  is coupled at anchor strength; the per-pair record says, for each pair,
  whether the innovation was measured or floored, and the ledger entry must
  state it;
- (d) a `red3` pass is weaker evidence for the prior when the baseline robust
  ordering also passes on Red-3; the baseline diagnostic is reported for this
  reason and the ledger entry must state it;
- (e) the competitor search is not exhaustive beyond the 1,790 neighbours and
  the two weight-four families, and the families are selected by the robust
  C0 gap, so the weight-four words hardest for the temporal objective after
  profiling need not be among them;
- (f) no receiver ran: a pass authorizes nothing but a separately registered
  receiver-operator card, which must specify a bit update that can complete
  (ROBUST-001's block is closed) with a fixed majorization or proximal rule,
  descent checks on the actual objective, the AWGN reduction and frozen
  budgets;
- (g) the footing is unequal: JADE, PEARL, CORAL and Bethe-CCCP never used
  this prior, so a pass is not evidence that R3C beats them;
- (h) the pilot-noise variance comes from the registered noise power through
  the FFT scaling, assuming unit-modulus corrections in acquisition; another
  proxy, transition or floor gives another strength; the rule is not tuned
  here and may not be tuned later under this ID;
- (i) runtime is diagnostic only.

It establishes no BER curve, general measured-channel performance, continuous
ADMM convergence, global optimality or practicality on this channel.

## Stop rule after failure or pass

Preserve every artifact and stop after the first failed stage.

- `red2`, `failure_class = "ordering"`: a numerically valid competitor profile
  is at or below the numerically valid truth under the temporal objective.
  This closes this prior, in this form and with this rule, as a fix for the
  per-word channel refit. It forbids a variant on C - C0, another transition,
  another noise proxy or floor, another strength, another case or a receiver
  under this hypothesis. The user then chooses between another objective
  hypothesis and the R1 fallback.
- `red2`, `failure_class = "prerequisite_or_numerical"`, or an exception after
  the `red2` marker: this execution is terminal and inconclusive about the
  ordering. It does not by itself close the prior; any repeat requires the
  user's explicit approval and a new registration that names the failed field.
- `red2` pass: no decision is made; the `red3` stage runs, once.
- `red3`, `failure_class = "ordering"`: a terminal negative blind result. This
  prior is closed for Route 3C with the same prohibitions as above, and the
  Red-2 reversal is recorded as a seen-case result only.
- `red3`, `failure_class = "prerequisite_or_numerical"`, or an exception after
  the `red3` marker: terminal and inconclusive; a repeat requires the user's
  explicit approval and a new registration naming the failed field; the Red-2
  result stands as a seen-case result.
- `red3` pass: report the two-case result and stop before any receiver. A
  receiver operator, if the user authorizes one, is a new card; Red-4 remains
  reserved for the next blind gate.

None of these may be reopened by changing the prior's rule, the scale, M, K,
the competitor families, rho, budgets or tolerances, or by rerunning under a
new ID, without new contradicting evidence. The only re-executions are the
pre-marker ones of the exception rule. Record the terminal result in the
attempt ledger before proposing another method.

## Frozen output layout

result root: `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-001`
(must not exist before `red2`). It may hold `red2/` and, under the exception
rule, `red2-2/`; after a `red2` pass it adds `red3/` and, under the exception
rule, `red3-2/`. Each stage directory is created before any measured
computation and holds archived sources (`source/`), `environment/`,
`provenance/`, `manifest.toml`, `prior.toml`, `prerequisite.toml`,
`measured_work_started.toml`, `xfer_reproduction.toml`, `truth_weights.csv`,
`profiled_truth_temporal_channel.bin`, `profiled_truth_robust_channel.bin`,
`neighbours.csv`, `general_quads_C0.csv`, `legacy_2264_quads_C0.csv`,
`enumeration.toml`, `competitors.csv`, `unique_word_hashes.csv`,
`word_identities.toml`, `start_independence.toml`,
`quadratic_prior_diagnostics.toml` and `completion.toml`; a pre-marker case
prerequisite failure adds `terminal_prerequisite_failure.toml`; an exception
writes a failed completion.

## Review before freezing

Three independent adversarial reviews (the prior's mathematics, the
pre-registration logic, the runner's code) were run on the draft card and
code. They reported: a pilot-noise proxy (the registered pilot variance) that
measures interpolation error rather than noise and would have floored the
rule on every pair of both cases by construction; a per-coefficient reading
of the "never more certain than the anchor" statement that holds only per
pair; a failure class that let an ordering defeat be reported as a
prerequisite failure; a harness-only identity rule not enforced for a
re-execution of the first stage; frozen numbers held in the harness file
without a cross-stage comparison; a Red-2 neighbour reproduction checked only
after the whole Red-2 table; a Red-3 authorization that trusted recorded
booleans and did not require the marker; a Red-2 identity (neighbour 1978)
selecting a Red-3 diagnostic word; a pre-marker case prerequisite failure
classed as an implementation failure; a dry run that recorded but did not
assert its expected failure; a disclosure that overstated what was unknown at
registration (the floors follow from the registered variances); a profile
"coupled" flag taken from the configuration instead of the solver; a coupled
KKT normalization looser per symbol than ROBUST-001's; the diagonal-slot and
gain-unit details of the rule left unstated; and freeze-time placeholders.
Each is addressed in this card and the frozen files. The code review traced
both measured paths without finding a runtime defect and estimated the
coupled profiles at one to one and a half hours per stage.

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
