# Pilot-temporal 50-update trajectory audit

## Result

The registered pilot-temporal intervention materially improves the immediate
parent trajectory, but does not recover the authenticated old-DARIA endpoint.
The causal perturbation enters through the channel block in update 1.  The bit
and parity states are still identical at the end of that first update; the
changed channel first affects the bit trajectory in update 2.

Across the remaining 49 updates, the temporal candidate has a lower thresholded
syndrome than its parent at every stored update.  It finishes with two payload
errors and syndrome 11, compared with seven payload errors and syndrome 188 for
the parent.  This is meaningful progress, but it is not a successful decoding
endpoint: syndrome 11 is parity-infeasible and CRC is false.  Per-update hard
words and payload errors were not stored, so the payload-error trajectory cannot
be reconstructed from this trace.

The historical old-DARIA point remains one payload error, syndrome zero, and
CRC false after 50 updates.  The residual gap to that point cannot be assigned
to any one of the old receiver's omitted mechanisms by this two-way comparison.

## Scope and authentication

This is an offline comparison of two already-recorded traces.  It does not call
a receiver, decoder, objective profile, truth-conditioned channel fit, or an
additional optimization update.

- Case: `p05-snr30-red1-h1-f23`.
- The normalized case inputs and LFM trace are exactly equal.  The common LFM
  trace SHA-256 is
  `5635e61cdd52963b5e23f448f65d37a511897856fd11fc6be9504f428bb55686`.
- Parent source SHA-256:
  `826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`.
- Pilot-temporal source SHA-256:
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`.
- Parent completion SHA-256:
  `f15cac507b117accafccfba6cfa7f41c24957d00e0f91f197e735844d5bdcc82`.
- Pilot-temporal completion SHA-256:
  `df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573`.
- Both candidates have two exact-repeat scientific update arrays and two exact-
  repeat posterior arrays.  Both completed all 50 numerically certified updates.

The machine-readable result is
`work/daria-minimal-search-20261201/audit/pilot_temporal_trajectory.toml`
(SHA-256
`384a3e5f09d0a28f3334f35ca9c160a4fb619b8f972c6e2346ff3e6f658948a6`).
The per-update table is
`work/daria-minimal-search-20261201/audit/pilot_temporal_trajectory.csv`
(SHA-256
`bccab228db66dbfdb835c0922fb5d7f019c7e9c2ba9beff1ff460755a574d21a`).
They were produced by
`work/daria-minimal-search-20261201/diagnostics/pilot_temporal_trajectory_compare.jl`
(SHA-256
`f21011f5de576cde04746007e3429ee6ed3a47b03995622399fc2404a860c926`).

## Where the trajectories separate

At update 1, both candidates have exactly the same bit-block and consensus
quantities:

- 1,291 changed bit coordinates;
- projected bit-KKT maximum `2.02e-14`;
- primal RMS `0.09676584` and dual RMS `0.59087277`;
- integrality RMS `0.03192504`;
- syndrome 2,859.

The pilot-temporal channel solve nevertheless produces a different channel in
that update.  Consequently, every compared bit/consensus quantity and the hard
syndrome first diverges at update 2.  This timing is the expected causal
sequence for a channel-only intervention:

`same initial (C,b,z,u) -> same update-1 b -> different update-1 C -> different update-2 b`.

It rules out a changed bit operator as the source of the update-2 divergence.

## Syndrome trajectory

| Update | Parent | Pilot-temporal | Difference |
|---:|---:|---:|---:|
| 1 | 2,859 | 2,859 | 0 |
| 5 | 1,544 | 1,514 | -30 |
| 10 | 1,209 | 1,055 | -154 |
| 15 | 922 | 765 | -157 |
| 20 | 767 | 551 | -216 |
| 25 | 593 | 398 | -195 |
| 30 | 527 | 234 | -293 |
| 35 | 426 | 124 | -302 |
| 40 | 340 | 48 | -292 |
| 45 | 254 | 21 | -233 |
| 50 | 188 | 11 | -177 |

The temporal syndrome is lower on 49 of 50 updates and equal on update 1.  Its
sum over the trace is 29,757 versus 39,851 for the parent.  It first reaches at
most 100 at update 37, at most 50 at update 40, at most 20 at update 46, and at
most 11 at update 48.  It reaches a minimum of 10 at update 49 and rises to 11
at update 50.  The parent first reaches at most 200 only at update 50 and never
reaches 100.

Syndrome is computed after thresholding the soft bits.  It is neither the
continuous objective nor an ADMM residual, so its decrease must not be described
as objective convergence.

## Continuous-state trajectory

The temporal path is much closer to bit endpoints and parity consensus by
update 50:

| Diagnostic at update 50 | Parent | Pilot-temporal |
|---|---:|---:|
| Primal RMS | 0.0212259 | 0.00474665 |
| Dual RMS | 0.230322 | 0.0424477 |
| Integrality RMS | 0.0544138 | 0.00993412 |
| Free coordinates within 0.01 of an endpoint | 7,884 / 9,690 | 9,579 / 9,690 |
| Free coordinates strictly interior beyond `64eps` | 2,148 | 1,009 |
| Changed coordinates | 2,254 | 1,087 |

In updates 41--50, the temporal candidate changes a median of 1,129 coordinates
per update versus 2,320 for the parent.  Its actual bit-block decrease over that
window is 97.21 versus 423.28.  These facts show that the temporal continuous
path is settling much more strongly than the parent path; they do not establish
parity feasibility or a stationary point.

The maximum projected bit-KKT residual at update 50 is still 0.684 for the
temporal candidate and 0.649 for the parent.  Only update 1 passes the configured
bit-KKT tolerance for either candidate.  The corresponding RMS residuals are
0.0117 and 0.0224, respectively.  Therefore the certified one-step bit update
must not be called an exact bit-block minimizer or a bit-stationarity certificate.

## Majorizer behaviour

Every stored bit surrogate-descent, majorization, actual-descent, channel-KKT,
and channel-descent certificate passes in both traces.  The aggregate majorant
gap is 8.26% of actual bit decrease for the temporal candidate and 9.92% for the
parent; equivalently, the predicted decreases account for 91.74% and 90.08% of
actual decrease.  The majorizer is therefore informative and certified, not
pathologically loose over the complete trajectory.

In updates 41--50 the gap rises to 19.75% of temporal actual bit decrease versus
15.89% for the parent, while the temporal absolute bit decrease has already
become small.  This late relative gap does not invalidate the certificate and
does not make the one-step block stationary.  It is consistent with a
conservative, bounded step near the temporal path's endpoint.

Absolute objective totals and channel-block decrease magnitudes are deliberately
not ranked across the two candidates: the temporal candidate includes an
additional channel-prior term and therefore minimizes a different objective.

## Reconciliation with authenticated old DARIA

The historical receiver source is
`joint_cbz_temporal_receiver.jl` at SHA-256
`47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`.
Its temporal objective source is at SHA-256
`10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`.

The following mechanisms are retained in the current pilot-temporal candidate:

- the same Gershgorin diagonal construction and one simultaneous clipped Jacobi
  bit update (old receiver lines 64--153; current candidate lines 894--966);
- persistent parity replicas and scaled duals with exact check-local parity
  projections;
- the same block order `b -> C -> (z,u)` (old lines 217--283; current lines
  1373--1467);
- conditional exact solution of the coupled channel block;
- expected-symbol variance weight 1, variance-scaled channel-anchor weight 4,
  binary attraction 0.8, and ADMM penalty 3;
- the same hard channel-LLR initialization from `C0` in the authenticated replay
  route.

The retained-operator regression is explicit in
`work/daria-minimal-search-20261201/majorized/test_majorized.jl`, lines 66--104.
Thus the one-step majorized bit operator is not a mechanism omitted from the
current candidate.  Its nonstationary KKT diagnostic is real, but old DARIA used
the same operator and update budget.

Four already-known scientific differences remain between the current candidate
and old DARIA:

1. old DARIA uses pseudo-Huber observation weights, recomputed before the bit and
   channel blocks; the candidate uses unit weights and an infinite robust scale;
2. old DARIA uses frequency-domain smoothing of the channel correction with
   weight 0.2; the candidate uses zero frequency smoothing;
3. old DARIA subtracts the replay pilot-estimate noise contribution before
   setting temporal-prior precision; the candidate deliberately calls the same
   prior derivation with a zero noise vector;
4. old DARIA supports CRC-gated early stopping.  This distinction is inert for
   this historical case because its recorded CRC is false and it ran all 50
   updates.

After excluding those four items, the source audit found only implementation or
inactive-storage differences:

- The current literal objective anchors the complete stored band array and
  resets inactive padding exactly to `C0` before writing active coefficients
  (current lines 1,259--1,265).  The old objective sums its anchor over active
  response coefficients (coordinate objective lines 136--165).  Because the
  current inactive padding remains exactly `C0`, its added padding-anchor value
  and gradient are zero on the recorded path.
- The current implementation adds finite-value checks, pre-mutation KKT checks,
  cached workspaces, owned trace fields, and explicit diagnostic guards.  These
  authenticate and protect the computation; they do not add a scientific term
  to the accepted 50-update path.

No further active objective or update mechanism difference was identified in
this audit after the four known omissions.  That statement is a source and
recorded-path audit, not proof that the remaining old-DARIA performance gap is
caused by any particular subset of the three active omitted terms.

## Causal conclusion

The pilot-only temporal coupling is beneficial on this anchor: it changes the
channel first, then consistently steers the downstream bit/parity trajectory
toward a much lower syndrome and substantially smaller consensus and
integrality residuals.  It is nevertheless insufficient by itself to match the
old-DARIA endpoint.

The next scientific question is therefore not whether to replace the bit
operator--the old receiver already uses this operator--but which of the three
still-active omitted channel/data mechanisms, alone or in a registered minimal
combination, accounts for the remaining gap.  This trajectory cannot answer
that counterfactual, and no such mechanism should be declared necessary until
it is isolated by a controlled comparison.
