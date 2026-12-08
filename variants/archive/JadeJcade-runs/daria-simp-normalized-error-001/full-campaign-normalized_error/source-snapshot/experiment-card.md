# DARIA plain normalized-error ablation

Registered on 2026-12-02 before this candidate was executed.

## Attempt identity

```text
attempt ID: DARIA-SIMP-NORMALIZED-ERROR-001
classification: explicitly requested objective ablation/repeat, not a new receiver
route: 3 (belief/polytope joint optimization)
closest retained attempt: R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001
other close attempts: R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001;
                      R3-PARITY-ADMM-TEMPORAL-001;
                      R3-PARITY-ADMM-RED-001
only scientific difference: replace finite-delta pseudo-Huber fitting by its
                            quadratic limit while retaining every other term
blocking observation addressed: the finite-delta data term is difficult to
                                interpret as received-signal error
predicted diagnostic change: every active observation has unit influence;
                             aggregate payload errors may increase
```

The retained-artifact audit found no replay or BER result with this exact
configuration. The first close attempt omitted frequency smoothing and the
receiver-side noise estimate; the other two were objective diagnostics rather
than this receiver. The queued quadratic-core ablation also omits symbol
variance and frequency smoothing. Their results therefore cannot be reused as
this test.

## Mechanism fingerprint

The optimized state is unchanged: the stored banded complex channel `C`, one
probability scalar per coded bit `b`, one parity-polytope replica `z_c` for
each check, and one persistent scaled dual per replica coordinate. Known pilot
bits remain fixed. Exact even-parity-polytope projection and ADMM consensus
with `rho=3` are unchanged.

The scientific objective is

\[
\begin{aligned}
\mathcal J(\mathbf C,\mathbf b)
={}&\sum_{s=1}^{S}\frac{1}{v_s}\left[
\left\|\mathbf C_s\mathbf x_s(\mathbf b)-\mathbf y_s\right\|_{\mathcal K}^{2}
+\sum_{k\in\mathcal K}\sum_q |C_{q,k,s}|^2
\operatorname{Var}\!\left[X_{q,s}(\mathbf b)\right]
\right]\\
&+4\sum_{s=1}^{S}\frac{\|\mathbf C_s-\mathbf C_s^0\|_F^2}{v_s}
+0.2\sum_{s=1}^{S}\frac{\|\mathbf D(\mathbf C_s-\mathbf C_s^0)\|_2^2}{v_s}\\
&+\sum_{s=1}^{S-1}p_s
\|\mathbf C_{s+1}-a_s\mathbf C_s\|_{\mathrm{valid}}^2
+0.8\sum_{i\notin\mathcal P}b_i(1-b_i).
\end{aligned}
\]

This writes the first term directly as normalized expected squared prediction
error. It introduces no auxiliary reader-facing energy variable and applies no
nonlinear function to that error. The first quantity is the squared received-
signal residual. The second is the additional expected squared error caused by
uncertain soft QPSK symbols. Both use the same pilot-derived scale `v_s`.

Implementation uses the pinned solver's existing `delta=Inf` quadratic path.
The run configuration must therefore omit the `delta` key; the frozen adapter
constructs the source default `Inf`. All active observation weights must then
equal one. The retained settings are `lambda=4`, `beta=0.8`,
`expected_variance_weight=1`, `rho=3`, `temporal_weight=1`,
`frequency_weight=0.2`, and `noise_subtraction=1`.

Each of 50 outer updates keeps the same majorized soft-bit update, exact
conditional quadratic channel solve, parity-polytope projection, and
scaled-dual update. Initialization, persistence, stopping rules, graph,
front end, seeds, samples, and thread limits are unchanged. No BP, min-sum,
external decoder, list, oracle, CRC rescue, or fallback output is allowed.

## Protocol fingerprint and gate

The candidate reuses the authenticated H1 population: `N=1024`, rate `1/4`,
pilot ratios 2.5, 5, and 15 percent; Red recordings 1--4; hydrophone 1; SNR
0:2:30 dB; and all 47 frames. This is 9,024 paired cases and 192 cells. Case
identity requires matching graph, payload, transmitted waveform, replay,
noise, received-sample, and corrected-sample hashes.

Execution stages are:

1. two fresh deterministic repeats of `p05-snr30-red1-h1-f23`;
2. the frozen five-case integrity screen;
3. the frozen 376-case p025/Red-1/H1 slab as a diagnostic;
4. the full 9,024-case population after the integrity stages pass.

The anchor and screen require authenticated, finite, durable output, fixed-bit
validity, the registered 50-update schedule, and deterministic repeated output.
The slab does not reject the candidate.

The sole performance gate is the aggregate decoded-payload error count over
all 9,024 cases:

```text
100 * candidate_errors <= 105 * full_objective_errors
and
100 * candidate_errors <= 105 * old_DARIA_errors.
```

Per-cell errors, strict successes, CRC results, and syndrome counts remain
diagnostics. Stop on an integrity failure or after the authenticated full
comparison. Do not tune a coefficient, add iterations, or add a rescue term
after observing the result.

