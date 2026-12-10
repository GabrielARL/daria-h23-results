# Requested S2 follow-up runs

User request, 10 December 2026: other machines should run the updated
paper-DARIA S2 implementation for these configurations **if the corresponding
S2 work has not already been completed or is not already running**:

| OFDM size N | LDPC code rate |
| --- | --- |
| 1024 | 1/2 |
| 2048 | 1/4 |
| 2048 | 1/2 |

## Check before launching

1. Pull this publication and inspect authenticated completion receipts and
   source manifests, as well as live jobs and locks on the participating
   machines. Check branches and local unpublished results too. Do not infer
   current job health from a published `status.json` snapshot alone.
2. Identify which cases, if any, already used the updated `speed_s2` with Julia
   workspace reuse. Do not rerun completed cases or duplicate running work.
   Resume only from compatible authenticated checkpoints. Preserve existing
   results and do not replace an active immutable deployment.
3. For remaining cases, coordinate non-overlapping work across machines and
   use a new source-pinned attempt. This note is the requested handoff, not a
   scheduler or evidence that any remote machine has accepted or started it.

## Implementation and validation

Use the updated S2 measured by
[run007](../experiments/receiver-compatibility-n1024/results/paper-speed-007/README.md),
not the older S2 revision measured by run006. Its measured source snapshot is
`c3e7480fc1c473150ba1f5ba452f5319c52cd4c0`; preserve the run007 source pins and
complete helper inventory when identifying that implementation.

Run007 validates N=1024, rate 1/4 only. The current N=1024 comparison fixture
requires the 10,200-bit/2,550-information-bit code geometry. Before launching
any requested configuration, adapt and validate its complete frame/code/pilot
mapping against the paper/S1 reference. Do not assume the existing comparison
command already supports a different size or rate. Record any integration
changes and their exact source hashes.

Retain the paper objective, coefficients, pilot constraints, initialization,
and update order: b, C, replicas, scaled dual variables. Use the paper's
50-iteration cap and acceptance after the known-bit, parity and CRC checks
pass. A separate fixed-50 timing test must be labeled as such; do not mix its
latency with early-acceptance measurements.

Use the registered [paper-grid plan](../paper_grid/README.md) as the population
reference: Red1–4, H1–3, nominal 2.5%, 5% and 15% pilots, SNR 0:2:30 dB and
47 frames per condition. Validate the actual code and pilot counts separately
for each geometry. Report every planned case, including decoding failures.
Pin the workload, stopping policy, timing boundary, machine and thread counts.
Publish validated BER and timing records with their provenance; keep incomplete
or different-attempt populations separate.

## Existing published coverage is not proof of S2 completion

At base commit `bc4232021aae356f6afdb70e3b6e04d72d5c8fd3`, the
[EXP-04 result snapshot](../paper_grid/results/README.md) reports:

| Configuration | Published cases | Recorded implementation |
| --- | ---: | --- |
| N=1024, rate 1/2 | 24,064 / 27,072 | Original SPEED-S1 plus its pinned memory overlay |
| N=2048, rate 1/4 | 3,760 / 27,072 | Historical paper-DARIA/S1 imports |
| N=2048, rate 1/2 | 0 / 27,072 | No published cases in that snapshot |

These are historical published counts, not a live queue report. Existing S1,
normalized-error and small benchmark results retain their own identities and
do not by themselves establish completion of the requested updated S2
campaigns. Recheck current evidence before scheduling work; do not relabel
existing S1 results as S2 or interrupt an existing campaign to satisfy this note.
