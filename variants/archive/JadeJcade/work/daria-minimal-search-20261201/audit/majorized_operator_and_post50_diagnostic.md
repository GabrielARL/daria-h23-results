# Majorized operator audit and read-only post-50 diagnostic

Date: 2026-12-01

Scope: independent source-and-math audit of the registered majorized candidate,
followed by a diagnostic plan that may be used only if it completes all 50
updates but misses the accuracy gate. This note does not register a receiver,
change an objective, authorize a run, or make a performance claim.

## 1. Operator audit outcome

The candidate source
`majorized/least_squares_majorized_parity_admm.jl` has SHA-256
`826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`.
The frozen retained temporal-receiver source from which the bit operator is
transferred has SHA-256
`47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`.

The transfer is mathematically consistent and does not import the old robust,
frequency-smooth, or cross-symbol channel objective. For the frozen-channel
bit quadratic, the stored matrix is

```text
K = K_pos - diag(vc)/2,
```

where `K_pos` is the positive-semidefinite received-signal part and `vc` is
the diagonal expected-QPSK-variance curvature. The candidate forms

```text
D_i = sum_{j != i} |K_pos[i,j]| + |K_pos[i,i]|,
h_i = 4 D_i - 2 vc_i.
```

Thus the difference between the surrogate signal Hessian and the exact signal
Hessian in probability-bit coordinates is

```text
diag(h) - 4K = 4 (diag(D) - K_pos),
```

which is positive semidefinite by the symmetric diagonally dominant
Gershgorin construction. The expected-variance weight is guarded at at most
one, and negative curvature beyond roundoff is refused.

With the binary-attraction and frozen-`z,u` consensus terms kept exact, each
free coordinate has denominator

```text
rho * degree_i - 2 beta + h_i
```

and numerator

```text
rho * sum_edges(z_e-u_e) - g_i - beta + h_i b_i^0.
```

These are the retained Jacobi/Gershgorin formulas. The candidate adds finite
input checks but gives the same valid-input update. It copies `b0`, gradient,
and curvature before mutation, updates all free bits simultaneously, keeps
fixed bits prescribed, leaves `C,z,u` unchanged during the bit step, and
recomputes `Kx` before the diagnostic projected-KKT calculation.

The runtime certificate checks, at frozen `C,z,u`,

```text
surrogate_after <= objective_before,
objective_after <= surrogate_after,
objective_after <= objective_before,
```

with relative tolerance `1e-10`. Projected KKT is recorded but is explicitly
not a pass gate. The unchanged exact channel block is then checked separately
for relative KKT and objective nonincrease before the parity projection and
dual update. No descent is claimed across the latter ADMM update.

The focused validation records 143/143 checks, including exact numerical
equality with the retained majorizer and bit kernel, a dense PSD check,
independent surrogate evaluation, unchanged channel-block results, failure
guards, and deterministic repeated updates. This validates the operator and
its local certificate. It does not imply decoding success, a binary endpoint,
or global convergence of the joint nonconvex problem.

Route/anti-duplication conclusion: this remains Route 3 because the full
channel `C`, shared soft bits `b`, check-local replicas `z`, and persistent
scaled duals `u` are unchanged. It is not old DARIA under a new label: only
the retained finite bit operator is transferred; pseudo-Huber fitting,
frequency smoothness, and cross-symbol coupling remain absent.

## 2. Trigger for the diagnostic

Run the diagnostic only if the authenticated anchor:

1. returns a numerically valid result with all 50 updates complete;
2. has 50 passing bit certificates and 50 passing channel certificates; and
3. misses the registered `<=1` payload-error and zero-syndrome gate.

If the run stops numerically before update 50, this diagnostic is the wrong
tool: the terminal issue is still numerical, not an accuracy failure.

## 3. Immutable inputs and truth boundary

Before loading any truth, verify the terminal case receipt and the hashes of
`input.toml`, `trace.bin`, `decoder-bits.bin`, `posterior.bin`,
`terminal-channel.bin`, `payload.bin`, and `result.toml`. Also verify the
candidate/source/harness hashes and
`raw_output_durable_before_truth_scoring=true`.

Reconstruct the same problem (`y`, `C0`, active masks, variances, and the
historical temporal-prior inputs) from the authenticated waveform and frozen scaffold,
but do not call a receiver or decoder. Assert the reconstructed physical hashes
and acquisition choice against `input.toml`. Load the terminal `C`, returned
hard word, and relaxed bits only from the durable artifacts. Only after all of
those checks may the known payload be encoded to reconstruct the transmitted
binary codeword. Truth is used solely for this post-return comparison; it
cannot choose a receiver result, a coefficient, or a fallback word. The exact
conditional channel profiles below are new offline diagnostic solves, never a
receiver output or fallback.

## 4. Diagnostic A: residual outliers and hard-vector fit

Hold the terminal channel fixed. The candidate's returned hard vector has
syndrome weight 188, so it is not a codeword. For that returned infeasible
hard vector and the true codeword, construct their QPSK symbols and compute,
for every active observation,

```text
E_hat(s,k)  = |C_terminal,s x_s(word_hat)  - y_s|^2 / v_s,
E_true(s,k) = |C_terminal,s x_s(word_true) - y_s|^2 / v_s,
d(s,k)      = E_hat(s,k) - E_true(s,k).
```

For binary words the expected-symbol-variance and binary-attraction terms are
zero. At fixed `C`, the anchor and every channel-only term cancel. Therefore
`sum d` is the exact quadratic fixed-channel ranking gap:

- `sum d > 0`: at this particular terminal channel, the true codeword has
  lower quadratic residual than the returned infeasible hard vector;
- `sum d < 0`: the fitted terminal channel and squared residual jointly prefer
  the returned infeasible hard vector.

Next evaluate the same two fixed-channel residual vectors with the one
retained old-DARIA pseudo-Huber scale read from its authenticated config (no
scale sweep):

```text
H_delta(E) = 2E / (1 + sqrt(1 + E/delta^2)).
```

Report the quadratic and robust ranking gaps, the complete sorted contribution
curve of `d(s,k)`, the minimum number of observations accounting for 50% and
90% of `sum |d|`, and the responsible symbol/carrier identities. Strong
outlier evidence is a quadratic preference for the returned infeasible hard
vector that reverses under this single frozen robust score and is concentrated
in few observations. A robust-score reversal is a diagnostic fact only; it
does not authorize a robust receiver or establish a codeword-ranking result.

The terminal `C` was fitted using relaxed bits rather than either hard word,
so this is a fixed-channel ranking diagnostic, not a reconstruction of the
optimized endpoint objective. In particular, either sign can be biased by the
soft endpoint and neither sign alone excludes a channel-model effect on the
alternating trajectory or on the conditionally profiled word ordering.

To remove that fixed-channel bias, also calculate the current scientific
objective under three channel choices and three frozen bit states: the returned
hard word, the true hard word, and the stored terminal soft vector. The channel
choices are `C0`, the stored terminal `C`, and the exact conditional minimizer
of the unchanged current channel objective for the specified bit state. For
each exact profile, solve only the registered current quadratic channel block
and verify its channel KKT residual. The soft-bit profile should reproduce the
stored terminal-channel optimum within the registered tolerance; otherwise the
profile reconstruction has not reproduced the receiver endpoint.

Compare the minimized scientific terms: normalized physical residual,
expected-symbol-variance term, normalized anchor, and binary attraction. Do
not add the ADMM consensus term to hard-word ranking: it depends on the stored
replicas and duals rather than on the scientific word/channel objective. For a
hard word the expected-symbol-variance and binary-attraction terms are zero.
The returned word need not have zero syndrome for this conditional channel
profile; the calculation is not a decode or a feasibility certificate.

- If the truth wins after both hard vectors receive their own exact current
  channel profile, the current model prefers the truth over this particular
  infeasible slice, but the stored alternating/parity path did not reach it.
- If the returned infeasible hard vector wins after both exact profiles, the
  current objective's conditional channel absorption or residual model can
  favor a non-codeword state. That is not a wrong-codeword counterexample.
- If fixed-`C` and profiled rankings disagree, report the disagreement rather
  than assigning a cause from the fixed terminal channel.

The authenticated old-DARIA CSV reports a parity-feasible returned-word hash
`3da5f1dc...` but its result directory contains no raw returned-word vector.
The hash, syndrome, and error count are insufficient to reconstruct and verify
that vector. Therefore omit a codeword-versus-codeword profile unless a raw
old-DARIA word is separately found and authenticated.

There is also an exact structural simplification for every hard-QPSK row. Let
`x` be that row's QPSK symbols, `c0` its channel anchor, `y` the observation,
and `m=||x||^2`. Because the expected-symbol variance is zero, exact profiling
of

```text
(|x^T c-y|^2 + lambda ||c-c0||^2)/v
```

gives

```text
c_star = c0 + conj(x)(y-x^T c0)/(m+lambda),
J_row(c_star) = lambda |x^T c0-y|^2 / (v(m+lambda)).
```

For hard normalized QPSK, `m` is fixed by the row support and is independent of
the assignment. Thus exact hard-vector channel profiling is a row-reweighted
`C0` least-squares score, not independent evidence that a freely fitted row
identified a word. The soft endpoint remains different because its expected
symbol variance and symbol magnitudes enter the conditional channel system.

## 5. Diagnostic B: frequency roughness of the channel revision

Let `DeltaC = C_terminal-C0`. Use the exact historical `smooth_edges` and
active-coefficient mask to evaluate the omitted retained term at its frozen
weight `0.2`:

```text
F = sum_s (0.2/v_s) sum_(left,right),slot
        |DeltaC[slot,right,s]-DeltaC[slot,left,s]|^2.
```

Record `F` per symbol and edge, `F` divided by the retained normalized anchor
term, and the RMS norm of its exact gradient on the active channel variables.
Also report the gradient norm relative to the current anchor gradient. Map the
largest roughness edges to the residual-ranking carriers from Diagnostic A.

Evidence for frequency roughness is a large, localized correction-difference
term and gradient whose carriers overlap the observations controlling the
hard-vector fit gap, while the temporal innovation diagnostic below is smaller.
Do not smooth `C`, refit it, or rescore a smoothed channel in this first
diagnostic; those would be a new intervention rather than inspection of the
stored endpoint.

## 6. Diagnostic C: cross-symbol channel inconsistency

Derive the retained temporal prior once from `C0`, the exact authenticated
case `noise_power`, the recorded pilot variances, and anchor weight four,
using the frozen historical procedure. The historical runner used that same
`noise_power` to synthesize the additive replay noise as
`sqrt(noise_power) * normalized_noise`, then passed it to
`pilot_noise_variance`; do not substitute a newly estimated noise power. The
per-symbol pilot-estimate noise variance is
`N * noise_power / scale_s^2`. The procedure yields fixed complex gains `a_s`
and precisions `p_s`; no word or payload enters this derivation. This prior is
not strictly pilot-only: its gains use `C0`, but its precisions
combine the pilot regression residual, the problem's pilot variances, and the
exact injected replay-noise variance. The current candidate does not use that
exact noise power in its objective. Treat this as an oracle-parameter
difference in the synthetic historical comparison unless an independent
deployment-time noise estimate is specified. On exactly the historical coupled
active indices, evaluate

This is source-verified for the exact 2026-10-18 Red-1 result, not inferred
from a later campaign. Its `scripts/run_cajode.jl` (SHA-256 `a9caf8fa...`)
constructs and stores the injected `noise_power` at lines 1035--1055, passes it
to `registered_prior` at lines 1098--1105, and pins the EVAL reconstruction
runner with SHA-256 `cd2cc7df...` at lines 600--619. That runner's registered
prior calls `pilot_noise_variance` before `derive_prior`.

```text
T = sum_s p_s sum_(i,j in adjacent symbols)
        |C_terminal[j,s+1] - a_s C_terminal[i,s]|^2.
```

Record `T` per adjacent-symbol pair, the same value at `C0`, the change from
`C0`, the RMS norm of the exact temporal gradient on the common active mask,
and its norm relative to the current anchor gradient. Map the largest temporal
innovations to Diagnostic A's influential carriers.

Also repeat only the prior derivation with the noise-correction term set to
zero while preserving `C0`, gains, raw regression residuals, variance floor,
and anchor weight. Report pairwise `floor_active`, innovation, and precision.
If the floor is active in both derivations and the precisions agree, the exact
noise oracle is inert for this anchor; otherwise its quantitative effect must
remain visible in the comparison. This counterfactual is a diagnostic, not a
receiver variant.

Evidence for missing cross-symbol coupling is a terminal innovation and
gradient dominated by one or more adjacent-symbol pairs, with the affected
carriers also controlling the hard-vector fit gap and with the frequency
roughness evidence smaller. This is inspection of the old composite temporal
prior, not a temporal-channel solve.

## 7. Interpretation without circular candidate selection

Publish one table containing the hard-vector fit gaps, residual-influence
concentration, `F`, `T`, their per-symbol/per-pair decompositions, and both
omitted-gradient norms on the same active mask. Preserve all rows, including
ones unfavorable to a hypothesis.

- Robust ranking reversal plus concentrated influence supports residual
  outlier sensitivity.
- Dominant localized frequency-revision energy/gradient supports frequency
  roughness.
- Dominant pilot-predicted adjacent-symbol innovation/gradient supports
  cross-symbol inconsistency.
- A true-word win at the stored terminal `C` describes only that endpoint. A
  true-word win after exact conditional profiles is the stronger evidence that
  the current objective prefers the truth over this particular infeasible
  hard slice, but the relaxed/outer path missed it.
- A returned-infeasible-vector win after exact conditional profiles shows that
  the current objective or its channel-absorption freedom can favor a
  non-codeword state; the fixed-terminal comparison alone is insufficient for
  that conclusion.
- If two channel diagnostics are comparable, or neither aligns with the
  influential residual bins, record the result as ambiguous. Do not combine
  terms or choose a successor from this one case.

The diagnostic can identify a causal direction worth preregistering, but it
cannot establish BER performance or justify copying the full old-DARIA
objective. Any later receiver change still needs a separate one-factor card,
fresh source, and the existing authenticated anchor/screen/full-campaign
gates.

## 8. Existing-trace stationarity audit

The authenticated 50-update trace has SHA-256
`f1f3d478606b030a8cbb94f3c3f36348a1190f846aec5969db9dfbaf7c23f334`.
All 50 bit certificates and all 50 exact-channel certificates pass. Every bit
and channel block decreases its own frozen-block objective within tolerance.

The one majorized bit step does not approach conditional stationarity after
the special first update. For updates 2--50, the maximum projected KKT
residual starts each update between `0.9741` and `1.0` and ends between
`0.5519` and `0.8825`; the median end/start ratio is `0.7204`. The mean final
residual over successive update bins 2--10, 11--20, 21--30, 31--40, and
41--50 is respectively `0.7324`, `0.6951`, `0.7169`, `0.7373`, and `0.7285`.
There is no sustained outer-update contraction of this diagnostic even though
syndrome weight falls from `2859` after update 1 to `188` after update 50 and
the final integrality RMS falls to `0.0544`.

The terminal stored posterior has 8,052 of 10,200 coordinates exactly at a
hard bound and 2,148 in the interior. Together with the persistent projected
KKT residual, this keeps boundary/clipping-induced nonlinear trapping as a
live explanation. It does not prove that additional inner or outer iterations
would fix the result and does not authorize a budget change.
