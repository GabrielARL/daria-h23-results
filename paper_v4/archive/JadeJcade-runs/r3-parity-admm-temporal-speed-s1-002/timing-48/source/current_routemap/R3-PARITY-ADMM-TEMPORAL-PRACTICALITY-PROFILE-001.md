# R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001

Status: registered profiling-only characterization for PAR-A2. This card does
not register a receiver change, an objective change, a speed claim, a decoding
claim, or a held-out evaluation.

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

This card is not a new route or mechanism. Its mechanism fingerprint is the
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

Every one of the 34 copied-lineage files is independently hashed by the new
lock. No copied file may be edited. The result runner refuses a lineage hash,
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
existing dry-run seed offset and noise rule. It compiles the unchanged path in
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
objective, or sample. On success, record the hotspots and stop. This attempt
does not authorize implementation of an optimization. Exactly one
behavior-preserving optimization may be proposed from the measured profile for
a later card; that later attempt must retain the mathematical update order and
prove receiver-result equivalence before making any timing comparison.

## Result root and command

Only this result root may be created:

`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-practicality-profile-001`

Registered invocation from the worktree root:

```bash
exec 9>/tmp/jadejcade-r3-exclusive.lock
flock -x 9
OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
JADEJCADE_R3_EXCLUSIVE_LOCK_FD=9 \
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
  --project=/tmp/jade-r3-parity-admm-temporal-001-env \
  experiments/current_routemap/run_joint_cbz_temporal_practicality_profile_001.jl profile
```

## Frozen execution identities

The SHA-256 lock beside this card freezes the 34 copied-lineage files plus this
card, runner, and test. The lock is verified with:

```bash
sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001.sha256
```
