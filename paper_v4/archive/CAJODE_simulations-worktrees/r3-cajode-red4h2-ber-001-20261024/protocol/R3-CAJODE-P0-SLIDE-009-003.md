# R3-CAJODE-P0-SLIDE-009-003

Decision: `APP-CAJODE-S9-5P-R1H1-U50-01`. This stable ID was assigned to the
user's direct instructions on 18 October 2026 to replace the previous campaign
with five pilot labels on Red 1/hydrophone 1 and then to use a maximum of 50
scientific updates. The user did not type the ID. Protocol state: successor
preparation. Frozen source and artifact hashes and the append-only ledger launch
record remain pending; no measured execution is authorized by this document
alone. Execution state belongs only under `results/cajode-slide09-003/`.

## Experiment card

```text
attempt ID: R3-CAJODE-P0-SLIDE-009-003
classification: user-directed replacement of terminal R3-CAJODE-P0-SLIDE-009-002; descriptive single-path slide-9 evaluation, not a new receiver, objective, solver, route, causal experiment, pooled evaluation, or population study
mechanism fingerprint: unchanged frozen cached Route-3 temporal parity-polytope CAJODE receiver; shared bit coordinates, exact per-check parity-polytope replicas, persistent scaled duals, pseudo-Huber data fit, pilot anchor, within-symbol channel smoothness, pilot-derived adjacent-symbol prior, coupled channel update, Gershgorin-majorized bit update, cached channel-system sparsity and symbolic factorization, fresh numerical factorization, and no external decoder calls
scientific grid: pilot labels 2.5%, 5%, 7.5%, 12%, and 15%; specified SNR 0:2:30 dB; Red 1 only; hydrophone 1 only; frames 1:47; 47 attempts per pilot/SNR cell; 752 cases per pilot shard; five serial shards; 3,760 cases overall
scientific budget: maximum 50 CAJODE updates per case with the unchanged strict CRC, parity, and known-coordinate early stop; no wall-clock threshold
separate anchor budget: maximum 200 CAJODE updates for the retained p075 Red-1/hydrophone-1/frame-2/18-dB reproduction gate only; anchor excluded from every scientific count and aggregate
scientific p075 distinction: p075 is also one of the five scientific pilot layouts, but its scientific cases use the 50-update maximum; the p075 frame-2/18-dB scientific case is executed and recorded independently, and the 200-update anchor result may never replace it
unchanged solver fields: C0 channel initialization, conditional-LLR bit initialization, temporal prior, pseudo-Huber scale 0.926, expected variance 1.0, channel anchor 4.0, smoothness 0.2, beta 0.8, rho 3.0, and 1e-10 channel KKT/nonincrease tolerances
concurrency: five resumable shards executed serially; one Julia, BLAS, and FFTW thread; common /tmp/jadejcade-r3-exclusive.lock
anchor gate: exact complete terminal-object, decision, trace, state, cache-counter, zero-decoder, and archived-hash equivalence; expected update count, first valid iteration, and first accepted iteration 51; syndrome zero; accepted true; terminal-word SHA-256 40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633
stop rule: preserve and stop after a failed preflight, failed anchor, integrity failure, unexpected harness exception, or started-without-completion case; never delete a receipt, patch a frozen attempt, or rerun a failed stage under this ID
```

## Terminal predecessor boundary

Attempt `R3-CAJODE-P0-SLIDE-009-002` remains immutable. Its clean source commit
is `4f279fcdfb72b2c9e904280da7685f9be14cde24`; its execution identity is
`98f6d668430c3ab584cf975e419828250673fe80373026feac19112514aaa64a`.
It passed generated preflight and reproduced the excluded p075 anchor at update
51. The authenticated anchor completion SHA-256 is
`2e326e91d25da7fa275bf76b73088c924e1b74c80bc778198cd15e51b1e086e6`.

The user replaced attempt 002 after it had durably completed 93 scientific
rows and started `p025-snr02-red1-h1-f47` without a completion receipt. Those
receipts remain evidence about attempt 002 only. No 002 row, runtime object,
shard state, aggregate, or figure is admissible in 003. Before 003 can launch,
the terminal 002 source, preflight, anchor, completed-case set, stranded start,
and stop record must authenticate, and the ledger must record that 003 starts
from zero scientific rows.

## Expected anchor preservation

Attempt 003 changes neither the anchor input nor its 200-update solver budget.
Its measured gate must reproduce the complete terminal evidence from 002:

- update attempts, accepted update, and first valid update: 51;
- parity syndrome: zero;
- strict acceptance and known-coordinate validity: true;
- external decoder calls: zero;
- terminal-word SHA-256:
  `40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633`;
- archived expected-object SHA-256:
  `aedca6399256bc790cf0388893e57730d41bfd57ac682c92b89019c7697967ad`;
- archived equivalence SHA-256:
  `f3764c8bb609a885c6fc70e76faf4f40bf3d60852ac0cb10cdbf41130689c60d`.

Any difference is a failed anchor and a terminal stop. Passing this gate does
not supply or predict any 50-update scientific result.

## Scientific grid and accounting

- Pilot IDs and payload sizes: p025/2.5%/2,284 bits,
  p05/5%/2,024 bits, p075/7.5%/1,774 bits, p12/12%/1,314 bits, and
  p15/15%/1,004 bits.
- Specified SNR: 0, 2, ..., 30 dB, defined as replayed-signal sample power
  divided by target expected added-noise power; this is not Eb/N0.
- Channel replay scope: Red 1, hydrophone 1, and frames 1--47 only.
- Payload seed: `4 + 100000*capture + frame` with capture fixed at 1.
- Noise seed:
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame` with capture and
  hydrophone fixed at 1.
- Exactly 47 attempts per pilot/SNR cell, 752 cases per pilot shard, five
  shards, and 3,760 attempts overall.
- Every scientific case has a maximum of 50 CAJODE updates. Early acceptance
  remains possible only under the existing strict CRC, parity, and
  known-coordinate rule.

The aggregate must authenticate all 3,760 unique case completions, all five
shard completions, the single-path scope, the maximum of 50 scientific updates,
the separate 200-update anchor budget, and the anchor's exclusion. An attempt
that returns no hard word remains unscored for payload BER and counts as not
exact in the exact-payload denominator; no error count is invented.

## Ordered gates

1. Authenticate and terminally preserve attempt 002 without modifying or
   executing it; explicitly bind its 93 completed scientific rows and stranded
   case-start receipt, all of which remain excluded from 003.
2. Append the decision and attempt-003 preregistration to the ledger. Freeze a
   clean isolated 003 source commit. Bind the source commit, protocol, manifest,
   runner, renderer, tests, environment, CAJODE core, source archive, and
   predecessor receipts into its execution identity.
3. Run the complete Julia and Python suites. Generated tests must verify all
   five layouts, the 3,760-case geometry, Red 1/hydrophone 1 restriction,
   50-update scientific maximum, distinct 200-update anchor budget, and that no
   Red capture sample data are opened. Reading predecessor receipts solely to
   authenticate their frozen digests is permitted and required.
4. Run generated-only preflight for p025, p05, p075, p12, and p15. Preserve an
   immutable stage-started receipt and either one completion or one terminal
   failure receipt. Require `red_capture_data_opened = false` and
   `predecessor_receipts_authenticated = true`; a terminal failure or a
   started-without-completion state may never be silently rerun under 003.
5. Run the one retained p075 measured anchor with its 200-update maximum. Only
   exact authenticated terminal reproduction may authorize scientific work.
6. Run the five pilot shards serially with a maximum of 50 updates per case,
   resuming only authenticated completed 003 cases and never recomputing a
   started or completed case.
7. Aggregate only after all shard completions authenticate; render only after
   exactly 3,760 unique rows and 47 attempts in every pilot/SNR cell verify.
8. Render one three-page `figures/p0_slide09_cajode.pdf` in page order
   `(2.5, 5)%`, `(7.5, 12)%`, and `15%`. Integrate those pages only into the
   corresponding three Fig. 9 slide frames.

## Output and claim boundary

The four historical receiver columns remain frozen at Sonique result commit
`860e09bef381aef6cd7a76b804c363f818874ad4` and are never rerun. Their cached
histogram retains its original multi-path scope and does not retain packet
identities. Attempt-003 CAJODE results cover only Red 1/hydrophone 1. The final
five-column pages therefore differ in channel-path scope and are not a
packet-identical, pooled, or population-level receiver comparison.

A complete result may report CAJODE payload BER conditional on a returned hard
word, exact-payload share over all 47 registered single-path attempts per cell,
strict packet outcomes, unscored outcomes, coverage, and diagnostic runtime.
Every page, caption, summary, and provenance record must identify Red
1/hydrophone 1 as the only CAJODE path and the maximum of 50 scientific updates.
It must not claim receiver superiority, causal gain, population BER, transfer
to another capture or hydrophone, reduced pilot requirements, portability,
speed advantage, or complexity advantage.

## Pending freeze and launch record

The following are intentionally pending until the source is stable and must be
recorded before any measured execution: clean source commit; protocol, config,
runner, renderer, Julia-test, and Python-test SHA-256 values; execution identity;
authenticated attempt-002 terminal receipt set; generated preflight completion;
and ledger launch authorization. This protocol does not claim that tests,
preflight, anchor, scientific shards, aggregation, rendering, or slide
integration have passed.
