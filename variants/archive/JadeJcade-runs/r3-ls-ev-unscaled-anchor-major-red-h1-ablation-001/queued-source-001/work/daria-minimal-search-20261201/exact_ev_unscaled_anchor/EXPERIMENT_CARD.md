# Dedicated H1 ablation: expected residual energy with unscaled channel anchor

Registered on 2026-12-02 before implementation or replay. Gabriel explicitly
requested a dedicated H1 BER-versus-SNR run of the simple objective below and
accepts up to five percent more aggregate payload errors than the retained
references. This is an explicitly reopened Route-3 objective ablation, not a
new receiver route or a new reader-visible receiver name.

```text
attempt ID:
R3-LS-EV-UNSCALED-ANCHOR-MAJOR-RED-H1-ABLATION-001

mechanism fingerprint:
The optimized state is the full stored 3 x 1024 x 5 complex banded-channel
array C, one scalar b_i in [0,1] for every coded bit, one check-local replica
z_e and one persistent scaled dual u_e for every bit-check edge. Fixed pilot
bits are imposed directly. Each local replica is projected exactly onto its
even-parity polytope, and b_i = z_e is enforced by scaled ADMM with rho=3.
The non-augmented scientific objective is

  sum_s sum_{k in K_s}
    ( |[C_s x_s(b)]_k-y_{s,k}|^2
      + sum_q |C_{q,k,s}|^2 Var[X_{q,s}(b)] ) / v_s
  + 4 ||C-C0||_F^2.

There is no b_i(1-b_i), pseudo-Huber, temporal, frequency-smoothness, or
receiver-noise-estimation term. The executable order is one retained
Gershgorin-majorized simultaneous b update, the exact independent rowwise C
minimizer for this objective, then exact z projection and u update. The bit
block is a majorized step, not exact conditional minimization. Initialization
uses C=C0 and hard decisions from the conditional channel LLRs; replicas and
duals persist for 50 complete outer updates. CRC is only an acceptance/reporting
check; there is no BP, min-sum, external decoder, list, oracle, rescue, or
fallback word.

protocol fingerprint:
N=1024, rate 1/4, pilot ratios 2.5%, 5%, and 15%, Red recordings 1 through 4,
hydrophone 1, SNR 0:2:30 dB, frames 1 through 47: 9,024 cases and 192 cells.
Every case is paired to the active full-objective DARIA campaign and historical
old DARIA by configuration, recording, hydrophone, SNR, frame, graph, payload
seed, noise seed, and the payload/transmitted/replayed/noise/received/corrected
hashes. Julia, BLAS, FFTW, and OpenMP use one thread. Each case has a 60-second
post-return limit and 6 GiB allocation limit. The full performance gate is
100*candidate_errors <= 105*reference_errors against both references.
Per-cell errors, strict packet successes, syndrome counts, and timing remain
diagnostics.

closest retained attempt:
R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001 retained the same expected-variance fit
and unscaled anchor but used beta=0.8 and the cyclic conditional bit solver; it
failed the bit-stationarity gate on update 30. R3-LS-EV-SCALED-ANCHOR-MAJOR-
RED-H1-001 retained the majorized bit operator but used the variance-scaled
anchor and beta=0.8; it returned seven payload errors and syndrome 188 on the
matched anchor. The unexecuted DARIA-SIMP-TWO-TERM-001 instead has EV weight
zero and divides its channel anchor by v_s.

only causal difference:
This explicit reopening combines the current stable majorized bit operator
with the agreed two-part scientific objective. Relative to the current
implementation, beta, robust, temporal, frequency, and noise-estimation terms
are removed, while EV weight remains one and the channel anchor changes from
4 sum_s ||C_s-C0_s||_F^2/v_s to 4||C-C0||_F^2.

blocking observation addressed:
Earlier cyclic EV variants stopped on finite-budget bit KKT, while the
majorized scaled-anchor variant completed all updates but did not close parity.
The retained majorized operator removes the first blocker; the unscaled anchor
tests the exact simple objective requested by Gabriel rather than the nearby
scaled objective.

predicted diagnostic change:
All 50 updates should complete deterministically with valid fixed bits. The
unscaled anchor should permit symbol-dependent revision according to v_s while
retaining the EV correction. Population payload errors may increase modestly,
but the preregistered target is no more than five percent above both full
DARIA and old DARIA in aggregate.

anchor case and matched baseline:
Two fresh-state repeats of p05-snr30-red1-h1-f23, matched to the same received
samples and historical old-DARIA row. This anchor tests provenance, numerical
validity, schedule completion, fixed bits, decoder-audit zero, and deterministic
output only. Its payload errors and syndrome are diagnostics, not a selected
performance cutoff.

iteration and runtime budgets:
Exactly 50 b -> C -> (z,u) updates; one majorized bit step per update;
bit KKT tolerance 1e-8 is diagnostic for the majorized operator; channel KKT
tolerance 1e-10; 60 seconds and 6 GiB per case; no post-hoc increase.

correctness, parity, and consistency gates:
Source and dependency hashes must match before and after execution. Physical
input identities must match both references. The anchor must produce two
authenticated, usable, finite outputs, complete all 50 updates, retain fixed
bits, invoke no hidden decoder path, and return an identical hard word across
repeats. Independent objective and dense normal-equation tests must verify the
unscaled anchor and its lambda*v_s channel diagonal before launch. Parity and
CRC outcomes are recorded but do not filter BER cases.

stop rule after failure:
Stop before the 9,024-case campaign on any source/provenance mismatch,
numerical or schedule failure, fixed-bit failure, decoder-audit activity,
non-deterministic anchor word, or channel/objective test failure. Do not tune a
coefficient, add a term, change the operator, relax a tolerance, or increase
the update budget under this attempt ID. After a passing integrity anchor,
run the entire frozen H1 population and retain the result even if the final
five-percent performance gate fails.
```

The active full-objective campaign keeps exclusive ownership of
`/tmp/jadejcade-r3-exclusive.lock`. This ablation is queued behind its terminal
authenticated aggregation. The pre-existing simplification queue is preserved
unchanged and must not race this dedicated queue for that lock.
