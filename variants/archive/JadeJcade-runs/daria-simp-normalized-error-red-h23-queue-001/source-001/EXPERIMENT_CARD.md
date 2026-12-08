# DARIA plain normalized-error H2/H3 transfer

Registered on 2026-12-02 before either hydrophone-transfer campaign was run.

## Attempt identity

```text
H2 attempt ID: DARIA-SIMP-NORMALIZED-ERROR-RED-H2-001
H3 attempt ID: DARIA-SIMP-NORMALIZED-ERROR-RED-H3-001
classification: hydrophone transfer/replication, not a new receiver
route: 3 (belief/parity-polytope joint optimization)
closest retained attempt: DARIA-SIMP-NORMALIZED-ERROR-001 (H1)
scientific change from H1: hydrophone only
```

These attempts test whether the already registered H1 plain normalized-error
receiver transfers to hydrophones 2 and 3.  They do not reopen coefficient
selection and must not be described as a new method.

## Mechanism fingerprint

The optimized state is the stored banded complex channel `C`, one scalar per
coded bit `b`, one local even-parity-polytope replica per check, and one
persistent scaled dual per replica coordinate.  Known pilot bits stay fixed.
The QPSK map, exact local parity-polytope projection, consensus update with
`rho=3`, initialization, and 50-update schedule are unchanged from H1.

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
+0.2\sum_{s=1}^{S}
\frac{\|\mathbf D(\mathbf C_s-\mathbf C_s^0)\|_2^2}{v_s}\\
&+\sum_{s=1}^{S-1}p_s
\|\mathbf C_{s+1}-a_s\mathbf C_s\|_{\mathrm{valid}}^2
+0.8\sum_{i\notin\mathcal P}b_i(1-b_i).
\end{aligned}
\]

The candidate source SHA-256 is
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
The run configuration deliberately omits `delta`; the source default is
`Inf`, so every observation weight is one and pseudo-Huber fitting is inactive.
The frozen trace must report `quadratic_expected_observation_energy`,
`pseudo_huber_active=false`, and the infinite-delta source default.  The fixed
settings are `lambda=4`, `beta=0.8`, expected-variance weight `1`, `rho=3`,
temporal weight `1`, frequency weight `0.2`, and noise subtraction `1`.

Each outer update uses the same majorized soft-bit update, exact conditional
quadratic channel solve, parity-polytope projection, and scaled-dual update.
No BP, min-sum, external decoder, list, oracle, CRC rescue, fallback output, or
post-observation retuning is allowed.

## Protocol fingerprint

Each transfer uses `N=1024`, rate `1/4`, pilot ratios 2.5, 5, and 15 percent,
Red recordings 1--4, SNR 0:2:30 dB, and all 47 frames.  This is 9,024 cases
and 192 cells per hydrophone.  Samples, graph, payload, waveform, replay,
noise, and all registered hashes remain fixed; only the hydrophone is changed.
Execution is single-worker and single-threaded.  H2 runs before H3.

The H1 prerequisite is the terminal campaign
`daria-simp-normalized-error-001/full-campaign-normalized_error`, its paired
full-score report, and its suite completion receipt.  All three are
authenticated even when the H1 score did not select the candidate.  Waiting
for H1 must not hold the Route-3 lock.

For each hydrophone, a fresh deterministic anchor and fresh five-case screen
are execution-integrity gates only.  They authenticate identity, source,
configuration, fixed coordinates, finite durable output, deterministic
repeats where registered, and the fixed schedule.  Payload errors, syndrome,
CRC, strict success, and every old-DARIA per-case comparison are diagnostics;
they cannot prevent the full campaign.

No matched H2/H3 full-objective campaign exists.  The provisional full-
population performance gate therefore compares only with authenticated old
DARIA:

```text
100 * candidate_payload_errors <= 105 * old_DARIA_payload_errors
```

This is an aggregate 9,024-case gate.  Per-cell thresholds, strict successes,
CRC, and syndrome remain diagnostics and do not change the decision.  This
gate must be labelled provisional and old-DARIA-only; it cannot support a
claim of parity with the H1 full-objective baseline.

## Stop and continuation rules

- Stop on a source, identity, receipt, fixed-bit, numerical, durability,
  population, or other integrity failure.
- Do not stop H2 or H3 because its anchor/screen payload performance is worse
  than old DARIA.
- Record an integrity-clean 9,024-case performance miss as `complete_failed`;
  a valid H2 miss does not stop H3.  Record a population-complete integrity
  defect as `integrity_failed` and stop; it is not a scientific miss.
- Do not change a coefficient, schedule, gate, source, or fallback after
  observing H2.  H3 must use the identical frozen mechanism.
- Stop after authenticated terminal H3 evidence.
