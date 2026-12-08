# Dedicated execution: remove symbol variance and frequency smoothing

Scientific attempt ID: `DARIA-SIMP-FREQ-EV-001`  
Execution ID: `DARIA-SIMP-FREQ-EV-001-EXEC-001`

## Classification

This is a dedicated execution of the already preregistered Route-3 deletion
ablation. It is not a new receiver, a parameter sweep, or a new mechanism. The
only protocol change is that this execution runs the requested combined
deletion directly instead of running the complete seven-variant queue.

The original preregistration is preserved as `ORIGINAL_EXPERIMENT_CARD.md`
(SHA-256 `b01d5a307b51da3ea93d6db94511838db92ca7e88c317146082e1ed83a79aa28`).
This addendum narrows execution to the requested candidate; it does not change
that candidate's scientific configuration or acceptance rule.

## Mechanism and objective

The optimized state remains the banded complex channel `C`, one scalar per
coded bit `b`, one parity-polytope replica `z_c` per check, and the associated
scaled dual variables. Pilot coordinates remain fixed, and every parity
replica is projected onto its check's even-parity polytope.

Relative to the authenticated full-objective baseline, exactly two scientific
components are removed:

- `expected_variance_weight: 1 -> 0`;
- `frequency_weight: 0.2 -> 0`.

The retained non-augmented objective is

\[
\mathcal J(\mathbf C,\mathbf b)
=
\sum_{s,k}
f_{0.926}\!\left(
\frac{|[\mathbf C_s\mathbf x_s(\mathbf b)]_k-y_{s,k}|^2}{v_s}
\right)
+4\sum_s\frac{\|\mathbf C_s-\mathbf C_s^0\|_F^2}{v_s}
+\sum_{s=1}^{S-1}p_s
\|\mathbf C_{s+1}-a_s\mathbf C_s\|_{\mathrm{valid}}^2
+0.8\sum_{i\notin\mathcal P}b_i(1-b_i).
\]

Thus pseudo-Huber fitting, the pilot anchor, the pilot-derived temporal prior,
the binary penalty, fixed pilots, and parity constraints remain. The ADMM
coefficient `rho=3` is a solver coefficient, not another term in the
non-augmented scientific objective.

## Solver fingerprint

The solver is unchanged. Each of 50 outer updates performs the same majorized
soft-bit update, refreshed quadratic channel-surrogate update, parity-polytope
projection, and scaled-dual update as the baseline. There is no BP, external
decoder, list, oracle, rescue step, or fallback output.

For finite `delta`, the channel update solves the refreshed quadratic
surrogate; it is not an exact conditional minimization of the nonlinear
pseudo-Huber objective.

## Comparison and stages

The frozen candidate source, graph, payload seeds, noise seeds, received
samples, front end, initialization, 50-update budget, and one-thread resource
limits remain unchanged. Cases must match both references through their
registered identities and sample hashes.

The stages are:

1. two deterministic repeats of the registered anchor;
2. the registered five-case integrity screen;
3. the 376-case 2.5-percent-pilot, Red-1, hydrophone-1 slab;
4. the unchanged 9,024-case H1 population.

The anchor and screen are integrity gates. The 376-case slab is a performance
diagnostic only and does not decide acceptance.

## Acceptance gate

Acceptance is decided only after all 9,024 cases authenticate. The combined
deletion passes exactly when

\[
100E_{\mathrm{candidate}}\le105E_{\mathrm{full}}
\quad\text{and}\quad
100E_{\mathrm{candidate}}\le105E_{\mathrm{old}},
\]

where each `E` is the aggregate decoded-payload error total over the matched
population. Per-cell errors, strict successes, CRC, and syndrome counts remain
diagnostics rather than additional performance gates.

## Stopping rules

- Stop on an anchor or screen integrity failure.
- Preserve and resume the same execution after an infrastructure or resumable
  stop; do not interpret such a stop as a scientific failure.
- Do not stop because the 376-case diagnostic exceeds five percent.
- Reject the deletion if the authenticated 9,024-case result exceeds either
  aggregate five-percent bound; otherwise accept it for this H1 population.
- Do not tune coefficients, add iterations, restore one term, or introduce a
  rescue after observing the result.
