# Experiment card: DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-002

attempt ID: `DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-002`

supersedes: `DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-001`, which stopped at
the outcome-blind plan-schema gate before a generated solve, Red data access,
worker launch, or BER output. Its immutable plan and lock remain preserved at
SHA-256 `0c37a8a6fcaf56c796e4eb57c9e8b9d29dfb1ddf7994f6744c75cc84837a3594`
and `13c6c4f37fd88dc5227157a4e3d956e3dc511d86ac2445577a6f614244bcbda5`,
respectively.

approval: Gabriel requested this N=2048, rate-1/4, three-pilot-ratio,
12-capture/hydrophone-pair queue on 2026-11-30 and required the fastest retained
DARIA implementation.

state: preregistered; the successor plan builder has not been executed and no
receiver job has been launched.

execution identity: `daria_speed_02_s3_policy`; implementation attempt
`DARIA-SPEED-02`; retained schedule attempt
`R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001`. The output and reader-facing receiver
identity is `daria_speed_02_s3_policy`.

classification: Route-3 transfer execution of the passed implementation-only
attempt `DARIA-SPEED-02`. This is not a new receiver, objective, feasible set,
solver, or schedule. The older attempt-005 `cajode_speed_s3` curves are
comparison evidence only; they are not relabelled or imported as
`DARIA-SPEED-02` outputs.

only harness difference from the stopped predecessor: emit the canonical
metadata key `schedule_attempt_id` instead of the legacy alias `schedule_id`.
There is no scientific causal difference. The receiver, numerical closure,
inputs, seeds, ordering, tolerances, schedule value, and output schema are
otherwise unchanged; legacy-only or dual-key policy records are rejected.

mechanism fingerprint: Shared relaxed bit probabilities; one check-local copy
and one persistent scaled dual per Tanner-graph edge; exact Euclidean
projection onto each even-parity polytope; pseudo-Huber expected-residual
channel fit; the coupled three-symbol channel system with its temporal prior;
and the retained `b -> C -> (z, phi)` update order. CRC remains a post-update
acceptance test. BP, min-sum, and every other external decoder remain
forbidden.

only implementation difference from the parent BER campaign: Use the passed
`DARIA-SPEED-02` heap-workspace implementation
`joint_cbz_temporal_speed_s6.jl` instead of the parent campaign's SPEED-S3
wrapper over the older SPEED-S2 implementation. Reusable runtime-sized arrays,
sparse matrices, and factorization workspaces stay heap-resident. Scientific
operations, arithmetic order, precision, tolerances, stopping predicate, and
returned state remain unchanged.

source fingerprint: The executable numerical closure is copied under
`frozen/daria_speed_02` in this campaign checkout. The plan binds those nine
local files, not the mutable candidate checkout from which they originated.
It also binds the plan builder, this card, the policy adapter, worker runner,
controller, launcher, and vendor facade by path and SHA-256.
The generated `plan/dependency-lock.tsv` contains 371 authenticated entries:
six execution files, nine frozen numerical-source files, one vendor facade,
the 167-file frozen source archive and its manifest, the active Project and
Manifest, 24 live JadeJcade runtime files, 22 Sonique/JadeCore runtime files,
three configurations, four Red captures, and 132 copied baseline-packet
artifacts. Its SHA-256 and entry count are bound into the plan manifest.

- harness base commit: `4e259ef976861e923352660d055139db12f08963`;
- frozen closure origin commit: `dd474aa88f500ece98c0092eb171a8e06134fbec`;
- active-set parity source SHA-256:
  `6abad6f921e08ba5fbd8507f19d7004bbfc316ab3cff336718bf31505869573b`;
- retained SPEED-S1/SPEED-S2 source SHA-256:
  `eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa` /
  `f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd`;
- composed SPEED-S5 source SHA-256:
  `7d95c8ad429bd14284eb2500a6c6ab16feed0f1f4e3df4aa971403729328f773`;
- `DARIA-SPEED-02` SPEED-S6 source SHA-256:
  `75343b944a9bad45200767919cac348b4ab2cbca39a36a89534fe64dc8ef02d7`.

protocol fingerprint: Derive a new immutable plan from parent manifest
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-cajode-paper-fill-001/attempt-005/plan/manifest.toml`, whose required SHA-256 is
`b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d`.
Select exactly `p025`, `p05`, and `p15` for Red captures 1--4 and hydrophones
1--3. Each of the 36 curves contains frames 1--47 at SNR 0:2:30 dB, or 752
cases per curve and 27,072 cases overall. Every job uses N=2048 and the frozen
frame-sparse LDPC code with `k=3060`, `n=12240`, and rate 1/4.

input and comparison boundary: Copy, do not link, the 36 authenticated parent
baseline packets into the new plan. Recheck every listed packet hash, terminal
baseline receipt, Standard/Partial-FFT 47-by-16 grids, selector, and
configuration identity before and after copying. The 24 H1/H3 packets have
`exact_linux_received` provenance. The 12 H2 packets have
`historical_audit` provenance and must not be described as identical-physical-
input receiver comparisons. In all cases the Standard payload identity is the
payload oracle; Partial FFT is not an identity oracle.

no-import boundary: `imported_curves = 0` and `imported_cases = 0`. All 36
curves and all 27,072 cases are newly dispatchable. The 11 authenticated
attempt-005 curves that overlap this matrix remain immutable comparison and
regression evidence; the partial `n2048-p12-red2-h1` directory is outside this
matrix and is neither copied nor salvaged.

stopping schedule: Retain the already registered SPEED-S3 campaign schedule as
an execution policy around `DARIA-SPEED-02`: the finite campaign-specified SNR
selects at most 10 completed updates at 0 and 2 dB and at most 50 completed
updates above 2 dB. Strict parity, fixed-coordinate, and CRC early acceptance
remains active after every completed update. This is an offline campaign
schedule, not a receiver-side SNR estimator or adaptation claim.

execution controls: One Julia thread, one OpenMP thread, and one BLAS thread;
one exclusive Route-3 lock; a fresh run root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-n2048-r14-3pilot-speed02-002`;
and no overwrite of the parent plan, its packets, its 11 completed curves, or
its unrelated partial curve. Freeze and authenticate the final plan, runner,
source closure, focused tests, and dependency lock before the first Red case.

correctness and completion gates:

1. The plan builder must authenticate the parent plan digest, exact 36-ID
   Cartesian product, 132-file subset catalog digest, all baseline packets,
   the three registered configuration files, all four Red-capture files, and
   the complete `DARIA-SPEED-02` source closure. It must then authenticate the
   371-entry dependency lock before publishing the plan.
2. A focused exactness gate must pass before launch and must confirm the
   implementation-only source substitution, unchanged 10/50-update policy,
   zero external-decoder calls, and unchanged trace semantics.
3. Every terminal job must bind the plan and source digests, contain exactly
   752 unique frame/SNR rows and 752 authenticated traces, and retain the
   registered input and comparison-provenance fields.
4. Campaign completion requires 36 authenticated terminal curve receipts,
   27,072 unique cases, zero imports, zero foreign curves, and no source or
   dependency drift. Aggregate BER only after this full boundary passes.

stop rule: Stop at the first plan, source, dependency, input, trace, or receipt
integrity failure. Preserve a scientifically valid partial curve on an
operator pause, but do not aggregate it or mark it complete. A numerical
receiver failure is retained as that case's measured outcome only when its
trace and numerical-status record authenticate; it is never silently retried
with changed settings.

builder: `scripts/build_daria_speed02_matrix_plan.py` is the only registered
plan-construction entry point. It must refuse an existing run root, construct
the new run root atomically, and never launch a receiver worker.
