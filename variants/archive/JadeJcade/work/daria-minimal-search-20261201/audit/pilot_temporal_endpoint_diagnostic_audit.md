# Pilot-temporal endpoint diagnostic audit

Date: 2026-12-01

Scope: independent read-only post-run audit of
`DARIA-PILOT-TEMPORAL-ENDPOINT-DIAGNOSTIC-001`.  This audit did not edit or
rerun a receiver and did not select or implement a successor.

## Frozen identity and validity

The immutable report is
`pilot-temporal-endpoint-execution-003.toml`, SHA-256
`f4de93008f282f6ce8c9842c666c6c2f066b9f7ad51baa772d0badee4be8907a`,
mode `0444`.  It records and still re-hashes cleanly against:

- diagnostic source `801e8aecb1b2e5e05e0887bfddbd0fd2f13967514c85d03429264ed8ddf76c3f`;
- experiment card `89bbc120067f78542a873daa312ddedad5793d0c906fca6b5022fe889bd79ec7`;
- candidate source `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`;
- anchor manifest `323dbc3417f9f85bdcf13999fe728073b2929e39dc688e9fa9eb92dc474a489e`;
- anchor completion `df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573`;
- prior authenticated report `b5aed86a480c8ee285f40856831683685c7202f2dca7f1337897856ae31f30af`;
- truth-bearing reconstruction cache
  `8643ecb81ea6053e80dc160138acdd31d9ca7a65e4210dca7289ab02f3b7914c`.

The new temporal anchor was authenticated before the truth cache was opened.
The cache contributes only the reconstructed problem, payload, and truth word;
the endpoint, channel profiles, influence order, and rankings are recomputed
from the new anchor.  The cached problem variances and acquisition selection
and records are required to equal the new temporal trace.  The current
objective does not consume replay-noise metadata.

All three conditional profiles (soft endpoint, returned infeasible hard vector,
and truth) pass both the candidate's coupled certificate and a separately
assembled direct five-term channel gradient.  The largest independent relative
KKT residual is `3.175e-16`, padding is exactly `C0`, and the soft profile
reproduces the stored terminal channel exactly (relative Frobenius error zero,
registered tolerance `1e-10`).  Recomputed objective totals equal the sum of
physical, expected-variance, full-array anchor, binary, temporal, and zero
consensus terms exactly in reported Float64 arithmetic.  The hard expected-
variance residues of about `1.819e-12` lie inside the explicitly derived
floating-point bounds; they are not physical nonzero uncertainty.

## Case-specific result

For each hard vector at its own exact coupled channel profile, the current
five-term objective gives

```text
returned infeasible hard vector    3559.7485450431
truth                              3570.3768301443
truth - returned                     +10.6282851013
```

Thus this hard slice favors the returned vector, but that vector has syndrome
weight 11 and is not a competing feasible codeword.  This is evidence about the
relaxed endpoint's local objective geometry, not a wrong-valid-codeword ranking
or a global identifiability result.

The termwise truth-minus-returned differences at those same profiles are:

```text
quadratic physical + EV              +4.6006349329
scaled full-array anchor              +8.6435848087
pilot-only temporal                  -2.6159346404
total                               +10.6282851013
```

The temporal term therefore favors truth on this slice but is too small to
offset the fit and anchor terms.

At the unchanged own profiles, replacing the quadratic row fit by the frozen
pseudo-Huber fit with `delta=0.926` changes the adverse gap from
`+10.6282851013` to `+8.5412601828`; it does not reverse the ordering.  At the
stored terminal channel it reduces the gap from `+42.0233541054` to about
`+23.4005` (44.3 percent shrink), again without reversal.  The terminal gap is
localized: 8 of 5,100 observation rows account for 50 percent of absolute
influence and 33 rows account for 90 percent.  This supports a case-specific,
falsifiable residual-leverage hypothesis; it does not establish that the rows
are physical noise outliers or that robust reoptimization will decode.

Adding the historical frequency energy only as a fixed-state rescore changes
the own-profile truth-minus-returned gap by `+0.0803378858`, in the adverse
direction.  At the soft terminal state its gradient norm is only `0.06493` of
the active anchor-gradient norm.  These facts do not evaluate a frequency-
regularized re-solve or trajectory, but they give no positive case-specific
reason to add frequency smoothness to the next isolated test.

## Route and anti-circularity verdict

A successor that changes only the current pilot-temporal candidate's row fit
from quadratic to the retained pseudo-Huber formula at the frozen historical
`delta=0.926` remains Route 3: it retains the same full banded `C`, shared soft
bits, parity replicas, and persistent scaled duals.  It is not a novel robust
method.  It must be labelled a retained-mechanism transfer/ablation.  It is not
an exact restoration of old DARIA if it keeps the pilot-only, no-replay-noise
temporal prior and omits historical frequency smoothness.

The closest retained robust-only ranking transfer also carries negative
evidence: one of its 1,850 profiled valid neighbours still beat the transmitted
word by `-0.0820917468`.  The old temporal result changed the corresponding
robust Red-2 gap from about `-0.0821` to `+0.4999`, but it combined the retained
robust baseline with historical temporal coupling and frequency smoothness.
That limitation must remain visible.  The proposed test is instead an isolated
robust-fit transfer into the already-coupled pilot-only receiver with the
current majorized bit operator.  It is neither a retuning nor a reopening of
the old cyclic robust operator.

Such a test is anti-circular only under a fresh ID and card that:

1. identifies the rejected pilot-temporal attempt as its immediate parent;
2. fixes `delta=0.926` before execution and permits no adjacent scale sweep;
3. robustifies exactly the per-observation physical-plus-expected-variance
   energy, while keeping the scaled full-array anchor, beta, rho, pilot-only
   temporal term, 50-update budget, acceptance rule, and majorized bit operator
   unchanged;
4. adds no frequency smoothness, replay-noise input, extra stopping rule, or
   post-hoc budget; and
5. uses the existing authenticated anchor criterion (`<=1` payload error and
   zero syndrome in both repeats), then the registered screen/full-campaign
   gates if and only if it passes.

The earlier audit's stronger suggested diagnostic condition--an actual frozen-
state robust ranking reversal--was not met.  That advisory addressed robust
fitting as a repair for the row-separable parent's ranking collapse.  The
current parent is no longer row-separable, and its isolated temporal transfer
already moved the anchor from 7 errors / syndrome 188 to 2 errors / syndrome
11.  If the robust transfer is registered now, the card should say explicitly
that its narrower hypothesis concerns residual influence and the resulting
trajectory under existing cross-symbol coupling.  It may cite the observed
large localized leverage and substantial fixed-state gap shrinkage, but it must
not claim a frozen-state reversal, a proven fix, restored old-DARIA performance,
or population improvement.
