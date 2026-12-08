# R3-CAJODE-P0-SLIDE-009-001

Protocol state: frozen locally. Launch authorization is separate: this attempt
ID must be present in the append-only Route-3 ledger before any measured Red
capture is opened. Execution state belongs under
`results/cajode-slide09-001/`; this card alone is not evidence of completion.

## Experiment card

```text
attempt ID: R3-CAJODE-P0-SLIDE-009-001
mechanism fingerprint: frozen cached Route-3 temporal parity-polytope CAJODE receiver; shared bit coordinates, per-check local replicas, persistent scaled duals on each check-to-bit edge, pseudo-Huber data fit, pilot anchor, within-symbol channel smoothness, pilot-derived adjacent-symbol channel prior, coupled channel update, Gershgorin-majorized bit update, exact local parity-polytope projections, cached channel-system sparsity and symbolic factorization with fresh numeric factorization, and no external decoder calls
protocol fingerprint: slide-9 pilot layouts p025 and p05; specified SNR 0:2:30 dB; Red captures 1-4; hydrophones 1-3; frames 1-47; 18,048 registered attempts in 24 pilot/capture/hydrophone shards; unchanged payload and noise seed rules, inputs, graph, receiver, solver budget, stopping rule, aggregation, and cached four-receiver baselines
closest retained evidence: R3-CAJODE-P0-SLIDES-009-011-001, terminal harness failure before measured packet reconstruction; R3-CAJODE-OFDM-FEC-S18-002, complete one-point p075 control; R3-CAJODE-STD-PFFT-CURVE-001, terminal zero-measurement harness failure
causal change relative to the closed full-grid attempt: Julia latest-world dispatch is used for the dynamically loaded load_paper_support function; the requested descriptive scope is narrowed to slide 9 without changing any receiver mechanism or per-case construction
blocking observation addressed: the closed full-grid runner called the dynamically loaded function directly and raised a Julia world-age exception before mark_case_started, packet reconstruction, or any receiver invocation
predicted diagnostic change: the corrected call reaches the unchanged shard-context constructor; the retained p075 Red-1/hydrophone-1/frame-2/18-dB anchor reproduces the archived CAJODE terminal state before either slide-9 layout is measured
anchor: p075, Red capture 1, hydrophone 1, frame 2, specified SNR 18 dB; gate only, excluded from the scientific grid and every aggregate
solver and initialization: problem.C0 channel initialization; bit initialization from conditional channel LLRs through candidate_initialization; registered pilot-derived temporal prior; pseudo-Huber scale 0.926; expected variance 1.0; channel anchor weight 4.0; channel smoothness weight 0.2; beta 0.8; rho 3.0; channel KKT and nonincrease tolerances 1e-10
iteration and runtime budgets: maximum 200 CAJODE updates per case; no runtime threshold; 24 resumable serial shards; one Julia thread and one BLAS/FFTW thread; one scientific receiver process at a time under /tmp/jadejcade-r3-exclusive.lock
stopping rule: stop early only after strict CRC, parity, and known-coordinate acceptance; otherwise stop at the registered update budget or at a registered numerical terminal state
correctness gates: fresh-process world-age negative and positive controls; generated checks for p025, p05, and the p075 anchor layout; exact manifest/config/source/input hashes; retained-anchor full-state equivalence; zero external decoder calls; strict acceptance accounting; one authenticated terminal row for every attempt; 564 attempts in every pilot/SNR cell; unavailable BER retained as unscored
expected anchor result: update count 51; first valid iteration 51; first accepted iteration 51; syndrome 0; accepted true; terminal word SHA-256 40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633; archived terminal candidate SHA-256 aedca6399256bc790cf0388893e57730d41bfd57ac682c92b89019c7697967ad; archived equivalence SHA-256 f3764c8bb609a885c6fc70e76faf4f40bf3d60852ac0cb10cdbf41130689c60d
stop rule after failure: preserve and stop this attempt ID after an integrity failure, unexpected harness exception, started-without-completion case, or failed anchor; do not patch or rerun the failed stage under this ID
```

## Classification and anti-circularity boundary

This is the user-requested descriptive fifth column for slide 9. It is not a
new receiver, objective, solver, tuning study, or causal experiment. The
receiver is the frozen Route-3 implementation. No outcome from this campaign
may be used to change its objective, weights, initialization, iteration budget,
stopping rule, or plotted denominator.

The closed attempt `R3-CAJODE-P0-SLIDES-009-011-001` remains unchanged. Its
runner and terminal failure record are retained as negative-control provenance.
That attempt produced zero measured packet or receiver results. The completed
`R3-CAJODE-OFDM-FEC-S18-002` p075 point is related one-point evidence, but it
is not an input to this campaign, is not pooled with it, and does not enter the
slide-9 curve. The pre-run p075 gate instead reproduces the retained
`R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002` terminal evidence.

## Scientific grid

- Pilot labels: 2.5% (`p025`) and 5% (`p05`).
- Specified SNR: `0:2:30` dB, defined as replayed-signal sample power divided
  by target expected added-noise power; this is not Eb/N0.
- Paths: Red captures 1--4 and hydrophones 1--3.
- Frames: 1--47 for each path and SNR.
- Coverage: 564 attempts in each pilot/SNR cell, 18,048 attempts overall.
- Sharding: one pilot/capture/hydrophone combination per shard, 752 attempts
  per shard, 24 shards overall.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.

The four historical columns are read from the frozen baseline histogram and
are never executed by this runner. Their aggregate data no longer contain
packet identities. The five columns therefore share the registered campaign
design, but this work does not claim byte-identical corrected samples or a
paired packet comparison across all receivers.

## Ordered gates

1. Verify the untouched closed-attempt runner SHA-256
   `26fbc07992fd564a3acfb38044b61723c23533b338e7476c4b01eec792863cd3`
   and terminal failure-record SHA-256
   `6a174f66c6fa44d6387fd096833e624daa94a06258f3da64afb074a1d395dd23`.
2. Freeze a clean local source commit. The execution identity must include the
   commit plus the runner, manifest, protocol, renderer, tests, environment,
   CAJODE core, and frozen source-archive hashes.
3. Run the Julia and Python tests, including separate fresh-process negative
   and positive controls at the corrected latest-world boundary. Neither
   control may open measured Red data or invoke CAJODE.
4. Run the generated-only preflight for p025, p05, and p075. It must record
   that no measured data were opened.
5. Run the one measured p075 anchor. Its complete terminal object, decision
   record, cache counters, and zero-decoder audit must reproduce retained
   SPEED-S1-002 evidence exactly.
6. Run each of the 24 slide-9 shards once. Resume only from authenticated
   completed packet rows; never overwrite or silently recompute a started or
   completed case.
7. Aggregate only after all 24 shard completions authenticate. Render only
   after exactly 18,048 rows and 564 attempts in every registered cell are
   accounted for.

## Outputs and slide integration

A complete campaign writes authenticated results under
`results/cajode-slide09-001/` and renders
`figures/p0_slide09_cajode.pdf`. The renderer includes the frozen Standard,
Partial FFT, JADE, and JADE-P columns followed by CAJODE. It must disclose the
specified-SNR definition, separate historical baselines from the new CAJODE
run, and mark any attempts that returned no hard word rather than assigning
invented bit errors.

Only after the terminal completion record and figure hash verify may the PDF
replace the slide-9 figure used by `paper/p1/p0.tex`. Slides 10 and 11 remain
unchanged.

## Claim boundary

The completed figure may report observed CAJODE payload BER conditional on a
returned hard word, exact-payload share over all registered attempts, strict
packet outcomes, unscored outcomes, coverage, and diagnostic runtime. It must
not claim superiority, a causal gain, reduced-pilot operation, population
performance, portability, or a speed advantage.

## Frozen lineage at registration

- CAJODE_simulations base commit:
  `d46059b0c91146243d09368e0c8ae8d92a04cc2a`
- CAJODE submodule commit:
  `37bec8a345896e5660b0d715f7465430402d7877`
- retained JadeJcade numerical commit:
  `57599f73ead8fa6d968ca1525d2866eb3fca5eea`
- retained Sonique runtime commit:
  `590347bb8fb09af2e8b4f8bd5d7322a411853a1e`

Append final execution, preflight, anchor, shard, aggregate, and figure hashes
to a separate execution record before reporting a scientific result.
