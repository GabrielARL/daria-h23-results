# Experiment card: R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001

attempt ID: R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001

registration state: Everything before the heading Frozen execution identities
is the protocol. It is frozen before any temporal, robust or quadratic
objective value, any ranking, any prior derivation and any receiver update is
computed on the Red-4 case, and before the Red-4 ranking card runs. The runner
verifies the SHA-256 of that text and every implementation, environment and
authorization identity before it creates the stage directory, and refuses to
run unless the Red-4 ranking gate has passed.

authorization: On 17 October 2026 the user approved: if the RECEIVER-001
anchor passes, freeze two separate Red-4 cards before inspecting any Red-4
objective score, and run the receiver only if the ranking gate passes. The
anchor passed (R3-PARITY-ADMM-TEMPORAL-RECEIVER-001 `red2`, completion
SHA-256 `9d57d37a...`, 47 certified updates to the transmitted word). This
card is the contingent receiver. Its authorization is (1) RECEIVER-001's
completed `red2` stage and TEMPORAL-001's completed `red2` and `red3` stages,
verified by frozen hash, and (2) the Red-4 ranking card
R3-PARITY-ADMM-TEMPORAL-RED4-001's completed `red4` stage with
`gate_passed = true`, verified by content at run time because it completes
after this card is frozen (its card protocol hash and runner canonical hash
are frozen here).

classification: RECEIVER-001's operator, unchanged, on one blind case. The
objective, its prior rule, the channel block, the majorized bit block, the
parity layer, the initialization, the exit rule, the budget and every
tolerance are RECEIVER-001's. The measured body is RECEIVER-001's
`anchor_body`, byte-identical, in its file frozen at its RECEIVER-001 hash.
This card adds the Red-4 case, the ranking authorization, its own preflight,
manifest and stop rule, and restates four descriptive keys and one nested key
of the completion for Red-4 (listed under Protocol fingerprint). It is the
first receiver evaluation under the joint objective on a case blind to the
objective's scoring and to the operator.

blindness and admissibility disclosure: Red-4 (red_4.mat, capture 4,
hydrophone 1, frame 1, snapshot 1, p075 at 18 dB) has prior receiver outputs
elsewhere (the JADE and Jcade runs of 9 October 2026 on red4), so it is not
claimed globally unseen. It is blind to scoring under every Route 3C
objective and to the RECEIVER-001 operator at this card's freeze: the case
was identified and hashed by metadata and pilot-only reconstruction on
17 October 2026 after the RECEIVER-001 anchor, and no objective value,
ranking, prior derivation or receiver update was computed on it before both
Red-4 cards were frozen. By the time this card runs, the ranking card will
have scored the registered competitor set on Red-4; that ranking selects no
word for the receiver, which starts from RED-001's initialization and accepts
only by the frame CRC, and this card's runner reads from the ranking only its
completion flags, its case record, its manifest identities and its prior
record (for the bitwise reproduction prerequisite); no ranking score enters
this card's runner, manifest or completion (the ranking's records are archived
whole under `provenance/ranking/`). RECEIVER-001's `XFER_WINNING_NEIGHBOUR`
diagnostics (distance to the word with message bit 1978 flipped) are Red-2
specific; on Red-4 they are recorded by the frozen body and marked
inapplicable. The contingency is one-directional: a ranking failure means
this card never runs and is recorded as not run; a ranking pass does not
predict this card's outcome.

## One active hypothesis

Under the TEMPORAL-001 objective on the Red-4 case, from RED-001's
initialization, the RECEIVER-001 receiver with the majorized bit block returns
the transmitted codeword as its first valid word, accepted by the frame CRC,
within 200 updates, with every update certified by its descent and
stationarity checks.

A pass does not say that the operator decodes other frames, that it decodes
within a time bound, or that the global minimizer was reached. It says that
on one measured frame blind to the objective's scoring and to the operator,
the joint objective's registered winner was the transmitted word and the
operator reached it.

## Mechanism fingerprint

Identical to RECEIVER-001's (see its card): the TEMPORAL-001 objective J_T
(ROBUST-001's pseudo-Huber fit at `delta = 0.926`, expected-variance weight
1.0, anchor 4.0, smoothness 0.2, `beta = 0.8`, `rho = 3.0`, the cross-symbol
prior with pilot-derived gains and precisions); one update is w -> Gershgorin-
majorized closed-form Jacobi bit block on the half-quadratic surrogate -> w ->
coupled five-symbol exact channel block -> parity-polytope consensus with
persistent scaled duals; certificates on every update (surrogate and
augmented-objective non-increase at frozen duals after the bit block, 1e-10
relative; coupled channel KKT at most 1e-10 and the same non-increase after
the channel block; consensus run); RED-001's initialization; exit on the first
LDPC-valid word with valid fixed coordinates that passes the frame CRC-16,
which never enters the objective; at most 200 updates. The prior derived on
the case must equal the gains and precisions recorded in the Red-4 ranking's
`prior.toml` bitwise; this is a prerequisite.

excluded operations: no BP, normalized-min-sum or decoder-derivative call; no
candidate selection among words; no restart; no change of weights, scale,
budget or tolerance during the run; no use of any ranking score.

mechanism key: TEMPORAL-001 objective, coupled exact channel block,
Gershgorin-majorized closed-form Jacobi bit block, exact check-local parity
projections with persistent scaled duals, CRC exit; Red-4 blind contingent
receiver evaluation.

## Anti-circularity comparison

closest retained attempt: R3-PARITY-ADMM-TEMPORAL-RECEIVER-001 `red2` (the
same operator on the seen Red-2 case: 47 certified updates to the transmitted
word, first valid word CRC-accepted).

only differences: the case (Red-4, blind, instead of the seen Red-2); the
authorization (the Red-4 ranking gate instead of TEMPORAL-001's Red-2 gate);
the five restated descriptive keys; the stop rule (a pass is a blind
one-frame end-to-end decode instead of seen-case reachability).

classification under the route skill: the blind end-to-end evaluation that
the user's map names as the test of requirement 2 ("no objective-blind
measured case has passed ranking and then decoded"). One frame answers it for
one frame.

disclosure: the operator was frozen and run on Red-2 before any Red-4 value
existed; nothing about it was chosen with Red-4 in view. The dry run used a
generated clean frame only.

## Protocol fingerprint

case: capture 4, hydrophone 1, frame 1, snapshot 1, 18 dB, payload seed
400005, noise seed 10401005, with the identities registered in the Red-4
ranking card (capture SHA-256 `115ac3d1...`, payload `89e62ce8...`,
transmitted `531133d1...`, replayed `8896b882...`, noise `927cd2c4...`,
received `355a1264...`, corrected `956fd1fe...`, reference power
`0.74506694652382266`, noise power `0.011808515314733949`, 11 acquisition
candidates with index 6 selected, pilot variances `0.31929312603518784,
0.33597559632763851, 0.32835078671767215, 0.33035243702695183,
0.32543917485262031`, truth word `0236c0c6...`, C0 `d86b79d0...`,
observations `996e23da...`), reconstructed by TEMPORAL-001's frozen code and
asserted. The runner holds the same literals and the test proves them equal to
the ranking runner's; the preflight compares them with the ranking
completion's case record.

authorization identities: RECEIVER-001 `red2/completion.toml` SHA-256
`9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2`
(`gate_passed = true`, both gates passed, `seen_case = true`, 47 updates,
registered protocol numbers equal to this runner's); TEMPORAL-001
`red2/completion.toml` `3a037dc1...`, `red2/prior.toml` `16c2bec8...`,
`red3/completion.toml` `da6315ec...` (RECEIVER-001's own authorization,
verified by RECEIVER-001's frozen code). The Red-4 ranking: the completed
`red4` (or `red4-2`) stage under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001`
with `attempt_id = R3-PARITY-ADMM-TEMPORAL-RED4-001`, `status = complete`,
`gate_passed = true`, `ranking_gate_passed = true`, `failure_class = none`,
`objective_blind_to_scoring = true`, `seen_case = false`,
`receiver_run = false`, `next_stage_authorized = true`,
`receiver_authorized = true`, `contingent_receiver_attempt_id` equal to this
card's ID, `stage` and `case_stage` naming the stage, a case record equal to
this registration under the frozen `case_record` key names
(`observations_sha256` for the observation hash), every declared output hash
intact, a manifest at HEAD `57599f73...` whose card protocol hash and card
file hash equal the ranking card frozen here and whose frozen identities (the
ranking runner included) are frozen here at the same values, and a
`prior.toml` that becomes this stage's expected prior. The ranking card's
protocol hash and its runner's canonical hash are constants of this runner,
filled at the freeze after the ranking card's own freeze. If the ranking is
re-executed into `red4-2` with changed harness files under its own exception
rule, that stage's identities differ from the ones frozen here and this
card's preflight refuses; this card must then be re-frozen (its lock and its
copies of the ranking card's harness hashes, with a dated note in its
frozen-identity section; the protocol text of both cards unchanged) before it
runs, and the user asked. The pin is not relaxed.

the measured body: `TEMPORALRX001Runner.anchor_body(stage, case, warm;
expected_prior)` with the measured marker, exactly as RECEIVER-001's `red2`
stage ran it (prior derivation and bitwise reproduction, prerequisites,
marker, the timed candidate solve, `candidate.bin` serialized before any other
computation, the JADE reporting control on the same corrected samples, the
evaluation against the regenerated transmitted word, the numerical and
correctness gates, the per-update table, the post-run profiles when the word
is wrong), after RECEIVER-001's `warmup` on a generated clean frame.

descriptive overrides (`annotate!`, after the body returns, originals kept
under `descriptive_overrides`): `classification` (names Red-4); `seen_case`
(false); `receiver_authorized_by` (names both authorizations); `stop_rule`
(this card's text); `case.selection_rule` (the registered Red-4 rule instead
of RECEIVER-001's seen-case rule). Kept at the frozen body's value:
`transfer_claimed` (false). Added keys: `descriptive_overrides`,
`failure_mode` (a reading of the frozen body's own fields, one of nine
strings: `none`; `prerequisite failure before the solve`, unreachable through
the stage body because the frozen body throws on a prerequisite failure and
the failure record classifies it; `numerical failure: <reason>`; `numerical
gate failed after a completed solve`; `a wrong word passed the CRC and was
returned`; `the transmitted word was returned after an earlier valid word
failed the CRC`; `an accepted word was not the returned word`; `the update
budget was exhausted without a CRC-accepted word`; `the solve ended without a
CRC-accepted word`; else `correctness gate failed`),
`blind_end_to_end_decode_one_frame` (equal to `gate_passed`),
`xfer_winning_neighbour_diagnostic_applicable` (false) and
`jade_jcade_receiver_runs_disclosed`. No gate, prerequisite, evaluation,
trace or numerical key is overridden; the tests check this on fabricated
records and on a generated clean frame against the frozen body's own
record.

registered numbers: RECEIVER-001's protocol record, unchanged (TEMPORAL-001's
numbers, 200 updates, channel KKT 1e-10, non-increase 1e-10 relative, replica
tolerance 1e-10, the initialization and exit rules), plus this card's case
record, the ranking card's protocol and canonical hashes and the anchor's
completion hash, written to the manifest as `protocol`.

execution: as RECEIVER-001's (Julia 1.12.6, one thread each, Sonique commit
`590347bb...` clean, JadeJcade HEAD `57599f73...` on branch
`codex/r3-temporal-20261017`, environment
`/tmp/jade-r3-parity-admm-temporal-001-env`); result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001`,
which must not exist before the first `red4` execution. Immediately before
the launch, from the registered worktree:

    sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256

The lock covers every file of the worktree's `experiments/current_routemap`
(except the lock itself; the Red-4 ranking card's five files included), the
seven `experiments/jade_red12` files, every `src/*.jl` file, the three LDPC
helper executables, `Project.toml`, the environment's `Project.toml` and
`Manifest.toml`, the eight Sonique runtime files, the fourteen JadeCore
files, the Red-4 capture, the three TEMPORAL-001 authorization files and
RECEIVER-001's `red2/completion.toml`. The ranking's result files cannot be
in the lock (they do not exist at the freeze) and are verified by content and
archived under `red4/provenance/ranking/` with their hashes in the manifest.
The runner repeats the command during preflight and archives the lock and the
check output under `red4/provenance/`.

The sole measured command is:

    OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1
    SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004
    /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
      --startup-file=no --project=/tmp/jade-r3-parity-admm-temporal-001-env
      experiments/current_routemap/run_joint_cbz_temporal_receiver_red4_001.jl red4

## Gates

RECEIVER-001's, unchanged, as its card states them:

Prerequisites (before the marker; a failure is terminal and inconclusive,
recorded in `terminal_prerequisite_failure.toml`, no re-execution): the case
reconstructs with every asserted identity (a reconstruction failure writes
the terminal marker alone); the layout and identity-parity structure checks
pass; the transmitted word regenerates to its registered hash; the prior
derives with four finite pairs and equals the Red-4 ranking's recorded gains
and precisions bitwise. The frozen, authorization and ranking identities are
verified by the preflight, before any stage directory exists.

Numerical gate (after the solve): numerical status passed; every update
completed with every certificate; all states and traces finite; fixed
coordinates exact; the parity state persistent with one initialization;
every replica inside its polytope to 1e-10; the live and construction decoder
audits zero; within the 200-update budget; weights in (0, 1].

Correctness gate: the receiver stopped by CRC acceptance at its last update;
the returned word equals the regenerated transmitted word in every coded,
framed and payload bit, with zero syndrome, valid CRC and valid fixed
coordinates; the first valid word was the accepted one.

`gate_passed = true` only if every prerequisite and both gates pass.

## Exception rule

The preflight runs before any stage directory exists; a preflight failure,
including an unpassed or absent Red-4 ranking, writes nothing and is not an
attempt. The stage begins when its directory is created; the marker is
written by the frozen body immediately before the candidate solve. A
prerequisite failure before the marker is terminal (class `terminal case
prerequisite failure before measured work`). Any other exception before the
marker is an implementation failure (class `implementation failure before
measured work`) and permits one re-execution into `red4-2/` (a completed
stage, a failed stage after the measured marker, or an existing `red4-2`
refuses) that may change only the harness files
(`run_joint_cbz_temporal_receiver_red4_001.jl`,
`dryrun_joint_cbz_temporal_receiver_red4_001.jl`,
`test_run_joint_cbz_temporal_receiver_red4_001.jl`), with the failed stage's
manifest required to hold the same numerical identities and protocol numbers,
the fix recorded in the frozen-identity section with a dated note, the tests
and the dry run repeated, and the user asked before preparing it. The runner
refuses any execution while a terminal marker exists in any stage directory.
An exception inside the solve is caught by the frozen receiver and recorded as
a numerical failure with the partial trace, so `candidate.bin`, `updates.csv`
and the completion are still written; it fails the numerical gate and is
classified by the stop rule. Any other exception after the marker is terminal
(class `terminal exception after measured work started`) and is classified by
the stop rule.

## Required pre-execution checks

Run on fabricated records or a generated clean frame, never on a measured
case and never on the Red-4 ranking's records:

- the runner constants; the Red-4 identities equal to the ranking runner's
  literals; the case-record comparison; the frozen-file sets including the
  ranking card's files; RECEIVER-001's runner and receiver core at their
  frozen hashes; the protocol record carrying RECEIVER-001's numbers
  unchanged;
- RECEIVER-001's anchor and TEMPORAL-001's records verified live and on
  fabricated ones (a failed gate, a changed update count, a changed
  completion hash, a changed output all refuse);
- the contingent authorization on fabricated ranking records (under the
  frozen case record's key names): a pass is accepted and returns no ranking
  score, the archived evidence carries hashes and the pass flag only, the
  re-executed stage is preferred, and an absent root, a stage without a
  completion, a failed status, a failed gate, another attempt, another
  contingent card, another stage name, a non-blind record, a receiver run or
  not stopped, another case, another card protocol, another card file,
  another HEAD, a changed output, a missing prior, a manifest lacking the
  runner identity, an identity differing from or absent here and an
  unexpected stage entry all refuse; the case comparison is also run on the
  record the frozen body writes for a generated clean frame, before and after
  a TOML round trip;
- this card's re-execution rule on fabricated stages (harness change
  accepted; a numerical, ranking-harness, card-protocol or registered-number
  change refused); the three failure classes from the markers; the stage
  admission on fabricated result roots and the reconstruction marker on a
  failing reconstruction; the anchor verification refusing changed registered
  numbers;
- the annotations on fabricated completions: only the listed keys change,
  the originals are kept, every gate, evaluation and numerical key is
  untouched; each of the nine failure modes is read from the frozen body's
  fields; a record lacking a frozen-body key is refused;
- the measured body calls the frozen `anchor_body` exactly once and holds no
  decoder, selection, profile or solver call; the annotation assigns no gate,
  evaluation or update key;
- the stage body on a generated clean frame: the annotated record equals the
  frozen body's own record on the same inputs except for the restated keys
  and the timings, with identical update tables; the faithful run passes;
  the swapped truth is read as a wrong word CRC-accepted with the closing
  stop rule;
- the dry-run output guard;
- the dry run `dryrun_joint_cbz_temporal_receiver_red4_001.jl`: the complete
  stage body on a generated clean frame under a Red-4-shaped specification,
  faithfully (every gate passing, no measured prior and no ranking record
  read) and with a swapped truth.

After freezing: the card parser, the independent locks (the ranking card's
protocol and canonical hashes included), the external lock (entry count and
path set), the read-only preflight (which, before the ranking has run, must
refuse with "the ranking gate has not run" while the ranking result root does
not exist, and nowhere earlier).

## Claim boundary

A pass establishes that on one measured frame blind to the objective's
scoring and to the operator, the joint objective's registered winner was the
transmitted word (the ranking card) and this operator reached it within 200
certified updates from RED-001's initialization with CRC exit (this card). In
addition:

- (a) one frame is one frame: no decoding rate, BER, SNR curve or timing
  claim; a second frame needs a new registration;
- (b) RECEIVER-001's boundaries (descent certified at frozen duals across the
  bit and channel blocks only; the majorizer may be loose; the known-channel
  reduction is exact S2 only at delta = Inf; runtime diagnostic) hold here;
- (c) the JADE control is reporting only, not a comparison;
- (d) the ranking's pass is a necessary condition, not a prediction: the
  operator may fail where the ranking passed, and that failure would close
  the operator, not the objective;
- (e) the Red-2-specific neighbour-1978 diagnostics are inapplicable here and
  are so marked;
- (f) the restated descriptive keys change no number; the frozen body's
  original values are archived in the completion.

## Stop rule after failure or pass

- A numerical or correctness gate failure, or an exception after the marker:
  the operator did not decode a blind case whose ranking gate passed. The
  operator is closed for blind cases under this objective; the Red-4 ranking
  result stands as an objective-level result; no tuning of the majorizer, the
  budget, the tolerances, the initialization or the exit rule; no rerun; no
  other case. The failure mode (a wrong word CRC-accepted, budget exhausted,
  numerical failure, or an earlier valid word failing the CRC) is recorded.
  The user chooses what follows.
- A prerequisite failure before the marker: terminal and inconclusive; a
  repeat requires the user's explicit approval and a new registration naming
  the failed field.
- A pass: record the first objective-blind measured frame to pass the
  ranking gate and then decode under the joint objective, and stop. Requirement
  2 of the user's map is then met for one frame; wider claims need their own
  registrations.
- Not run (the ranking gate did not pass): recorded in the attempt ledger
  under this card's ID as "not run: <reason>", with the ranking's completion
  hash; this card is preserved unexecuted and is not re-registered for the
  same case without the user's approval. A ranking re-execution with changed
  harness files is handled by the re-freeze rule above, not by this bullet.

None of these may be reopened by changing a frozen number or by rerunning
under a new ID without new contradicting evidence. Record the result in the
attempt ledger before proposing another method.

## Frozen output layout

result root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001`
(must not exist before the first `red4` execution). It holds `red4/` and,
under the exception rule, `red4-2/`. The stage directory holds `source/`,
`environment/`, `provenance/` (with `ranking/` holding the ranking stage's
`completion.toml`, `prior.toml` and `manifest.toml`), `manifest.toml`,
`prior.toml`, `prerequisite.toml`, `measured_work_started.toml`,
`candidate.bin`, `updates.csv`, `jade_trace.toml` and `completion.toml`; a
pre-marker prerequisite failure adds `terminal_prerequisite_failure.toml`;
an exception writes a failed completion.

## Review before freezing

One independent adversarial review on 17 October 2026, before the freeze,
with the ranking card reviewed in parallel; every finding and its
disposition:

- Blocking: `case_record_matches` read `y_sha256`, a key the frozen
  `case_record` never writes (`observations_sha256`); on a genuine ranking
  pass the preflight would have thrown instead of verifying, and the tests
  missed it because the fabricated records used the wrong name. Applied: the
  frozen key names (seeds included), fabricated records mirroring the frozen
  record, and the comparison run on the record the frozen body writes for a
  generated clean frame, before and after a TOML round trip.
- The "nowhere earlier" preflight test accepted any message naming the
  ranking, including the two constant checks that run before the
  authorization. Applied: the test requires "the ranking gate has not run"
  and an absent ranking root.
- The runner read and copied two ranking scores the card said it did not
  read. Applied: removed from the authorization record and the archived
  evidence; the archived `provenance/ranking/completion.toml` keeps them.
- A ranking re-execution with changed harness files makes this card
  un-runnable and the card did not say so. Applied: the re-freeze rule in
  the authorization text and the "not run" bullet.
- The card listed seven failure modes against nine strings, called
  `transfer_claimed` an added key, and did not say the prerequisite branch is
  unreachable through the stage body. Applied: all nine listed, the key
  described as kept, the branch noted.
- The runner's closing stop rule omitted "no other case". Applied.
- Untested paths: a stage without a completion, a failed status, a receiver
  not stopped, a manifest lacking the runner identity, an identity absent
  here, the re-execution refusals on card protocol and registered numbers,
  the anchor verification on changed registered numbers, the archived
  evidence, the stage admission and reconstruction marker, three failure
  modes. Applied: all tested on fabricated records.
- Noted, with the belt-and-braces checks added: the ranking completion's
  `stage` and `case_stage` and the manifest's card file hash are verified.
- Noted, no change: the ranking's `red4-2` is preferred when present; the
  Red-2-specific neighbour-1978 diagnostics are computed by the frozen body
  and marked inapplicable; `failure_mode` reads the in-memory record.

## Frozen execution identities

These values are filled only after the implementation, focused tests, dry run
and environment are complete, and after the Red-4 ranking card's freeze. The
runner holds the frozen protocol digest, the ranking card's protocol and
canonical hashes, and independent non-self identities; the external SHA-256
lock is the literal prelaunch check.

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
`run_joint_cbz_temporal_red4_001.jl` SHA-256: `14a3461756e85cddedc053ab622812b9c733b941463550d4504beb4549b53069`
`test_run_joint_cbz_temporal_red4_001.jl` SHA-256: `26ecf3b3121d0a448571b038c66fa0e32e0f1f693af77eb22fe860fe1ecf17c5`
`dryrun_joint_cbz_temporal_red4_001.jl` SHA-256: `d7ab61152c6759572a2963dc99f04e936fb723ff0a6d1ef0a608fa4fbc76b770`
`run_joint_cbz_temporal_receiver_red4_001.jl` SHA-256: `7b012a20aa9e2ec26e9d1c78f6d567cd596cbadd5e4a1d84e7fadb0e0e262ae1`
`test_run_joint_cbz_temporal_receiver_red4_001.jl` SHA-256: `5420d1b66249528be572c7d8e6a8d182ea053c4c4df44c09f4b9491e449672f0`
`dryrun_joint_cbz_temporal_receiver_red4_001.jl` SHA-256: `68038d634cd816261ee18b417c2ff319a4a0a4c69f8310e79d8f29f7a6e7a7fa`
