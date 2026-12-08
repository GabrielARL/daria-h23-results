# Experiment card: R3-PARITY-ADMM-TEMPORAL-RED4-001

attempt ID: R3-PARITY-ADMM-TEMPORAL-RED4-001

registration state: Everything before the heading Frozen execution identities
is the protocol. It is frozen before any temporal, robust or quadratic
objective value, any ranking and any prior derivation is computed on the Red-4
case. The runner verifies the SHA-256 of that text and every implementation,
environment and authorization identity before it creates the stage directory.

authorization: On 17 October 2026 the user approved: if the RECEIVER-001
anchor passes, freeze two separate Red-4 cards before inspecting any Red-4
objective score, the unchanged temporal ranking gate and a contingent receiver
with the frozen operator, and run the receiver only if the ranking gate
passes. The anchor passed (R3-PARITY-ADMM-TEMPORAL-RECEIVER-001 `red2`,
completion SHA-256 `9d57d37a...`, 47 certified updates to the transmitted
word). This card is the ranking gate. Its authorization is TEMPORAL-001's
completed `red2` and `red3` stages and RECEIVER-001's completed `red2` stage,
all verified intact by the runner. Its companion,
R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001, is registered and frozen after this
card and runs only on this card's pass.

classification: The TEMPORAL-001 objective and ranking protocol, unchanged,
on one more case. Nothing in the objective, the prior rule, the profile
protocol, the competitor set or the gate changes. The measured body is
TEMPORAL-001's `ranking_body`, byte-identical, in its file frozen at its
TEMPORAL-001 hash. This card adds the Red-4 case, its own preflight,
authorization, manifest and stop rule, and restates five descriptive keys of
the completion for Red-4 (listed under Protocol fingerprint). It is not a new
objective, not a solver, and runs no receiver.

blindness and admissibility disclosure: Red-4 (red_4.mat, capture 4,
hydrophone 1, frame 1, snapshot 1, p075 at 18 dB) has prior receiver outputs
elsewhere (the JADE and Jcade runs of 9 October 2026 on red4), so it is not
claimed globally unseen. It is blind to scoring under every Route 3C
objective and to the RECEIVER-001 operator: before this protocol was frozen
the case was identified and hashed by metadata and pilot-only reconstruction
(acquisition, C0, observations) on 17 October 2026, after the RECEIVER-001
anchor completed, and no robust, quadratic or temporal objective value, no
truth-versus-competitor ranking, no prior derivation and no receiver update
was computed on it. The prior's rule has never been evaluated on the archived
C0 of Red-4; its gains, raw innovations and pilot-noise variances are computed
at run time and have not been computed at registration (the pilot-noise
variances are implied by the registered noise power). The floors are implied by the
registered pilot variances: Red-4 pairs 0.0840, 0.0840, 0.0826, 0.0826 (in
the scaled channel units; the anchor's variance of the pair), smaller than
Red-2's and Red-3's because Red-4's pilot variances (0.319 to 0.336) are
smaller. Red-4's pilot score is 0.296 against Red-3's 0.410. No result from
Red-2 or Red-3 chooses a Red-4 competitor after the fact: the competitor set
is TEMPORAL-001's registered rule. TEMPORAL-001's Red-3 stage did not
discriminate between the temporal and the robust objectives (both passed);
whether Red-4 discriminates is recorded as a diagnostic, not a gate.

## One active hypothesis

Under the TEMPORAL-001 objective J_T on the Red-4 case, with the prior derived
by the registered rule from Red-4's pilots alone, the transmitted codeword is
strictly below every one of the 1,850 registered competitor words after
per-word coupled channel profiling: all 1,790 minimum-weight (coded weight 15)
neighbours and the 60 registered weight-four competitors (50 general, 10
legacy-2264 stress), by TEMPORAL-001's strict-ordering margin.

A pass does not say that the objective ranks the truth first among all
codewords, that a receiver reaches it, or that the prior transfers beyond this
case. A pass authorizes exactly one thing: the contingent receiver card.

## Mechanism fingerprint

Identical to TEMPORAL-001's (see its card): the banded complex channel C over
five OFDM symbols, ROBUST-001's pseudo-Huber data fit at `delta = 0.926` with
expected-variance weight 1.0, anchor 4.0 / v_s, smoothness 0.2, `beta = 0.8`,
`rho = 3.0`, plus the cross-symbol prior
`T(C) = sum_s p_s sum_{slot,k} |C[slot,k,s+1] - a_s C[slot,k,s]|^2` with the
pilot least-squares gain a_s and precision
`p_s = 1 / max(raw_s - noise_s, max(v_s, v_{s+1}) / 4)`, noise from the
registered noise power through the unnormalized FFT; the coupled five-symbol
sparse Cholesky channel block; exact per-word profiling to a relative KKT
residual of 1e-10 within TEMPORAL-001's iteration budget, each row also
profiled under the unchanged robust objective as the baseline diagnostic.

excluded operations: no receiver, no BP or min-sum call, no candidate
selection, no change of any registered number.

mechanism key: TEMPORAL-001 objective and ranking protocol, unchanged;
Red-4 blind ranking gate; authorizes the contingent receiver only.

## Anti-circularity comparison

closest retained attempt: R3-PARITY-ADMM-TEMPORAL-001 stage `red3` (the same
body on Red-3, passed with minimum temporal gap +4.3155, where the robust
baseline also passed with +4.1423).

only differences: the case (Red-4 instead of Red-3); the five restated
descriptive keys; the authorization (which now includes RECEIVER-001's
anchor); the stop rule (a pass authorizes the contingent receiver instead of
"stop before any receiver").

classification under the route skill: a further blind ranking gate for the
registered objective, as TEMPORAL-001's ledger entry named as the next
objective-level test. It does not reopen any closed attempt.

disclosure: the decision to test Red-4 was made before any Red-4 value was
computed, as the user's approved sequence required; the case follows the
registered selection rule (the next capture after the seen ones in file
order).

## Protocol fingerprint

case: capture 4, hydrophone 1, frame 1, snapshot 1, 18 dB, payload seed
400005, noise seed 10401005, with these identities asserted by TEMPORAL-001's
frozen `reconstruct_case`: capture SHA-256
`115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa`
(191,566,442 bytes), payload `89e62ce8...`, transmitted `531133d1...`,
replayed `8896b882...`, noise `927cd2c4...`, received `355a1264...`,
corrected `956fd1fe...`, reference power `0.74506694652382266`, noise power
`0.011808515314733949`, 11 acquisition candidates with index 6 selected (CFO
0, pilot score `0.29556052443186898`), pilot variances `0.31929312603518784,
0.33597559632763851, 0.32835078671767215, 0.33035243702695183,
0.32543917485262031`, truth word SHA-256
`0236c0c63bb80a615f330a4e853ac60af9f0d1c00ac011f3ccfe5410165b6ccf`, C0
`d86b79d0b79bcb9f5efd5a79a9002abed8a00e4c2c29f423f351feaf511a9516`,
observations `996e23da36e24e6d1531810ec812dfd80df5488370fedd56fda6211e38507e38`,
760 fixed coordinates, channel dimensions 3 x 1024 x 5, 15,280 active
responses, 76 shared pilots per symbol.

authorization identities: TEMPORAL-001 `red2/completion.toml` SHA-256
`3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a` and
`red3/completion.toml` SHA-256
`da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231` (both
`gate_passed = true`, `failure_class = none`, `receiver_run = false`; red3
`objective_blind_to_scoring = true` with minimum temporal gap
`4.3154990831926625`); RECEIVER-001 `red2/completion.toml` SHA-256
`9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2`
(`gate_passed = true`, both gates passed, `seen_case = true`, 47 updates).
The runner verifies these, every output hash the three completions declare,
that TEMPORAL-001's frozen numerical identities are unchanged here, and that
TEMPORAL-001's registered protocol numbers equal this runner's.

the measured body: `TEMPORAL001Runner.ranking_body(stage, case)` with the
measured marker, exactly as TEMPORAL-001's `red3` stage ran it: the prior
derived from pilots and C0 before any word is scored; the zero-prior and
delta = Inf reductions on the truth and the position-2264 canary; the truth's
temporal, robust and quadratic-plus-prior profiles; the 1,790 neighbours'
exact C0 changes and both profiles; the weight-four enumeration, selection
(M = TEMPORAL-001's, K = 50 general and 10 legacy) and both profiles; the
start-independence checks; the quadratic-plus-prior diagnostics; the strict
ordering. The XFER-001 reproduction and winning-neighbour checks are Red-2
only and record themselves as inapplicable, as on Red-3.

descriptive overrides (`annotate!`, after the body returns, originals kept
under `descriptive_overrides`): `classification` (names Red-4);
`objective_blind_to_scoring` (the frozen body sets it only for the stage named
`red3`; it is true for this case by the disclosure above);
`next_stage_authorized` and `receiver_authorized` (equal to `gate_passed`: a
pass authorizes the contingent receiver card); `stop_rule` (this card's text).
Added keys: `descriptive_overrides`, `contingent_receiver_attempt_id`,
`baseline_fails_on_this_case` (the negation of the robust baseline's strict
ordering diagnostic) and `jade_jcade_receiver_runs_disclosed`. No gate,
prerequisite, ordering, profile or numerical key is overridden; the tests
check this on fabricated records.

registered numbers: TEMPORAL-001's protocol record with every number
unchanged (delta 0.926, anchor 4.0, smoothness 0.2, beta 0.8, rho 3.0,
profile KKT 1e-10 and iteration budget, start-independence and local-change
tolerances, strict ranking margin, 1,790 neighbours, M, K = 50, legacy bit
2264 with K = 10) and its `cases` entry holding Red-4 alone, plus this card's
identity, the three authorization hashes and the list of restated keys,
written to the manifest as `protocol`. The contingent receiver card compares
the completion's case record on the frozen `case_record` key names (`capture,
capture_name, hydrophone, frame, snr_db, payload_seed, noise_seed,
capture_sha256, truth_word_sha256, C0_sha256, observations_sha256, variances,
noise_power`).

execution: as TEMPORAL-001's (Julia 1.12.6, one thread each, Sonique commit
`590347bb...` clean, JadeJcade HEAD `57599f73...` on branch
`codex/r3-temporal-20261017`, environment
`/tmp/jade-r3-parity-admm-temporal-001-env`); result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001`,
which must not exist before the first `red4` execution. Immediately before
the launch, from the registered worktree:

    sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256

The lock covers the worktree's `experiments/current_routemap` files except
the lock itself and the five files of the contingent receiver card (which is
frozen after this card and whose own lock covers this card's files), the
seven `experiments/jade_red12` files, every `src/*.jl` file, the three LDPC
helper executables, `Project.toml`, the environment's `Project.toml` and
`Manifest.toml`, the eight Sonique runtime files, the fourteen JadeCore
files, the Red-4 capture and the three authorization completions. The runner
repeats the command during preflight and archives the lock and the check
output under `red4/provenance/`. The runner's preflight also requires the
directory's file set to equal the registered set of both cards.

The sole measured command is:

    OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
    SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004
    /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
      --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env
      experiments/current_routemap/run_joint_cbz_temporal_red4_001.jl red4

freeze and launch order: this card is frozen first (its identities, runner
hashes and lock); the contingent receiver card is frozen second (its runner
then holds this card's protocol and canonical hashes and its lock covers this
card's files; its freeze writes only its own five files, which are outside
this lock); then this card's post-freeze checks, then the contingent card's;
then this stage is launched; the contingent stage is launched only on this
stage's pass.

## Gates

TEMPORAL-001's, unchanged, as its card states them for a ranking stage:

Prerequisites (before the marker; a failure is terminal and inconclusive,
recorded in `terminal_prerequisite_failure.toml`, no re-execution): the case
reconstructs with every asserted identity (a reconstruction failure writes
the terminal marker alone); the layout and identity-parity structure checks
pass; the transmitted word regenerates to its registered hash and is LDPC-
and CRC-valid; the prior derives with four finite positive precisions.

After the marker, each a prerequisite of the gate (a failure is a
`prerequisite_or_numerical` failure class): the zero-prior and delta = Inf
reductions bitwise; the truth's temporal profile numerical; every profile
numerical and coupled; every registered word feasible; the local C0 changes
exact; the enumeration prerequisites; the start-independence checks; the
construction decoder audit zero; no receiver state updated.

Ranking gate: the truth strictly below every one of the 1,850 rows under the
temporal objective by the registered margin. An ordering defeat on a
numerically valid row is the `ordering` failure class and takes precedence.

`gate_passed = true` only if every prerequisite and the ranking gate pass.
The robust baseline's ordering is recorded as a diagnostic and gates nothing.

## Exception rule

The preflight runs before any stage directory exists; a preflight failure
writes nothing and is not an attempt. The stage begins when its directory is
created; the marker is written by the frozen body immediately before the
first measured computation. A prerequisite failure before the marker is
terminal (class `terminal case prerequisite failure before measured work`).
Any other exception before the marker is an implementation failure (class
`implementation failure before measured work`) and permits one re-execution
into `red4-2/` that may change only the harness files
(`run_joint_cbz_temporal_red4_001.jl`, `dryrun_joint_cbz_temporal_red4_001.jl`,
`test_run_joint_cbz_temporal_red4_001.jl`), with the failed stage's manifest
required to hold the same numerical identities and protocol numbers, the fix
recorded in the frozen-identity section with a dated note, the tests and the
dry run repeated, and the user asked before preparing it. Such a `red4-2`
re-execution changes this card's harness identities and lock, which the
contingent receiver card pins: that card must then be re-frozen (its lock and
its copies of this card's harness hashes, with a dated note in its
frozen-identity section; the protocol text of both cards unchanged) before it
runs, and the user asked. The runner refuses any execution while a terminal
marker exists in any stage directory; a completed stage, a failed stage after
the measured marker, or an existing `red4-2` refuses too. An exception after
the marker is terminal (class `terminal exception after measured work
started`) and is classified by the stop rule.

## Required pre-execution checks

Run on fabricated records or a generated clean frame, never on a measured
case:

- the runner constants and the Red-4 identities (seeds by the registered
  rule, distinct from Red-2's and Red-3's, the noise power implied by the
  reference power and 18 dB); the frozen-file sets; TEMPORAL-001's runner at
  its frozen hash; the protocol record carrying TEMPORAL-001's numbers
  unchanged;
- the authorization verification on the live records and on fabricated
  ones (a failed Red-3 gate, a failed anchor, a changed registered value, a
  non-blind Red-3 record, a changed completion hash, a changed output,
  changed protocol numbers all refuse);
- this card's re-execution rule on fabricated stages; the three failure
  classes from the markers; the stage admission on fabricated result roots
  (fresh root, completed stage, failed stage after the marker, failed stage
  before the marker yielding `red4-2`, an existing `red4-2`, a terminal
  marker, a stray entry) and the reconstruction marker on a failing
  reconstruction;
- the annotations on fabricated completions: only the five descriptive keys
  change, the originals are kept, the gate and every numerical key are
  untouched for a pass, an ordering defeat and an inconclusive failure; the
  stop-rule texts; a record lacking a frozen-body key is refused;
- the measured body calls the frozen `ranking_body` exactly once and holds
  no decoder, selection, profile or solver call; the annotation assigns no
  gate or numerical key; no Red-4 objective value appears in the harness or
  the card;
- the dry-run output guard;
- the dry run `dryrun_joint_cbz_temporal_red4_001.jl`: the complete stage
  body on a generated clean frame under a Red-4-shaped specification (the
  same clean frame TEMPORAL-001's and RECEIVER-001's dry runs used), every
  gate passing, the 1,850 rows profiled, every annotation present.

After freezing: the card parser, the independent locks, the external lock
(entry count and path set), the read-only preflight.

## Claim boundary

A pass establishes only that the frozen temporal objective ranks the
transmitted Red-4 word strictly first among the registered competitors on
this one frame, scored blind. In addition:

- (a) the registered competitors are the 1,790 minimum-weight neighbours and
  60 weight-four words, not all codewords;
- (b) one blind case is one case; with Red-3 it makes two blind passes, not
  a rate;
- (c) whether the robust baseline also passes is a diagnostic: if it does,
  Red-4 does not discriminate between the objectives, as Red-3 did not, and
  the causal evidence for the prior stays the seen Red-2 reversal;
- (d) runtime is diagnostic only;
- (e) the pass authorizes the contingent receiver card and nothing else: no
  receiver claim is made here;
- (f) the restated descriptive keys change no number; the frozen body's
  original values are archived in the completion.

## Stop rule after failure or pass

- An ordering defeat (a numerically valid competitor at or below the
  numerically valid truth under the temporal objective): terminal negative
  result on a blind case. The frozen prior is closed for this registration;
  no tuning of its rule, scale, M, K, budgets or tolerances; no other case;
  the contingent receiver does not run and its card is recorded as not run.
  The user chooses what follows.
- A prerequisite or numerical failure: terminal and inconclusive; no rerun;
  the contingent receiver does not run; a repeat requires the user's
  explicit approval and a new registration naming the failed field.
- A pass: record the result and stop. The contingent receiver card
  R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001, frozen before this stage ran,
  may then run under its own protocol. Whether the baseline also passed is
  recorded with the result.

None of these may be reopened by changing a frozen number or by rerunning
under a new ID without new contradicting evidence. Record the result in the
attempt ledger before proposing another method.

## Frozen output layout

result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001`
(must not exist before the first `red4` execution). It holds `red4/` and,
under the exception rule, `red4-2/`. The stage directory holds `source/`,
`environment/`, `provenance/`, `manifest.toml`, and TEMPORAL-001's stage
outputs (`prior.toml`, `prerequisite.toml`, `measured_work_started.toml`,
`profiled_truth_temporal_channel.bin`, `profiled_truth_robust_channel.bin`,
`xfer_reproduction.toml`, `truth_weights.csv`, `neighbours.csv`,
`general_quads_C0.csv`, `legacy_2264_quads_C0.csv`, `enumeration.toml`,
`competitors.csv`, `unique_word_hashes.csv`, `word_identities.toml`,
`start_independence.toml`, `quadratic_prior_diagnostics.toml`) and
`completion.toml`; a pre-marker prerequisite failure adds
`terminal_prerequisite_failure.toml`; an exception writes a failed completion.

## Review before freezing

One independent adversarial review on 17 October 2026, before the freeze,
with the companion card reviewed in parallel; every finding and its
disposition:

- Blocking (in the companion): the contingent receiver compared the ranking's
  case record on a key named `y_sha256`, which the frozen `case_record`
  writes as `observations_sha256`; a genuine pass would have been refused.
  Applied in the companion: the frozen key names, with the comparison also
  run on the record the frozen body writes for a generated clean frame; this
  card now lists the compared keys.
- A `red4-2` harness re-execution of this card changes identities the
  companion pins. Applied: the exception rule says the companion must be
  re-frozen (lock and copies of this card's harness hashes, dated note,
  protocol text unchanged) before it runs; mirrored in the companion.
- The freeze and launch order was implied, not stated. Applied: stated under
  the sole measured command.
- The result-root admission logic and the reconstruction marker sat inside
  `run_stage` and were untested. Applied: factored into `admit_stage` and
  `reconstruct_or_mark`, tested on fabricated roots and a failing
  reconstruction.
- The protocol record's `cases` entry holds Red-4 alone, not TEMPORAL-001's
  cases plus Red-4. Applied: the card says so and the test checks it.
- Pilot-noise variances are implied by the registered noise power, so "not
  known at registration" overstated. Applied: "not computed".
- The harness scan for Red-4 values covered one pattern and not the card.
  Applied: more patterns, the card included.
- Noted, no change: the stage-name branches of the frozen body for `red4`
  (XFER reproduction and winner checks inapplicable, `seen_case = false`,
  the flags and strings this card restates) are disclosed; the capture byte
  count is asserted by TEMPORAL-001's frozen constant; the external lock will
  hold 80 entries; the environment in `/tmp` is in the lock, so a reboot
  requires a byte-identical rebuild before launch.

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
`run_joint_cbz_temporal_red4_001.jl` SHA-256: `14a3461756e85cddedc053ab622812b9c733b941463550d4504beb4549b53069`
`test_run_joint_cbz_temporal_red4_001.jl` SHA-256: `26ecf3b3121d0a448571b038c66fa0e32e0f1f693af77eb22fe860fe1ecf17c5`
`dryrun_joint_cbz_temporal_red4_001.jl` SHA-256: `d7ab61152c6759572a2963dc99f04e936fb723ff0a6d1ef0a608fa4fbc76b770`
