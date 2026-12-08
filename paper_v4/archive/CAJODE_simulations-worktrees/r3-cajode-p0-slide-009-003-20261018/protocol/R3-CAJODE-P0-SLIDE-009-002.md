# R3-CAJODE-P0-SLIDE-009-002

Approval: `APP-CAJODE-S9-RPT-01`, explicitly granted by the user on
18 October 2026.  Protocol state: preregistered harness-only repeat.  This
attempt must appear in the append-only Route-3 ledger before implementation or
measured execution.  Its execution state belongs only under
`results/cajode-slide09-002/`.

## Experiment card

```text
attempt ID: R3-CAJODE-P0-SLIDE-009-002
classification: harness-only repeat of terminal R3-CAJODE-P0-SLIDE-009-001; descriptive slide-9 evaluation, not a new receiver, objective, solver, route, tuning study, or causal experiment
mechanism fingerprint: unchanged frozen cached Route-3 temporal parity-polytope CAJODE receiver; shared bit coordinates, exact per-check parity-polytope replicas, persistent scaled duals, pseudo-Huber data fit, pilot anchor, within-symbol channel smoothness, pilot-derived adjacent-symbol prior, coupled channel update, Gershgorin-majorized bit update, cached channel-system sparsity and symbolic factorization, fresh numerical factorization, and no external decoder calls
protocol fingerprint: unchanged slide-9 layouts p025 and p05; specified SNR 0:2:30 dB; Red captures 1-4; hydrophones 1-3; frames 1-47; 18,048 attempts in 24 serial shards; unchanged inputs, seeds, graph, budgets, stopping, aggregation, baselines, renderer, and claim boundary
closest retained evidence: R3-CAJODE-P0-SLIDE-009-001, whose generated preflight passed and whose one excluded p075 gate receiver returned before a post-receiver world-age harness failure; it produced zero admissible anchor rows and zero p025/p05 rows
only science-admitting implementation difference: call the unchanged terminal_expected serializer through Base.invokelatest after execute_case returns, then reuse its already-created decision instead of directly re-entering anchor_fingerprint from the older world
provenance-only differences: attempt ID, protocol identity, result root, predecessor authentication, tests, receipts, execution identity, and source commit
blocking observation addressed: attempt 001 directly called dynamically loaded R.word_sha256 while serializing the returned anchor and raised MethodError because the method was too new for the caller world
predicted diagnostic change: a generated fresh-process negative control reproduces 001's post-receiver fingerprint failure without Red data; the corrected latest-world terminal serialization succeeds on the same synthetic result; the unchanged measured p075 anchor then either reproduces the retained terminal object or stops 002
anchor: unchanged p075 Red-1 hydrophone-1 frame-2 at specified SNR 18 dB; gate only and excluded from every scientific aggregate
solver and initialization: unchanged C0 channel initialization, conditional-LLR bit initialization, temporal prior, pseudo-Huber scale 0.926, expected variance 1.0, channel anchor 4.0, smoothness 0.2, beta 0.8, rho 3.0, and 1e-10 channel KKT/nonincrease tolerances
budgets and concurrency: unchanged maximum 200 CAJODE updates; no runtime threshold; 24 resumable serial shards; one Julia, BLAS and FFTW thread; common /tmp/jadejcade-r3-exclusive.lock
anchor gate: unchanged complete terminal-object, decision, trace, state, cache-counter, zero-decoder and archived-hash equivalence; expected update count, first valid iteration and first accepted iteration 51, syndrome zero, accepted true, terminal-word SHA-256 40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633
stop rule: preserve and stop after a failed preflight, failed anchor, integrity failure, unexpected harness exception, or started-without-completion case; never delete a receipt, patch or rerun a failed stage under this ID
```

## Frozen predecessor boundary

Attempt `001` remains terminal and immutable.  Its clean source commit is
`9bcff5b7d8efe97075d8780cd0d5dd89925f1205`; runner SHA-256 is
`6d1fbebcd329a9efbf84e8ce0dec9421449068c3331de2ac29ee3fcab9f93a76`.
Its execution identity is
`a5d45f1ccf56ffc539a8d71e8c7cd70de86378a29e9abd33299ae46cf0998f23`.
The following retained receipts must authenticate before 002 can launch:

- generated preflight completion:
  `55af786b6fa36e754983825827135c5b927674d158f925db6b181d014dac8040`;
- anchor stage-started receipt:
  `d7f9a70843036df97fa64ecdaf639ad0e182147058a3c007a4998a2c953a6953`;
- anchor case-started receipt:
  `d2095a95705ba22ae19432a9a3ca885be7c0f5f14b514e03564ec1fded6997bc`;
- anchor case-failure receipt:
  `43b18250af36277450bc009cfe4c1290752e283b08f202ecab6495518921fcc4`;
- anchor stage-failure receipt:
  `68c5b9937a25825ed9cd1025067b42657fcfe966b85ba5c81459e6d86f583b99`.

Attempt 001 opened one p075 gate case and invoked CAJODE once, but its returned
object and scored row were not durably serialized.  It establishes neither an
anchor pass nor an anchor mismatch.  It supplied no p025/p05 row, shard,
aggregate, panel, or slide result, and none of its runtime objects may be
imported into 002.

## Scientific grid and outcome accounting

- Pilot layouts: p025 and p05 only.
- Specified SNR: 0, 2, ..., 30 dB, defined as replayed-signal sample power
  divided by target expected added-noise power; this is not Eb/N0.
- Red captures 1--4, hydrophones 1--3, and frames 1--47.
- Payload seed: `4 + 100000*capture + frame`.
- Noise seed:
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Exactly 564 attempts per pilot/SNR cell, 752 cases per shard, 24 shards,
  and 18,048 attempts overall.

The four historical receiver columns remain frozen at Sonique result commit
`860e09bef381aef6cd7a76b804c363f818874ad4` and are never rerun.  Their
aggregate table does not retain packet identities, so the final five-column
panel is not a packet-identical paired comparison.

## Ordered gates

1. Authenticate the terminal 001 commit, runner, execution identity and five
   receipts above without modifying or executing 001.
2. Freeze 002 in a clean isolated commit.  Its execution identity must bind
   the source commit, runner, manifest, protocol, renderer, tests, environment,
   CAJODE core and retained source archive.
3. Run the complete Julia and Python suites.  A fresh Julia process must
   reproduce 001's direct post-receiver terminal-fingerprint world-age error
   on a generated synthetic result, and a separate fresh process must prove
   002's latest-world terminal serializer succeeds on the same shape.  Neither
   process may open a Red capture or invoke CAJODE.
4. Run the generated-only p025, p05 and p075 preflight and require
   `measured_data_opened = false`.
5. Run the one p075 measured anchor.  Only its exact authenticated pass may
   authorize any scientific shard.
6. Run each of the 24 p025/p05 shards serially, resuming only authenticated
   completed cases and never recomputing a started or completed case.
7. Aggregate only after all shard completions authenticate; render only after
   exactly 18,048 unique rows and 564 attempts in every pilot/SNR cell verify.
8. Integrate only the resulting fifth-column panel into slide 9; slides 10 and
   11 remain unchanged.

## Outputs and claim boundary

A complete run writes only under `results/cajode-slide09-002/` and renders
`figures/p0_slide09_cajode.pdf`.  It may report observed CAJODE payload BER
conditional on a returned hard word, exact-payload share over all attempts,
strict packet outcomes, unscored outcomes, coverage and diagnostic runtime.
It must not claim packet-identical five-receiver pairing, superiority, causal
gain, population BER, reduced-pilot transfer, portability, speed advantage or
complexity advantage.

Append the final source, test, preflight, anchor, shard, aggregate, renderer and
copied-slide-asset hashes to the ledger before reporting a scientific result.
