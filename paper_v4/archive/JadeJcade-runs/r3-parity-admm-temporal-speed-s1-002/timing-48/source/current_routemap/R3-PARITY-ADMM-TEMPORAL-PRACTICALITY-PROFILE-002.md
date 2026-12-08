# R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002

Status: registered profiling-only characterization for PAR-A2, the approved
harness-only repeat of R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001. This
card does not register a receiver change, an objective change, a speed claim,
a decoding claim, or a held-out evaluation.

## Repeat authorization and premise

On 18 October 2026 the user approved R3-NEXT-01: "approve
R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002", a harness-only repeat that
fixes only the Julia latest-world invocation boundary; keeps the objective,
receiver, input, budgets, profiling protocol and all frozen lineage files
unchanged; adds a fresh-process regression covering the corrected
generated-case path; runs the generated control first and the seen Red-4
profile only if it passes; and stops after reporting measured hotspots and
allocations, with no optimization or speed claim.

PROFILE-001 closed after 15.542 s with `characterization_passed = false`. Its
first generated-case call, `RXR.generated_clean_case` at its runner's line 625,
raised Julia's world-age `MethodError` for `read_configuration(::String)`. The
call ran in the world fixed when `main()` started. Just before it,
`R.load_paper_support` had included Sonique's `run.jl` into `Main`, which
advanced the global world counter and defined `read_configuration` in a newer
world than the running task's. The method existed but was too new for that
direct call. The failure preceded the generated
warm-up solve, every control, both profilers, the Red-4 reconstruction and all
measured-input access; its root holds provenance, sources, environment and the
terminal completion only (completion SHA-256
`3bf0ae69f2751babd8633ae64cac056341ccf8c296341cf0ee97cdf1651fa545`, manifest
`93ae3485a2dec3c6b99b3ca4c7dc8bb006035875c053a4b4aa1de6c14b075cd3`). The
runner verifies that record, and PROFILE-001's card, runner, test and lock at
their ledger hashes, before it starts. PROFILE-001 stays closed; this is a new
ID, not a rerun.

What changes, all in the harness (`run_joint_cbz_temporal_practicality_profile_002.jl`
against PROFILE-001's runner, 20 differing hunks in all):

1. registration: the module name, the header comment, the attempt ID, the
   result root, the card, test, dry-run and lock names, the lock entry count
   (42), the usage string, the export list and the decoder-audit label;
2. the boundary fix: the generated case is built by `generated_case(paper)`,
   which calls the frozen `RXR.generated_clean_case` with PROFILE-001's
   arguments (Red-4-shaped specification, dry-run seed offset 90,305, noise
   standard deviation 0.01) through `Base.invokelatest`, so the call runs in
   the latest world, after the Sonique include;
3. `characterize_case` takes two keywords, `root` (default the registered
   result root) and `expected_accepted_updates` (default 37), so that the dry
   run can exercise the characterization on generated data; the registered
   calls pass neither, so the measured behaviour is PROFILE-001's;
4. the preflight verifies the closed PROFILE-001 record (its four harness
   files, its completion and manifest at their ledger hashes, every output
   its completion declares, and its terminal failure text);
5. the source archive also copies PROFILE-001's four harness files and this
   dry run; the manifest's closest attempts name PROFILE-001, and the manifest
   records `repeat_of` and the list of harness changes.

The approval asked to fix only the invocation boundary. Items 3 to 5 are
behaviour-neutral scaffolding beyond it: they make the repeat checkable and
record its premise, and none of them changes a profiled call, a constant, a
gate or an output of the measured stages. Outside the 20 hunks the two runners
are identical line for line, which the test checks; it also checks every
hunk's content. Every profiling constant, the fingerprint, the profile
writers, the integrity checks, the lineage map and the Red-4 stage are
therefore PROFILE-001's.

The Red-4 reconstruction crosses its own latest-world boundary inside the
frozen `reconstruct_case`, which calls `R.load_paper_support` again and then
runs its body through `Base.invokelatest`. In this run that is the second
Sonique include from the same running task. In Julia 1.12.6 an old-world read
of the replaced `Main.TwoLFMCampaign` binding may return the first include's
module; that is consistent, because Sonique code never looks up `Main` and
every Sonique object reaches the body through `paper`. The test reproduces two
includes and two boundary-crossing calls from one function in a fresh process
and checks that both build the same case. Expected warnings on standard error
("replacing module TwoLFMCampaign", and accesses to a binding before its
definition world) are harmless; the registered command does not pass
`--depwarn=error`. The frozen Red-4 receiver run solved through
`Base.invokelatest` after a warm-up; this run solves the same receiver in the
running task's world. The receiver code is defined before `main()` starts, so
the compiled methods are the same; the dry run checks bitwise reproduction of
an archive written by another process in the latest world.

## Purpose and claim boundary

The frozen temporal receiver has decoded the terminal Red-4 input, but its
single-run diagnostic time is not yet an explanation of where computation is
spent. This attempt profiles the unchanged frozen receiver so that one later,
separately registered implementation attempt can target a measured hotspot.

The outputs may support only these statements:

1. which source locations accumulated CPU samples under this profiling
   protocol;
2. which source locations accounted for sampled allocations;
3. the exact elapsed time and allocated bytes reported by Julia for the
   uninstrumented control calls, as diagnostic characterizations on this
   machine; and
4. whether control, CPU-profiled, allocation-profiled, and archived terminal
   executions have identical receiver-result fingerprints.

They do **not** support a speed-up, complexity, decoding-rate, transfer,
comparative-receiver, or channel-generalization claim. Profiling overhead is
not receiver runtime. The terminal Red-4 input is explicitly seen and is used
only because a generated five-update window cannot characterize the complete
37-update terminal workload. No unknown or held-out measured input is opened.

## Route-2 anti-duplication audit

The attempt ledger was read through its current end before this card was
written. Exact-name and exact-profiler searches of the ledger, Git history, the
copied route files, and existing run names found no registered profile of this
frozen temporal receiver. The closest prior attempts are:

- `R3-PARITY-ADMM-AWGN-002-SPEED-S1` and `S2`, which changed the AWGN
  implementation and measured an AWGN evaluation;
- `R3-PARITY-ADMM-TEMPORAL-RECEIVER-001`, which registered the receiver
  operator and ran its seen Red-2 anchor; and
- `R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001`, which ran the same operator on
  the terminal Red-4 input.

PROFILE-001, the closed first attempt of this characterization, failed in
its harness before any measurement; this card repeats it with the boundary
fix. This card is not a new route or mechanism. Its mechanism fingerprint is the
byte-identical temporal receiver: one shared bit vector, the coupled
five-symbol channel estimate, exact check-local parity-polytope projections,
persistent edge replicas and scaled duals, pseudo-Huber data fit, the
cross-symbol channel prior, and the frozen CRC acceptance rule. Its protocol
fingerprint differs only by profiling instrumentation and by the generated
fixed-window characterization. Classification: **diagnostic characterization
of an existing operator, not a duplicate scientific attempt**.

## Static allocation audit before execution

The frozen files were inspected without running Julia. The following sites are
the pre-registered static candidates; the profile, not this list, determines
the measured ordering.

| Site | Frozen operation | Repeated storage or work visible in source |
| --- | --- | --- |
| `joint_cbz_robust_admm.jl:121-141` | robust weights | fresh energy, weight, and active-row arrays |
| `joint_cbz_robust_admm.jl:184-264` | bit workspace | per-row vectors, sparse triplets, sparse bit matrix, and products |
| `joint_cbz_temporal_receiver.jl:64-113` | bit majorizer | five bit-length work arrays and a sparse-matrix scan |
| `joint_cbz_temporal_admm.jl:230-278` | coupled channel system | five local systems, global sparse triplets, maps, and right-hand side |
| `joint_cbz_temporal_admm.jl:301-304` | channel solve | a fresh coupled sparse Cholesky factorization and solve |
| `joint_cbz_temporal_admm.jl:182-218` and receiver objective calls | objective checks | repeated temporal-pair construction and repeated robust-energy evaluation |
| parity consensus and trace construction | parity update and diagnostics | edge-length work and per-update records |

The audit also establishes that `step!` computes robust weights twice and
evaluates the objective or fixed-weight surrogate repeatedly at identical or
adjacent block states. That observation is a source-level candidate only; no
optimization is authorized here.

## Frozen inputs and lineage

- Worktree:
  `/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-practicality-20261017`
- Branch: `codex/r3-temporal-practicality-20261017`
- HEAD: `57599f73ead8fa6d968ca1525d2866eb3fca5eea`
- Julia: `1.12.6`, executable
  `/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia`
- Environment: `/tmp/jade-r3-parity-admm-temporal-001-env`
- Frozen copied-lineage file count: 34
- Frozen copied-lineage tree digest:
  `c3778515aa87eaef6c87e759729a16ad4c61b9cb10dc4b092d9642c901d2468b`
- Frozen receiver core SHA-256:
  `47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`
- Terminal Red-4 ranking completion SHA-256:
  `343163f917237b6530560758954e29e35f71ac5fcef74f799941ff6f996a221d`
- Terminal Red-4 receiver completion SHA-256:
  `fe5d9f501b357b917c4647ab22e6e78dfa353ae28825609a6e66cd8866fe6080`
- Terminal Red-4 candidate archive SHA-256:
  `772942f82ade33ac5ec5164366e6255c95dce444f0a84ee3bf3bcd4a77baab69`
- PROFILE-001 card, runner, test and lock SHA-256:
  `ef9147134301e12b34649a2b39bdba0b42220984babd7b18f20375ce559d6a88`,
  `eb9bd39e1c070280ee6958f94bdbd7cdc6bb1d4e63641196abfedd9b0fbebeee`,
  `9135394e341f3f9d75af0969cbfed7783b7f944efe02552a449ead8f5ad7f751`,
  `8a8061ab8466105689ab9a8951380b49a14c9d633251463463187b3aec0b5867`

Every one of the 34 copied-lineage files, and PROFILE-001's four harness files,
is independently hashed by the new lock. No copied file may be edited. The result runner refuses a lineage hash,
branch, HEAD, environment, terminal-result, output-hash, thread-count, lock, or
result-root mismatch.

## Profiling protocol

All receiver calls use one Julia thread, one BLAS thread, and one FFTW thread.
The external lock is `/tmp/jadejcade-r3-exclusive.lock`. The runner must inherit
the locked file descriptor and must start only when no other scientific Julia
job or TeX/PDF build is active. Any control or profiled call that overlaps such
a job is invalid and the entire affected measurement set must be discarded;
source and unit-test results need not be discarded.

The runner first builds the already registered generated clean case using the
existing dry-run seed offset and noise rule, across the latest-world boundary
described above. It compiles the unchanged path in
one unreported update, then runs three fresh solves from the same initialization:

1. an uninstrumented five-update control with CRC acceptance disabled;
2. a five-update CPU profile with a 1 ms sample interval; and
3. a five-update allocation profile with sampling probability 0.001.

The five-update window is a profiling fixture, not a decoder experiment.

Only after the generated profile succeeds, the runner reconstructs the
terminal Red-4 input under its frozen identities and repeats three fresh solves
with the original 200-update budget and the original CRC acceptance predicate:

1. an uninstrumented control;
2. a CPU profile with a 1 ms sample interval; and
3. an allocation profile with sampling probability 0.001.

The Red-4 control and both profiles must match the archived terminal candidate
fingerprint. Fingerprints include the returned word, channel, bit vector,
parity replicas, scaled duals, hard-word history, update-objective history,
update count, acceptance, syndrome, numerical status, and termination reason.
No receiver other than the unchanged candidate is run.

For each case the runner writes the full flat CPU and allocation reports, a
source-location CSV, and a TOML summary. Allocation-profile counts and bytes are
sampled values and are never expanded into estimates. The uninstrumented
control's `@timed` fields are recorded as diagnostic values only.

## Reading the outputs (fixed before the run)

The registered writers keep every frame whose file lies in `current_routemap`,
so the CPU table also holds the harness's own frames (the runner's
`run_profile`, `characterize_case`, `run_cpu_profile` and `solve_call`), which
contain the whole profiled call; the summary's `top_source` therefore names a
harness frame and is not a hotspot. The hotspots are read as follows, for each
case separately:

- CPU: from `cpu_hotspots.csv`, the frames in the frozen receiver and
  objective files (`joint_cbz_temporal_receiver.jl`,
  `joint_cbz_temporal_admm.jl`, `joint_cbz_robust_admm.jl`,
  `joint_cbz_coordinate_admm.jl`, `crc_parity_constraints.jl` and
  `../jade_red12/joint_parity_admm.jl` where present), ranked by inclusive
  samples, with each frame's share of the inclusive samples of the receiver's
  `step!`; runner, test and dry-run frames are excluded. Self samples in these
  files are mostly zero because the time is spent in library calls they make
  (sparse factorization, sparse products); the full flat report names those
  library frames and is read for them.
- Allocation: from `allocation_hotspots.csv`, the same files ranked by sampled
  bytes; the counts are samples at rate 0.001 and are not scaled up.
- The uninstrumented control's elapsed time and allocated bytes are
  diagnostic characterizations of this machine, not speed claims. The Red-4
  control is the first call with CRC acceptance enabled in the process (the
  compile update runs with acceptance off), so its elapsed time may include
  compilation; it is not comparable with the frozen run's 4.215 s.

The dry run's generated tables (harness evidence only) already showed this
structure.

## Required pre-execution checks

Run on generated data or archived records, never on a measured input:

- PROFILE-001's tests, unchanged in substance: the 34-file lineage and its tree
  digest, the terminal Red-4 archives and their declared outputs, the
  receiver-result fingerprint, output hashing, the process classifier;
- the closed PROFILE-001 record: intact at its ledger hashes, its harness
  files unchanged, its terminal failure the generated-case world-age error; a
  different failure, a changed harness file or a changed hash refuses;
- every profiling, lineage and terminal constant equal to PROFILE-001's, and
  every profiling, fingerprint, output and integrity function equal to
  PROFILE-001's text for text, `solve_call` up to its audit label and
  `characterize_case` up to the two keywords and their registered defaults;
- the measured call sites pass neither keyword, and the generated case is
  built only through `generated_case`;
- the fresh-process regression: in a fresh Julia process, PROFILE-001's direct
  call from a function started before the Sonique include reproduces the
  world-age `MethodError`; in another fresh process, the runner's
  `generated_case` called the same way builds the registered generated case,
  whose truth-word, C0 and observation hashes equal those archived by the
  frozen Red-4 receiver dry run for the same seed offset and noise rule;
- outside the 20 declared hunks the runner is PROFILE-001's line for line,
  and each hunk holds its declared change;
- the process classifier flags a probe process whose command line names Julia
  and a `run_joint` file (positive control), and not after it ends;
- a second fresh process includes Sonique twice and calls `generated_case`
  twice from one function; both cases equal the archived case;
- the dry run `dryrun_joint_cbz_temporal_practicality_profile_002.jl`, after
  freezing and with the registered thread settings: the boundary, the
  one-update compile, the registered five-update generated characterization
  with both profilers and both writers; the acceptance branch of the Red-4
  stage against a cross-process oracle, the frozen Red-4 receiver dry run's
  archived candidate (SHA-256
  `224be22256eb276cf409a2e0cd93120470c01a0431c0ae30bb2032fafa63971f`) and
  TOML completion (SHA-256
  `1f704f19accb07036a0ee1b28791cddfdf642041d336a15cb11a3a7fd1228c2e`) for the
  same generated frame, which a fresh solve must reproduce bitwise before the
  characterization runs with that archived fingerprint; the archive and
  update-count guards refusing a changed fingerprint and a changed count; and
  the registered manifest and completion structures written and read back as
  TOML. It does not run the preflight, the source archive, `run_profile`
  itself, a second include or the Red-4 input. Its profile outputs are harness
  evidence, not the registered measurement.

After freezing: the lock (42 entries) and its coverage, and the dry run.

## Integrity gate and stop rule

`characterization_passed = true` requires all of the following:

- every provenance, external-lock, thread, environment, and lineage check;
- the terminal ranking and receiver archives, including all declared output
  hashes, remain intact;
- generated control, CPU-profiled, and allocation-profiled fingerprints agree;
- terminal Red-4 control and both profiled fingerprints agree with one another
  and with the archived terminal candidate;
- every solve reports numerical success; generated calls complete five
  updates, and the Red-4 calls return the frozen accepted word at update 37;
- both profilers collect at least one source-attributed record; and
- the post-run process check finds no overlapping scientific Julia or TeX/PDF
  build.

On any failure, preserve the result root, record
`characterization_passed = false`, and stop. Do not tune the profiler, receiver,
objective, or sample, and do not repeat this ID; a further repeat needs the
user's explicit approval under a new ID. On success, record the hotspots and stop. This attempt
does not authorize implementation of an optimization. Exactly one
behavior-preserving optimization may be proposed from the measured profile for
a later card; that later attempt must retain the mathematical update order and
prove receiver-result equivalence before making any timing comparison.

## Result root and command

Only this result root may be created:

`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-practicality-profile-002`

Registered invocation from the worktree root:

```bash
exec 9>/tmp/jadejcade-r3-exclusive.lock
flock -x 9
OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
JADEJCADE_R3_EXCLUSIVE_LOCK_FD=9 \
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
  --project=/tmp/jade-r3-parity-admm-temporal-001-env \
  experiments/current_routemap/run_joint_cbz_temporal_practicality_profile_002.jl profile
```

The command is run from a launcher script whose own command line names neither
Julia nor a `run_joint` file, so that the registered process classifier, which
flags any process naming both, sees only the registered run itself (excluded by
its PID).

## Review before freezing

One independent review on 18 October 2026, before freezing; every finding and
its disposition:

- Blocking: the lock entry count was 0 and the test's frozen gate depended on
  it, so the lock checks could be skipped silently. Applied: the count is 42,
  the gate is the lock file's existence, and an unconditional test checks the
  count.
- Nothing tested the Red-4 gate's real mechanism: bitwise equality between a
  fresh solve here and an archive written by another process in the latest
  world, compared through a TOML-parsed completion. Applied: the dry run
  checks exactly that against the frozen Red-4 receiver dry run's archive of
  the same generated frame, and uses it as the stand-in's archived
  fingerprint; it runs with the registered thread settings.
- The second Sonique include, inside the frozen Red-4 reconstruction, was
  never exercised from function scope. Applied: a fresh-process test with two
  includes and two boundary-crossing calls from one function.
- The card's list of changes was incomplete, "text for text" was overstated,
  the Red-4 reconstruction note was incomplete and the dry run's coverage was
  overstated. Applied: all five change items listed, a whole-file
  line-for-line test outside the 20 declared hunks, the double-include and
  world notes, and an exact statement of what the dry run does and does not
  run. The scaffolding beyond the boundary fix is disclosed as such.
- `verify_previous_attempt` checked only top-level entry names. Applied: it
  also checks every output PROFILE-001's completion declares; the test pins the
  oracle completion's hash.
- The dry run's header claimed it read an archive it did not read. Applied:
  it now reads the oracle, and the header says what it runs.
- Noted, with the card updated: the Red-4 control's timing may include
  compilation; the world-age wording now says the call ran in the world fixed
  at `main()` and the include advanced the global counter.
- Noted, no change: the empty-source error message order; `verify_lock_fd`
  checks that the descriptor names the lock file, not that it is held (the
  launcher takes the lock with `flock`); the classifier had no positive
  control (added); the launcher must not name Julia or a `run_joint` file on
  its own command line, and no test or dry run may run during the measured
  run; the failure class is still read from the error text.

## Frozen execution identities

The SHA-256 lock beside this card freezes the 34 copied-lineage files,
PROFILE-001's card, runner, test and lock, and this card, runner, test and dry
run: 42 entries. The lock is verified with:

```bash
sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.sha256
```

`run_joint_cbz_temporal_practicality_profile_002.jl` SHA-256: `a21d3da64dfe0289ee7e795dc759834c1135c40f9839bba97b9b30069f6998ad`
`test_run_joint_cbz_temporal_practicality_profile_002.jl` SHA-256: `e14893f8e098d24ef9244e3e28d7fad027cffac64522f39ede8ceb94e348517f`
`dryrun_joint_cbz_temporal_practicality_profile_002.jl` SHA-256: `62e28a5a8fbe9b59c7ef839217f559430155b6e7606b3bda01823b93f23f119f`
