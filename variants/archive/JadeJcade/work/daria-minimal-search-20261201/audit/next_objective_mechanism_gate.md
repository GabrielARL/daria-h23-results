# Next objective mechanism: causal and anti-circularity gate

Date: 2026-12-01

Scope: read-only choice among three already named one-factor objective changes
after the majorized current-form anchor completed all 50 certified updates but
missed its accuracy gate. This note does not register or implement a receiver,
select a coefficient, authorize a run, or make a population-performance claim.

## 1. Blocking observation that a successor must address

The current source
`majorized/least_squares_majorized_parity_admm.jl` (SHA-256
`826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`)
uses normalized quadratic residual and expected-symbol-variance terms, a
variance-scaled full-array anchor with coefficient four, binary attraction with
coefficient 0.8, and parity-polytope consensus with rho three. The scientific
terms are explicit at lines 302--364. Its exact channel update is independent
by received row at lines 923--1041 and contains neither frequency nor
cross-symbol coupling.

For a hard QPSK row, exact profiling therefore reduces

```text
min_c (|x^T c-y|^2 + lambda ||c-c0||^2)/v
    = lambda |x^T c0-y|^2 / (v(lambda+||x||^2)).
```

The authenticated endpoint diagnostic confirms this identity. With separate
exact current-objective channel profiles, the returned parity-infeasible hard
vector has objective `1839.766232`, while the transmitted valid word has
`1911.829778`. Thus returned-minus-truth is `-72.063546`: this particular
unconstrained hard slice is cheaper. The returned vector has syndrome weight
188 and must not be described as a wrong codeword. The stored soft endpoint is
`2108.695826`; that number is not a hard-word ranking.

This is evidence of rowwise channel absorption in the current anchor case. It
does not prove that the current objective ranks any valid competing codeword
below truth, that truth is globally optimal under a modified objective, or that
an omitted term will improve BER. A causal successor should either couple the
rows that are currently profiled independently or show that a frozen residual
model, rather than row independence, drives the measured gap.

All three choices retain Route 3 state: full `C`, one shared soft scalar per
bit, check-local parity-polytope replicas, and persistent per-edge scaled duals.
None crosses into the persistent-edge Route 2 receiver.

## 2. Historical frequency-correction smoothness, weight 0.2

The retained formula is implemented in
`joint_cbz_coordinate_admm.jl` lines 166--180, with its coupled channel normal
equations at lines 579--603:

```text
F(C) = sum_s (0.2/v_s) sum_(left,right),slot
       |(C-C0)[slot,right,s]-(C-C0)[slot,left,s]|^2.
```

It directly breaks the present rowwise profile identity by coupling adjacent
active carrier rows within each OFDM symbol. It is the smallest channel-solve
change among the two structural choices: the solve becomes a sparse
per-symbol coupled system, but no cross-symbol state is introduced.

It is not scientifically new. `R3-PARITY-ADMM-RED-001` already used quadratic
fit, expected variance one, variance-scaled anchor four, this smoothness term
at 0.2, beta 0.8, and rho three. Adding this term to the current implementation
reconstructs that retained scientific objective on every active coefficient;
the current full-array padding anchor is inert when padding remains at `C0`.
Changing the bit block from cyclic sweeps to the retained majorized operator
does not change independently profiled objective rankings.

The closest retained objective gate found a real limitation on another case:
for separately profiled valid words, truth was `2352.307216` and the retained
wrong codeword was `2351.323383`, a wrong-minus-truth gap of `-0.983833`; its
physical, anchor, and frequency-smoothness terms each favored the wrong word
(attempt ledger lines 1653--1669). This is one noisy measured comparison, not
a theorem that the likelihood can never decode or a blanket prohibition on a
BER campaign. It does require honest labeling: any successor using only this
restored term is a **RED-001 retained-objective transfer/repeat**, not a new
objective, and an operator change cannot be claimed to repair that unchanged
profiled ranking.

Current-case diagnostic support requires more than a large raw roughness
number. At the stored endpoint, use the exact weighted term and gradient, not
an unweighted adjacent-difference sum. Define

```text
DeltaF = F(C_returned_profile) - F(C_truth_profile).
```

At the unchanged current profiles, `DeltaF > 72.063546` would reverse the
reported hard-slice rescore; `DeltaF <= 0` would favor the already cheaper
returned slice. Either test is descriptive only because a receiver containing
`F` would reprofile both channels. Also require its row-gradient magnitude to
overlap the observations carrying the fixed-terminal residual gap and compare
that evidence with the temporal term on the same active mask. A term that is
large but diffuse, or penalizes truth at least as much, does not specifically
address this endpoint.

Classification: **retained-objective repeat with a causal current-case
structural effect**, if the diagnostic aligns. The user has explicitly reopened
the near-current search, so a labeled repeat is admissible under the existing
anchor, screen, and full BER gates. It cannot support a novelty claim or erase
the retained negative ranking evidence.

## 3. Cross-symbol temporal coupling without injected-noise subtraction

The retained architecture is in `joint_cbz_temporal_admm.jl`: pilot-estimate
noise and prior construction at lines 83--159, exact coupled indices at lines
163--179, and the temporal term at lines 181--200. For adjacent symbols,

```text
T(C) = sum_s p_s sum_(i,j) |C[j,s+1] - a_s C[i,s]|^2.
```

The historical gain `a_s` is a least-squares regression of diagonal pilot
coefficients in `C0`. Historically,

```text
p_s = 1/max(raw_s - injected_noise_correction_s,
            max(v_s,v_(s+1))/4).
```

The exact 2026-10-18 reference runner passed the known injected replay-noise
power into this construction. Consequently that historical precision is not a
strictly deployable pilot-only quantity. The proposed one-factor variant must
instead be fixed before execution as

```text
p_s = 1/max(raw_s, max(v_s,v_(s+1))/4),
```

using `C0`, the registered variances, and anchor coefficient four, with no
exact injected-noise metadata.

This term directly breaks the current rowwise identity by coupling the same
active band coefficient across adjacent OFDM symbols. It supplies information
that no rowwise channel refit can create. It requires a coupled five-symbol
channel solve, so it is a larger implementation change than frequency
smoothness, but it remains a one-term change to the scientific objective and
does not add receiver state.

This is also not a new channel-prior architecture. The closest retained
attempt, `R3-PARITY-ADMM-TEMPORAL-001`, combined the historical exact-noise
prior with robust pseudo-Huber fit and frequency smoothness. On the seen Red-2
valid-neighbour comparison, robust baseline gap `-0.0821` became `+0.4999`,
with `+0.4664` from the prior; however, quadratic fit with the same prior still
lost by `-0.2786` (ledger lines 2113--2135). Red-3 and Red-4 ranking passed, but
their unchanged robust baselines also passed (lines 2151--2167 and
2370--2384). The retained temporal receiver later established reachability,
not isolated causal generalization.

The proposed current-quadratic plus no-noise-subtraction temporal term is
therefore a distinct **isolated retained-prior transfer**, not a new route and
not a duplicate of the old composite objective. It must not inherit the old
robust-plus-frequency performance claim.

Define, using the no-noise-subtraction precision only,

```text
DeltaT = T(C_returned_profile) - T(C_truth_profile).
```

At the unchanged profiles, `DeltaT > 72.063546` would reverse the reported
hard-slice rescore, while a nonpositive value would favor the returned slice.
Again, this is not a coupled reprofile. Diagnostic support additionally
requires localized adjacent-symbol innovation and gradient on the carrier rows
that control the fixed-terminal residual gap. Report whether the historical
noise-corrected and proposed zero-subtraction precisions differ and whether
the floor is active; do not describe the old rule as pilot-only if they differ.

Classification: **causal one-factor retained-prior transfer** if its
no-oracle gradient and energy align with the current blocker. Of the three
choices, this is the best distinct successor to preregister if the extended
diagnostic supports it.

## 4. Frozen pseudo-Huber likelihood, delta 0.926

The retained fit is implemented in `joint_cbz_robust_admm.jl` lines 53--60 and
85--165:

```text
H_delta(E) = 2E/(1+sqrt(1+E/delta^2)),  delta=0.926.
```

It changes the influence of high-energy observations but preserves independent
per-observation channel profiling. It removes the exact quadratic closed-form
identity, yet it does **not** cure the underlying rowwise separability: each
received row can still adjust its channel without frequency or cross-symbol
constraints.

The closest retained attempt is `R3-PARITY-ADMM-ROBUST-001`. On the in-sample
Red-1 valid-word gate it reversed the quadratic `-0.984` gap to `+3.095`, but
its receiver stopped at update 32 on the registered bit-block numerical gate
(ledger lines 1891--1947). Its objective-blind Red-2 transfer then retained one
valid neighbour below truth by `-0.082092` after independent profiles (lines
1997--2010). Delta tuning and the closed cyclic operator are already excluded.
A current majorized implementation would be a separately registered operator
transfer of this retained residual mechanism, not a new likelihood.

Robust support requires a concentrated fixed-terminal residual influence and a
ranking reversal under the one frozen delta. Because the current comparison is
against a syndrome-188 vector, even a reversal is not valid-codeword ranking
evidence. Without a strong frozen-delta reversal, robust likelihood is a
noncausal response to the measured rowwise collapse.

Classification: **retained robust-mechanism transfer**, lower priority than a
supported structural coupling.

## 5. Deterministic localization metrics

Use one canonical influence map, fixed before inspecting any omitted term. For
each active observation row `r=(s,k)` at the stored terminal channel,

```text
d_r = E_returned_hard(C_terminal) - E_truth(C_terminal),
I_r = |d_r|.
```

Sort by decreasing `I_r`, then symbol and carrier. The 50% and 90% influential
sets are the shortest prefixes accounting for those fractions of `sum I`.
For either omitted prior, use the exact real-gradient convention
`g=2*dJ/dconj(C)`, aggregate its row magnitude as
`G_(s,k)=sqrt(sum_slot |g[slot,k,s]|^2)`, and restrict all comparisons to the
same historical active-coefficient mask. Report:

- complex-coefficient RMS `sqrt(sum |g|^2/n_active)`;
- the same RMS for the active anchor gradient
  `2*(4/v_s)*(C-C0)` and their ratio when the anchor norm is nonzero;
- uncentered magnitude correlation
  `dot(I,G)/(norm(I)*norm(G))`;
- top-set overlap, Jaccard index, and fraction of prior-gradient energy inside
  the 50% and 90% residual-influence sets.

At `C0` the anchor gradient is zero; report the ratio as undefined rather than
adding an epsilon. Preserve the signed `sum d` separately. These metrics show
co-localization, not a descent direction or causal proof.

## 6. Conditional recommendation

Do not choose from term magnitude alone and do not combine terms.

1. If the no-noise-subtraction temporal term has the clearest localized
   gradient/innovation on the influential carrier rows, and its precision is
   neither accidentally oracle-dependent nor inert through floor collapse,
   preregister **current quadratic + EV + scaled anchor + beta + temporal only**.
   State explicitly that this is an isolated retained-prior transfer.
2. If frequency evidence is clearly stronger and temporal evidence is not,
   the admissible next experiment is a **RED-001 frequency-objective
   transfer/repeat** with the current majorized operator. Preserve the old
   `-0.9838` valid-word ranking result as a limitation; do not claim that a new
   solver repaired it. Use the existing BER gates for the reopened search.
3. Select robust likelihood only if frozen-delta rescoring shows concentrated
   residual leverage and an actual reversal that the two structural
   diagnostics do not explain. It remains a row-separable retained mechanism.
4. If the diagnostics are comparable, diffuse, or unfavorable, select none.
   One anchor case cannot justify assembling the old robust, frequency, and
   temporal objective term by term, and no blind coefficient or budget sweep
   is admissible.

Provisional ordering before the extended measurements is temporal without
injected-noise subtraction, then the explicitly labeled frequency repeat,
then robust likelihood. This ordering is structural, not a performance claim.

## 7. Authenticated extended diagnostic and decision

The extended report
`majorized-endpoint-execution-005.toml` is `complete_valid` with SHA-256
`b5aed86a480c8ee285f40856831683685c7202f2dca7f1337897856ae31f30af`.
It preserves the authenticated endpoint/truth boundary and performs no receiver
update or replacement.

On the two separately current-least-squares-profiled hard states:

```text
current objective, returned - truth       = -72.0635459860
zero-subtraction T, returned - truth      = +54.2118247585
unchanged-profile objective + T rescore   = -17.8517212275
frequency F, returned - truth             =  +1.0916167872
```

Thus the no-noise temporal term moves 75.23% of this adverse hard-slice gap in
the desired direction, but does not reverse it at the unchanged profiles. This
is a causal direction diagnostic, not an objective-ranking pass. An actual
temporal receiver will solve a different coupled channel system, so the rescore
neither guarantees nor rules out a reversal after reoptimization.

The proposed prior is active without the oracle correction. All four
zero-subtraction floors are inactive; its precisions are `3.9349` to `4.4881`.
Historical exact-noise precisions are `3.9643` to `4.5247`; they are not equal,
so the old comparison remains oracle-parameterized, but the no-noise term does
not collapse to an inert floor. The report's exact-noise temporal gradient is
about `1.96` times the active anchor-gradient norm at the terminal channel,
versus about `0.107` for frequency smoothness. The no-noise gradient was not
reported separately, so the exact-noise ratio is only a close scale diagnostic,
not a value to attribute verbatim to the proposed prior.

Frequency has stronger normalized carrier localization on this endpoint, but
its separately-profiled energy difference is only `+1.0916` and its absolute
gradient is much smaller. The frozen pseudo-Huber fit reduces the fixed-terminal
quadratic preference for the returned infeasible vector from `-374.8303` to
`-216.8221`, but does not reverse it and does not break rowwise independence.

Decision: the evidence supports preregistering exactly one **current
quadratic + EV + scaled anchor + beta + zero-subtraction temporal** candidate.
This is an isolated retained-prior transfer, not a new route or a restoration
of the full old-DARIA objective. The prediction is directional: cross-symbol
coupling should reduce the current rowwise channel-absorption advantage. It is
not a claim that the anchor will decode, that the hard-state ordering must
reverse, or that old-DARIA population performance has been recovered.
